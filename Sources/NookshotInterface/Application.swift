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
  package var tell: (String, String) -> Void = { _, _ in }
  /// Asks whether a capture that cannot be read may be deleted.
  package var askAboutDamage: () async -> Bool = { false }
  /// Asks whether a history of so many billions of bytes stays whole, although the limit is the second.
  package var askAboutHistory: (Double, Int) async -> Bool = { _, _ in true }
  /// Asks whether so many captures may be closed, of which not all have room in the history.
  package var askAboutClosing: (Int) async -> Bool = { _ in false }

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
  private static let sweepInterval = Duration.seconds(60 * 60)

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
  package let library: Library
  private let thumbnails: Thumbnails
  private let permission: PermissionModel
  private let permissionWindow: PermissionWindow
  private let dragFolder: URL
  private let work = PendingWork()

  package init(_ around: Surroundings) {
    self.around = around
    let store = PreferencesStore(defaults: around.defaults)
    self.store = store
    shortcuts = Shortcuts(hotKeys: around.hotKeys, store: store)
    history = History(
      root: around.support.appending(path: "History"), limit: store.historyLimit, waits: true)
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
    thumbnails = Thumbnails(history: history)
    library = Library(thumbnails: thumbnails)
    menu = MainMenu(store: store, shortcuts: shortcuts)
    settings = SettingsWindow(
      model: SettingsModel(
        store: store, shortcuts: shortcuts, login: around.login, character: around.character))
    permission = PermissionModel(screen: around.screen, store: store)
    permission.reopen = around.reopen
    permissionWindow = PermissionWindow(model: permission)
    connect()
  }

  /// Called every second with how long the recording is and whether the microphone is on, and with nothing when it ends.
  package var recordingChanged: (Double?, Bool) -> Void = { _, _ in }

  private func showInDock() {
    around.setInDock(!captures.editors.isEmpty || !films.windows.isEmpty)
  }

  private func connect() {
    shortcuts.pressed = { [weak self] in self?.take($0) }
    menu.take = { [weak self] in self?.take($0) }
    menu.reopen = { [weak self] in self?.open($0) }
    menu.delete = { [weak self] in self?.delete($0) }
    menu.showAll = { [weak self] in self?.showAll() }
    menu.closeAll = { [weak self] in self?.closeAll() }
    menu.previewCount = { [weak self] in self?.previews.entries.count ?? 0 }
    library.open = { [weak self] in self?.open($0) }
    library.delete = { [weak self] in self?.delete($0) }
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
    capturer.tell = around.tell
    captures.askAboutDamage = around.askAboutDamage
    films.askAboutDamage = around.askAboutDamage
    recorder.changed = { [weak self] in
      guard let self else { return }
      recordingChanged(recorder.elapsed, recorder.hasMicrophone)
    }
    previews.changed = { [weak screen = around.screen] in screen?.ownWindowsChanged() }
    _ = applied
    store.changed = { [weak self] in self?.apply($0) }
  }

  package func start() async {
    shortcuts.start()
    if around.screen.isAllowed {
      store.permittedBuild = around.screen.build
      around.screen.ownWindowsChanged()
    } else {
      showPermission()
    }
    sweep()
    await refreshRecent()
  }

  /// Removes files that nobody can still be reading, now and once in an hour.
  private func sweep() {
    dragFolder.removeContents(olderThan: Self.oldestDragFile)
    Task { [weak self] in
      try? await Task.sleep(for: Self.sweepInterval)
      self?.sweep()
    }
  }

  /// Brings back what an earlier run of the application did not finish, and what was still in a preview. No other copy
  /// may be running, because it would still write to the same files.
  package func recover() async {
    await history.begin()
    await recorder.recover()
    let display = displayUnderPointer
    for entry in await history.entries.reversed()
    where entry.isOpen && !entry.isUnfinished && !entry.isDamaged {
      entry.film == nil
        ? await captures.restore(entry, on: display) : await films.restore(entry, on: display)
    }
    await learnHistorySize()
    await history.keep(store.historyLimit)
    await refreshRecent()
  }

  /// An update brought the limit. What is above it already is only cut when the user says so.
  private func learnHistorySize() async {
    guard !store.knowsHistorySize else { return }
    var bytes: Int64 = 0
    for entry in await history.entries { bytes += await history.size(of: entry.id) }
    let limit = store.current.historySize
    if limit > 0, bytes > store.current.history.bytes,
      await around.askAboutHistory(Double(bytes) / 1_000_000_000, limit)
    {
      store.update { $0.historySize = 0 }
    }
    store.knowsHistorySize = true
  }

  /// Closes all previews. Asks first when some would be gone with it.
  private func closeAll() {
    let count = previews.entries.count
    let room = store.current.historyLimit
    Task {
      guard await room >= count ? true : around.askAboutClosing(count) else { return }
      previews.closeAll()
    }
  }

  private var displayUnderPointer: CGDirectDisplayID {
    let pointer = around.screen.pointer
    let displays = around.screen.displays
    return (displays.first { $0.frame.contains(pointer) } ?? displays.first)?.id ?? 0
  }

  package func stopRecording() { Task { await recorder.stop() } }

  /// Somebody opened the application while it was running.
  package func openedAgain() {
    if around.screen.isAllowed { showSettings(.general) } else { showPermission() }
  }

  package func displaysChanged() {
    around.screen.ownWindowsChanged()
    // The frozen pictures no longer fit what is on the desk.
    if overlay.isOpen { overlay.handle(.cancel) }
    previews.arrange()
  }

  package func becameActive() { permission.refresh() }

  /// Whether no window but `closing` holds the keyboard.
  package func isLast(_ closing: NSWindow) -> Bool {
    let windows =
      [settings.window, permissionWindow.window, library.window]
      + captures.editors.values.map(\.window)
      + films.windows.values.map(\.window)
    return windows.allSatisfy { $0 === closing || !$0.isVisible }
  }

  /// Whether nothing would be lost now.
  package func mayEnd() -> Bool { captures.mayEnd() }

  /// Returns when everything is on disk.
  package func settle() async {
    await recorder.stop()
    if overlay.isOpen { overlay.handle(.cancel) }
    await work.settle()
    await films.settle()
    await captures.settle()
  }

  private func open(_ entry: History.Entry) {
    let place = displayUnderPointer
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

  /// Removes a capture for good.
  private func delete(_ entry: History.Entry) {
    entry.film == nil ? captures.delete(entry.id) : films.delete(entry.id)
  }

  private func showPermission() {
    permission.look()
    permissionWindow.window.centerWhenHidden()
    around.present(permissionWindow.window)
  }

  private func take(_ action: Action) {
    // Stopping has to be possible while the start is still going on.
    if recorder.isRecording, action.isRecording { return stopRecording() }
    work.start { [recorder, capturer] in
      action.isRecording ? await recorder.toggle(action) : await capturer.take(action)
    }
  }

  private func refreshRecent() async {
    let entries = await history.entries
    menu.setRecent(entries)
    library.show(entries)
    var pictures: [UUID: CGImage] = [:]
    for entry in menu.entries {
      pictures[entry.id] = await thumbnails.picture(of: entry, Theme.Size.recent)
    }
    menu.setPictures(pictures)
    thumbnails.forget(Theme.Size.recent, except: menu.entries)
  }

  private func showAll() {
    library.appear()
    library.window.centerWhenHidden()
    around.present(library.window)
  }

  private lazy var applied = store.current

  private func apply(_ preferences: Preferences) {
    // The editor remembers its tool here, which changes nothing outside it.
    defer { applied = preferences }
    if applied.previewSide != preferences.previewSide
      || applied.previewSize != preferences.previewSize
    {
      previews.arrange()
    }
    // Whoever changes the size knows it.
    if applied.historySize != preferences.historySize { store.knowsHistorySize = true }
    guard applied.history != preferences.history else { return }
    Task {
      await history.keep(store.historyLimit)
      await refreshRecent()
    }
  }
}
