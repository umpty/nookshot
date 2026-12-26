import AppKit
import NookshotCore
import NookshotInterface
import NookshotSystem

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private static let captureSound =
    "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"
  private static let oldestDragFile: TimeInterval = 24 * 60 * 60

  private let store = PreferencesStore(defaults: .standard)
  private let screen = SystemScreen()
  private let hotKeys = CarbonHotKeys()
  private lazy var shortcuts = Shortcuts(hotKeys: hotKeys, store: store)
  private lazy var history = History(
    root: Self.support.appending(path: "History"), limit: store.current.historyLimit)
  private lazy var previews = Previews(hotKeys: hotKeys, preferences: { [store] in store.current })
  private lazy var capturer = Capturer(
    screen: screen,
    clipboard: SystemClipboard(pasteboard: .general),
    store: store,
    history: history,
    overlay: Overlay(),
    previews: previews,
    dragFolder: Self.dragFolder
  )
  private lazy var menu = MainMenu(store: store, shortcuts: shortcuts)
  private lazy var settings = SettingsWindow(
    model: SettingsModel(
      store: store, shortcuts: shortcuts, login: SystemLoginItem(),
      character: { KeyboardMap.current.character(for: $0) }))
  private lazy var permission = PermissionModel(screen: screen, hadPermission: store.hadPermission)
  private lazy var permissionWindow = PermissionWindow(model: permission)
  private var statusItem: NSStatusItem?

  private static let support = URL.applicationSupportDirectory.appending(
    path: "Nookshot", directoryHint: .isDirectory)
  private static let dragFolder = URL.cachesDirectory.appending(
    path: "io.github.umpty.nookshot/Files")

  func applicationDidFinishLaunching(_ notification: Notification) {
    endOtherCopies()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = Mark.menuBarIcon()
    item.menu = menu.menu
    statusItem = item

    shortcuts.pressed = { [weak self] in self?.take($0) }
    menu.take = { [weak self] in self?.take($0) }
    menu.reopen = { [weak self] entry in Task { await self?.capturer.reopen(entry) } }
    menu.showSettings = { [weak self] in self?.settings.show($0) }
    capturer.needsPermission = { [weak self] in self?.permissionWindow.show() }
    capturer.playSound = { NSSound(contentsOfFile: Self.captureSound, byReference: true)?.play() }
    permission.reopen = { Self.reopen() }
    store.changed = { [weak self] in self?.apply($0) }

    observe()
    shortcuts.start()
    Task {
      await refreshRecent()
      Self.removeOldDragFiles()
    }
    if screen.isAllowed { screen.ownWindowsChanged() } else { permissionWindow.show() }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if screen.isAllowed { settings.show(.general) } else { permissionWindow.show() }
    return false
  }

  /// The copy that was opened last stays, so that a new version takes over from the old one.
  private func endOtherCopies() {
    let copies = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    for copy in copies where copy.processIdentifier != getpid() { copy.terminate() }
  }

  private func observe() {
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(displaysChanged),
      name: NSApplication.didChangeScreenParametersNotification, object: nil)
    center.addObserver(
      self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: nil)
    center.addObserver(
      self, selector: #selector(becameActive), name: NSApplication.didBecomeActiveNotification,
      object: nil)
  }

  @objc private func displaysChanged() {
    screen.ownWindowsChanged()
    previews.arrange()
  }

  @objc private func becameActive() { permission.refresh() }

  /// Gives the keyboard back to the program that had it.
  @objc private func windowClosed(_ notification: Notification) {
    guard let window = notification.object as? NSWindow, window.canHide, NSApp.isActive else {
      return
    }
    let others = [settings.window, permissionWindow.window].filter { $0 !== window && $0.isVisible }
    if others.isEmpty { NSApp.hide(nil) }
  }

  private func take(_ action: Action) {
    Task {
      await capturer.take(action)
      await refreshRecent()
    }
  }

  private func refreshRecent() async { menu.setRecent(await history.entries) }

  private func apply(_ preferences: Preferences) {
    previews.arrange()
    Task {
      await history.keep(preferences.historyLimit)
      await refreshRecent()
    }
  }

  private static func reopen() {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
      _, _ in
      Task { @MainActor in NSApp.terminate(nil) }
    }
  }

  private static func removeOldDragFiles() {
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: dragFolder, includingPropertiesForKeys: [.contentModificationDateKey]))
      ?? []
    for folder in folders {
      let changed = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?
        .contentModificationDate
      if let changed, changed.timeIntervalSinceNow < -oldestDragFile {
        try? FileManager.default.removeItem(at: folder)
      }
    }
  }
}
