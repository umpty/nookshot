import AppKit
import NookshotInterface
import NookshotSystem

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let application = Application(ApplicationDelegate.surroundings())
  private var statusItem: NSStatusItem?

  private static func surroundings() -> Surroundings {
    var around = Surroundings(
      screen: SystemScreen(),
      hotKeys: CarbonHotKeys(),
      clipboard: SystemClipboard(pasteboard: .general),
      login: SystemLoginItem(),
      defaults: UserDefaults.standard,
      support: .applicationSupportDirectory.appending(
        path: "Nookshot", directoryHint: .isDirectory),
      caches: .cachesDirectory.appending(
        path: "io.github.umpty.nookshot", directoryHint: .isDirectory),
      character: { KeyboardMap.current.character(for: $0) },
      reopen: ApplicationDelegate.reopen
    )
    around.setInDock = { NSApp.setActivationPolicy($0 ? .regular : .accessory) }
    return around
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    endOtherCopies()
    NSApp.mainMenu = WindowMenus.make()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = StatusIcon.menuBarIcon()
    item.menu = application.menu.menu
    statusItem = item
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: nil)
    Task { await application.start() }
  }

  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    application.openedAgain()
    return false
  }

  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard application.mayEnd() else { return .terminateCancel }
    Task {
      await application.settle()
      sender.reply(toApplicationShouldTerminate: true)
    }
    return .terminateLater
  }

  func applicationDidChangeScreenParameters(_ notification: Notification) {
    application.displaysChanged()
  }

  func applicationDidBecomeActive(_ notification: Notification) { application.becameActive() }

  /// The copy that was opened last stays, so that a new version takes over from the old one.
  private func endOtherCopies() {
    let copies = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    for copy in copies where copy.processIdentifier != getpid() { copy.terminate() }
  }

  /// Gives the keyboard back to the program that had it.
  @objc private func windowClosed(_ notification: Notification) {
    guard let window = notification.object as? NSWindow, window.canHide, NSApp.isActive else {
      return
    }
    if application.isLast(window) { NSApp.hide(nil) }
  }

  private static func reopen() {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) {
      _, _ in
      Task { @MainActor in NSApp.terminate(nil) }
    }
  }
}
