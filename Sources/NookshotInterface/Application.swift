package import AppKit
package import Foundation
package import NookshotCore

/// What the application needs from the system around it.
@MainActor
package struct Surroundings {
  package let screen: any ScreenSource
  package let camera: any FilmCamera
  package let hotKeys: any HotKeys
  package let clipboard: any Clipboard
  package let login: any LoginItem
  package let defaults: any PreferencesStorage
  /// Holds the history.
  package let support: URL
  /// Holds the files that are dragged out.
  package let caches: URL
  package let character: (UInt16) -> String?
  /// Starts the application again and ends this one.
  package let reopen: @MainActor () -> Void
  /// Puts a panel on the screen.
  package var place: (NSPanel) -> Void = { $0.orderFrontRegardless() }
  /// Puts a window on the screen, with the keyboard.
  package var present: (NSWindow) -> Void = { $0.present() }
  /// While an editor is open the application can be reached like any other.
  package var setInDock: (Bool) -> Void = { _ in }
  /// Asks what to do when the microphone may not be used.
  package var askAboutMicrophone: () async -> Recorder.MicrophoneChoice = { .cancel }
  /// Says something in a window of its own.
  package var tell: (String) -> Void = { _ in }

  package init(
    screen: any ScreenSource, camera: any FilmCamera, hotKeys: any HotKeys,
    clipboard: any Clipboard, login: any LoginItem, defaults: any PreferencesStorage, support: URL,
    caches: URL,
    character: @escaping (UInt16) -> String?,
    reopen: @escaping @MainActor () -> Void
  ) {
    self.screen = screen
    self.camera = camera
    self.hotKeys = hotKeys
    self.clipboard = clipboard
    self.login = login
    self.defaults = defaults
    self.support = support
    self.caches = caches
    self.character = character
    self.reopen = reopen
  }
}

