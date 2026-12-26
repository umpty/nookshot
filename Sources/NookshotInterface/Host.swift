package import AppKit

extension NSView {
  /// The window that holds this view.
  package var host: NSWindow? {
    // SAFETY: AppKit clears the property before the window goes away, and all of this happens on the main thread.
    unsafe window
  }
}

extension NSWindow {
  /// Shows the window in the middle of the screen, in front and with the keyboard.
  func present() {
    if !isVisible {
      if let size = contentViewController?.view.fittingSize { setContentSize(size) }
      center()
    }
    NSApp.activate()
    makeKeyAndOrderFront(nil)
    orderFrontRegardless()
  }
}
