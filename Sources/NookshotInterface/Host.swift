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

  private static let mostAttempts = 20
  private static let attemptInterval = Duration.milliseconds(50)

  /// Shows the window in front and with the keyboard.
  func present() {
    NSApp.activate()
    makeKeyAndOrderFront(nil)
    orderFrontRegardless()
    // The system may turn the request down while a menu closes or the program gets its place in the Dock.
    Task {
      for _ in 0..<Self.mostAttempts where isVisible && !NSApp.isActive {
        NSRunningApplication.current.activate(options: .activateAllWindows)
        try? await Task.sleep(for: Self.attemptInterval)
      }
      if isVisible, NSApp.isActive, NSApp.keyWindow == nil { makeKey() }
    }
  }
}
