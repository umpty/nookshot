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
  /// Moves a window that is not on the screen to the middle of it.
  func centerWhenHidden() {
    guard !isVisible else { return }
    if let size = contentViewController?.view.fittingSize { setContentSize(size) }
    center()
  }

  /// Shows the window in front and with the keyboard.
  func present() {
    NSApp.activate()
    makeKeyAndOrderFront(nil)
    orderFrontRegardless()
  }
}
