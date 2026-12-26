package import AppKit
package import Foundation
package import NookshotCore

/// What the application needs from the system around it.
@MainActor
package struct Surroundings {
  package let screen: any ScreenSource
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

  package init(
    screen: any ScreenSource, hotKeys: any HotKeys, clipboard: any Clipboard, login: any LoginItem,
    defaults: any PreferencesStorage, support: URL, caches: URL,
    character: @escaping (UInt16) -> String?,
    reopen: @escaping @MainActor () -> Void
  ) {
    self.screen = screen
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
    capturer = Capturer(
      screen: around.screen, clipboard: around.clipboard, store: store, history: history,
      overlay: overlay,
      previews: previews, dragFolder: dragFolder)
    menu = MainMenu(store: store, shortcuts: shortcuts)
    settings = SettingsWindow(
      model: SettingsModel(
        store: store, shortcuts: shortcuts, login: around.login, character: around.character))
    permission = PermissionModel(screen: around.screen, hadPermission: store.hadPermission)
    permission.reopen = around.reopen
    permissionWindow = PermissionWindow(model: permission)
    connect()
  }

  private func connect() {
    shortcuts.pressed = { [weak self] in self?.take($0) }
    menu.take = { [weak self] in self?.take($0) }
    menu.reopen = { [weak self] entry in Task { await self?.capturer.reopen(entry) } }
    menu.showSettings = { [weak self] in self?.showSettings($0) }
    capturer.needsPermission = { [weak self] in self?.showPermission() }
    capturer.playSound = { NSSound(contentsOfFile: Self.captureSound, byReference: true)?.play() }
    capturer.historyChanged = { [weak self] in Task { await self?.refreshRecent() } }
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
    await refreshRecent()
  }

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
    [settings.window, permissionWindow.window].allSatisfy { $0 === closing || !$0.isVisible }
  }

  private func showSettings(_ page: SettingsPage) {
    settings.select(page)
    around.present(settings.window)
  }

  private func showPermission() { around.present(permissionWindow.window) }

  private func take(_ action: Action) {
    Task { await capturer.take(action) }
  }

  private func refreshRecent() async { menu.setRecent(await history.entries) }

  private func apply(_ preferences: Preferences) {
    previews.arrange()
    Task {
      await history.keep(preferences.historyLimit)
      await refreshRecent()
    }
  }
}
