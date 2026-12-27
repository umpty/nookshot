import AppKit
import NookshotCore
import NookshotInterface
import NookshotSystem

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
  private let application = Application(ApplicationDelegate.surroundings())
  private var statusItem: NSStatusItem?
  private static let waitInterval = Duration.milliseconds(500)

  private static func surroundings() -> Surroundings {
    var around = Surroundings(
      screen: SystemScreen(),
      camera: SystemCamera(),
      hotKeys: CarbonHotKeys(),
      clipboard: SystemClipboard(pasteboard: .general),
      login: SystemLoginItem(),
      defaults: UserDefaults.standard,
      // The folder keeps the capital it was made with, so that everything in it is found on every kind of disk.
      support: .applicationSupportDirectory.appending(
        path: "Nookshot", directoryHint: .isDirectory),
      caches: .cachesDirectory.appending(
        path: "io.github.umpty.nookshot", directoryHint: .isDirectory),
      character: { KeyboardMap.current.character(for: $0) },
      reopen: ApplicationDelegate.reopen
    )
    around.setInDock = { NSApp.setActivationPolicy($0 ? .regular : .accessory) }
    around.askAboutMicrophone = ApplicationDelegate.askAboutMicrophone
    around.tell = ApplicationDelegate.tell
    around.askAboutDamage = ApplicationDelegate.askAboutDamage
    around.askAboutHistory = ApplicationDelegate.askAboutHistory
    around.askAboutClosing = ApplicationDelegate.askAboutClosing
    return around
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let others = endOtherCopies()
    NSApp.mainMenu = WindowMenus.make()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = StatusIcon.menuBarIcon()
    item.button?.imagePosition = .imageLeading
    item.button?.font = .monospacedDigitSystemFont(ofSize: 0, weight: .medium)
    item.menu = application.menu.menu
    statusItem = item
    application.recordingChanged = { [weak self] in self?.showRecording($0, hasMicrophone: $1) }
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(windowClosed), name: NSWindow.willCloseNotification, object: nil)
    Task {
      await application.start()
      await Self.waitForEnd(of: others)
      await application.recover()
    }
  }

  /// While a recording goes on, a click on the item stops it, with any button.
  private func showRecording(_ elapsed: Double?, hasMicrophone: Bool) {
    guard let item = statusItem else { return }
    if let elapsed {
      if item.menu != nil {
        item.menu = nil
        item.length = NSStatusItem.variableLength
        item.button?.image = StatusIcon.recordingIcon(hasMicrophone: hasMicrophone)
        item.button?.target = self
        item.button?.action = #selector(statusItemPressed)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
      }
      item.button?.title = elapsed.clock
    } else {
      item.length = NSStatusItem.squareLength
      item.button?.title = ""
      item.button?.image = StatusIcon.menuBarIcon()
      item.menu = application.menu.menu
    }
  }

  @objc private func statusItemPressed() { application.stopRecording() }

  private static func ask(_ alert: NSAlert) -> NSApplication.ModalResponse {
    NSApp.takeKeyboard(while: { NSApp.modalWindow === alert.window })
    return alert.runModal()
  }

  private static func tell(_ text: String, _ reason: String) {
    let alert = NSAlert()
    alert.messageText = text
    alert.informativeText = reason
    _ = ask(alert)
  }

  private static func askAboutDamage() async -> Bool {
    let alert = NSAlert()
    alert.messageText = "Capture cannot be read"
    alert.addButton(withTitle: "Delete").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    return ask(alert) == .alertFirstButtonReturn
  }

  private static func askAboutHistory(_ size: Double, _ limit: Int) async -> Bool {
    let alert = NSAlert()
    alert.messageText =
      "The history takes \(size.formatted(.number.precision(.fractionLength(1)))) GB"
    alert.addButton(withTitle: "Keep All")
    alert.addButton(withTitle: "Limit to \(limit) GB").hasDestructiveAction = true
    return ask(alert) == .alertFirstButtonReturn
  }

  private static func askAboutClosing(_ count: Int) async -> Bool {
    let alert = NSAlert()
    alert.messageText = "Close \(count) captures? Not all of them stay in Recent"
    alert.addButton(withTitle: "Close All").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    return ask(alert) == .alertFirstButtonReturn
  }

  private static func askAboutMicrophone() async -> Recorder.MicrophoneChoice {
    let alert = NSAlert()
    alert.messageText = "Microphone is off"
    alert.addButton(withTitle: "Open Settings")
    alert.addButton(withTitle: "Record Without")
    alert.addButton(withTitle: "Cancel")
    switch ask(alert) {
    case .alertFirstButtonReturn:
      if let page = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
      {
        NSWorkspace.shared.open(page)
      }
      return .settings
    case .alertSecondButtonReturn: return .without
    default: return .cancel
    }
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
  private func endOtherCopies() -> [NSRunningApplication] {
    let copies = NSRunningApplication.runningApplications(
      withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
    let others = copies.filter { $0.processIdentifier != getpid() }
    for copy in others { copy.terminate() }
    return others
  }

  /// Waits for the other copies, which may still complete a recording.
  private static func waitForEnd(of copies: [NSRunningApplication]) async {
    while !copies.allSatisfy(\.isTerminated) { try? await Task.sleep(for: waitInterval) }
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