/// All parts of the application, connected.
@MainActor
package final class Application {
  private static let captureSound =
    "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
  private static let oldestDragFile: TimeInterval = 24 * 60 * 60

  package let menu: MainMenu
  package let store: PreferencesStore
  package let history: History
  package let overlay: Overlay
  package let previews: Previews
  package let settings: SettingsWindow
  package let captures: Captures
  package let films: Films
  package let recorder: Recorder
  private let around: Surroundings
  private let shortcuts: Shortcuts
  private let capturer: Capturer
  private let permission: PermissionModel
  private let permissionWindow: PermissionWindow
  private let dragFolder: URL

  package init(_ around: Surroundings) {
    self.around = around
    let store = PreferencesStore(defaults: around.defaults)
    self.store = store
    shortcuts = Shortcuts(hotKeys: around.hotKeys, store: store)
    history = History(
      root: around.support.appending(path: "History"), limit: store.current.historyLimit)
    overlay = Overlay(place: around.place)
    previews = Previews(
      hotKeys: around.hotKeys, preferences: { store.current }, place: around.place)
    dragFolder = around.caches.appending(path: "Files")
    captures = Captures(
      clipboard: around.clipboard, store: store, history: history, previews: previews,
      files: dragFolder,
      present: around.present)
    films = Films(
      clipboard: around.clipboard, store: store, history: history, previews: previews,
      files: dragFolder, present: around.present)
    recorder = Recorder(
      screen: around.screen, camera: around.camera, store: store, overlay: overlay,
      history: history, films: films, place: around.place)
    capturer = Capturer(screen: around.screen, store: store, overlay: overlay, captures: captures)
    menu = MainMenu(store: store, shortcuts: shortcuts)
    settings = SettingsWindow(
      model: SettingsModel(
        store: store, shortcuts: shortcuts, login: around.login, character: around.character))
    permission = PermissionModel(screen: around.screen, hadPermission: store.hadPermission)
    permission.reopen = around.reopen
    permissionWindow = PermissionWindow(model: permission)
    connect()
  }

  /// Called every second with how long the recording is, and with nothing when it ends.
  package var recordingChanged: (Double?) -> Void = { _ in }

  private func showInDock() {
    around.setInDock(!captures.editors.isEmpty || !films.windows.isEmpty)
  }

  private func connect() {
    shortcuts.pressed = { [weak self] in self?.take($0) }
    menu.take = { [weak self] in self?.take($0) }
    menu.reopen = { [weak self] in self?.open($0) }
    menu.showSettings = { [weak self] in self?.showSettings($0) }
    capturer.needsPermission = { [weak self] in self?.showPermission() }
    capturer.playSound = { NSSound(contentsOfFile: Self.captureSound, byReference: true)?.play() }
    captures.historyChanged = { [weak self] in Task { await self?.refreshRecent() } }
    films.historyChanged = { [weak self] in Task { await self?.refreshRecent() } }
    captures.editorsChanged = { [weak self] in self?.showInDock() }
    films.windowsChanged = { [weak self] in self?.showInDock() }
    recorder.needsPermission = { [weak self] in self?.showPermission() }
    recorder.askAboutMicrophone = around.askAboutMicrophone
    recorder.tell = around.tell
    recorder.changed = { [weak self] in
      guard let self else { return }
      recordingChanged(recorder.elapsed)
    }
    previews.changed = { [weak screen = around.screen] in screen?.ownWindowsChanged() }
    store.changed = { [weak self] in self?.apply($0) }
  }

  package func start() async {
    shortcuts.start()
    if around.screen.isAllowed {
      store.hadPermission = true
      around.screen.ownWindowsChanged()
    } else {
      showPermission()
    }
    dragFolder.removeContents(olderThan: Self.oldestDragFile)
    await history.keep(store.current.historyLimit)
    await refreshRecent()
  }

  /// Brings back what an earlier run of the application did not finish. No other copy may be running.
  package func recover() async {
    await recorder.recover()
    await refreshRecent()
  }

  package func stopRecording() { Task { await recorder.stop() } }

  /// Somebody opened the application while it was running.
  package func openedAgain() {
    if around.screen.isAllowed { showSettings(.general) } else { showPermission() }
  }

  package func displaysChanged() {
    around.screen.ownWindowsChanged()
    previews.arrange()
  }

  package func becameActive() { permission.refresh() }

  /// Whether no window but `closing` holds the keyboard.
  package func isLast(_ closing: NSWindow) -> Bool {
    let windows =
      [settings.window, permissionWindow.window] + captures.editors.values.map(\.window)
      + films.windows.values.map(\.window)
    return windows.allSatisfy { $0 === closing || !$0.isVisible }
  }

  /// Whether nothing would be lost now.
  package func mayEnd() -> Bool { captures.mayEnd() }

  /// Returns when everything is on disk.
  package func settle() async {
    await recorder.stop()
    await films.settle()
    await captures.settle()
  }

  private func open(_ entry: History.Entry) {
    let pointer = around.screen.pointer
    let displays = around.screen.displays
    let display = displays.first { $0.frame.contains(pointer) } ?? displays.first
    let place = display?.id ?? 0
    Task {
      entry.film == nil
        ? await captures.open(entry, on: place) : await films.open(entry, on: place)
    }
  }

  private func showSettings(_ page: SettingsPage) {
    settings.select(page)
    settings.window.centerWhenHidden()
    around.present(settings.window)
  }

  private func showPermission() {
    permissionWindow.window.centerWhenHidden()
    around.present(permissionWindow.window)
  }

  private func take(_ action: Action) {
    Task { action.isRecording ? await recorder.toggle(action) : await capturer.take(action) }
  }

  private func refreshRecent() async { menu.setRecent(await history.entries) }

  private var applied: Preferences?

  private func apply(_ preferences: Preferences) {
    // The editor remembers its tool here, which changes nothing outside it.
    defer { applied = preferences }
    if applied?.previewSide != preferences.previewSide
      || applied?.previewSize != preferences.previewSize
    {
      previews.arrange()
    }
    guard applied?.historyLimit != preferences.historyLimit else { return }
    Task {
      await history.keep(preferences.historyLimit)
      await refreshRecent()
    }
  }
}
