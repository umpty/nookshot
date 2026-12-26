package import CoreGraphics

package struct WindowInfo: Sendable, Equatable {
  package let id: CGWindowID
  package let application: String
  /// In points from the upper left of the main display.
  package let frame: CGRect
  package let layer: Int
  package let alpha: Double
  package let process: Int32

  package init(
    id: CGWindowID, application: String, frame: CGRect, layer: Int, alpha: Double, process: Int32
  ) {
    self.id = id
    self.application = application
    self.frame = frame
    self.layer = layer
    self.alpha = alpha
    self.process = process
  }
}

extension [WindowInfo] {
  private static let shells: Set<String> = [
    "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center",
  ]
  private static let menuLayer = 101
  private static let topmostFloatingLayer = 19

  /// The windows a person would call a window, front to back, without those of `process` that float.
  package func selectable(own process: Int32) -> [WindowInfo] {
    filter { window in
      let ordinary = 0...Self.topmostFloatingLayer ~= window.layer || window.layer == Self.menuLayer
      return ordinary && window.alpha > 0.05 && window.frame.width >= 24
        && window.frame.height >= 24
        && !Self.shells.contains(window.application)
        && (window.process != process || window.layer == 0)
    }
  }
}
