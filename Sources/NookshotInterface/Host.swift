package import AppKit

extension NSView {
  /// The window that holds this view.
  package var host: NSWindow? {
    // SAFETY: AppKit clears the property before the window goes away, and all of this happens on the main thread.
    unsafe window
  }

  /// The view that holds this one.
  package var above: NSView? {
    // SAFETY: as with the window.
    unsafe superview
  }
}

extension NSTextView {
  var container: NSTextContainer? {
    // SAFETY: the view keeps its container for as long as it lives, and both are only used on the main thread.
    unsafe textContainer
  }
}

extension NSWindow {
  /// The distance of its first button to the edge, which everything else in it keeps too.
  var buttonMargin: CGFloat {
    guard let button = standardWindowButton(.closeButton) else { return Theme.Space.large }
    return button.convert(button.bounds, to: nil).minX.rounded()
  }

  /// Moves a window that is not on the screen to the middle of it.
  func centerWhenHidden() {
    guard !isVisible else { return }
    if let size = contentViewController?.view.fittingSize { setContentSize(size) }
    center()
  }

  /// Shows the window in front and with the keyboard.
  func present() {
    makeKeyAndOrderFront(nil)
    orderFrontRegardless()
    NSApp.takeKeyboard(
      while: { self.isVisible },
      then: { if self.isVisible, NSApp.keyWindow == nil { self.makeKey() } })
  }
}

extension NSApplication {
  private static let attemptInterval = 0.05
  private static let patience = Duration.seconds(1)

  /// Takes the keyboard from the program in use for as long as `isNeeded`, and says when it is there.
  ///
  /// The system may turn a request down while a menu closes or the program gets its place in the Dock. macOS 15 turns
  /// the newer request down after a choice in the menu, however often it comes, and grants the older one once the menu
  /// is gone. A timer keeps asking while a question waits for its answer, which a task cannot.
  package func takeKeyboard(
    while isNeeded: @escaping @MainActor () -> Bool, then: @escaping @MainActor () -> Void = {}
  ) {
    activate()
    let end = ContinuousClock.now + Self.patience
    let timer = Timer(timeInterval: Self.attemptInterval, repeats: true) { timer in
      let isOver = MainActor.assumeIsolated {
        if NSApp.isActive {
          then()
          return true
        }
        guard isNeeded(), ContinuousClock.now < end else { return true }
        NSApp.activate(ignoringOtherApps: true)
        return false
      }
      if isOver { timer.invalidate() }
    }
    RunLoop.main.add(timer, forMode: .common)
  }
}
