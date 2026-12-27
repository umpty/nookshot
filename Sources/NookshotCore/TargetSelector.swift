package import CoreGraphics

package struct Display: Sendable, Equatable {
  package let id: CGDirectDisplayID
  /// In points from the upper left of the main display.
  package let frame: CGRect
  package let scale: CGFloat

  package init(id: CGDirectDisplayID, frame: CGRect, scale: CGFloat) {
    self.id = id
    self.frame = frame
    self.scale = scale
  }

  /// `area` in pixels from the upper left of this display.
  package func pixels(of area: CGRect) -> CGRect {
    CGRect(
      x: ((area.minX - frame.minX) * scale).rounded(),
      y: ((area.minY - frame.minY) * scale).rounded(),
      width: (area.width * scale).rounded(),
      height: (area.height * scale).rounded()
    )
  }
}

package struct Area: Sendable, Equatable, Codable {
  package let display: CGDirectDisplayID
  /// In points from the upper left of the main display.
  package let frame: CGRect

  package init(display: CGDirectDisplayID, frame: CGRect) {
    self.display = display
    self.frame = frame
  }
}

/// Turns the mouse and the keys into an area or a window. Positions are in points from the upper left of the main display.
package struct TargetSelector: Sendable {
  package enum Mode: Sendable {
    case area
    case window
  }

  package enum Input: Sendable {
    case move(CGPoint)
    case press(CGPoint)
    case drag(CGPoint)
    case release(CGPoint)
    case space(down: Bool)
    case nudge(CGVector)
    case confirm
    case cancel
  }

  package enum Outcome: Sendable, Equatable {
    case area(Area)
    case window(WindowInfo)
    case display(CGDirectDisplayID)
    case cancelled
  }

  package private(set) var mode: Mode
  package private(set) var pointer: CGPoint
  package private(set) var display: Display
  private let displays: [Display]
  private let windows: [WindowInfo]
  private let takesDisplays: Bool
  private var drag: Drag?

  private struct Drag {
    var anchor: CGPoint
    var corner: CGPoint
    var offset = CGVector.zero
    var moving = false
    var travelled = false
  }

  private static let clickDistance: CGFloat = 3

  /// With `takesDisplays`, a click beside all windows takes the whole display. Fails without a display.
  package init?(
    mode: Mode, displays: [Display], windows: [WindowInfo], pointer: CGPoint,
    takesDisplays: Bool = false
  ) {
    guard let display = displays.first(where: { $0.frame.contains(pointer) }) ?? displays.first
    else { return nil }
    self.mode = mode
    self.takesDisplays = takesDisplays
    self.displays = displays
    self.windows = windows
    self.display = display
    self.pointer = display.frame.clamp(pointer)
  }

  package var selection: CGRect? {
    guard let drag, drag.travelled else { return nil }
    return CGRect(from: drag.anchor, to: drag.corner)
  }

  /// The window that a click takes.
  package var window: WindowInfo? {
    selection == nil ? windows.first { $0.frame.contains(pointer) } : nil
  }

  package mutating func handle(_ input: Input) -> Outcome? {
    switch input {
    case .cancel: return .cancelled
    case .space(let down):
      space(down)
    case .move(let point):
      move(to: point)
    case .press(let point):
      move(to: point)
      drag = Drag(anchor: pointer, corner: pointer)
    case .drag(let point):
      drag(to: point)
    case .release(let point):
      drag(to: point)
      return finish()
    case .nudge(let step):
      let point = CGPoint(
        x: pointer.x + step.dx / display.scale, y: pointer.y + step.dy / display.scale)
      drag == nil ? move(to: point) : drag(to: point)
    case .confirm:
      if mode == .area, drag == nil {
        drag = Drag(anchor: pointer, corner: pointer)
        return nil
      }
      return finish()
    }
    return nil
  }

  private mutating func space(_ down: Bool) {
    guard var drag, mode == .area else {
      if down, drag == nil { mode = mode == .area ? .window : .area }
      return
    }
    if drag.moving, !down {
      drag.offset = CGVector(dx: drag.corner.x - pointer.x, dy: drag.corner.y - pointer.y)
    }
    drag.moving = down
    self.drag = drag
  }

  private mutating func move(to point: CGPoint) {
    display = displays.first { $0.frame.contains(point) } ?? display
    pointer = display.pixelAligned(point)
  }

  private mutating func drag(to point: CGPoint) {
    guard var drag else { return }
    let point = display.pixelAligned(point)
    if drag.moving {
      let area = CGRect(from: drag.anchor, to: drag.corner)
      let step = CGVector(
        dx: min(
          max(point.x - pointer.x, display.frame.minX - area.minX), display.frame.maxX - area.maxX),
        dy: min(
          max(point.y - pointer.y, display.frame.minY - area.minY), display.frame.maxY - area.maxY)
      )
      drag.anchor = CGPoint(x: drag.anchor.x + step.dx, y: drag.anchor.y + step.dy)
      drag.corner = CGPoint(x: drag.corner.x + step.dx, y: drag.corner.y + step.dy)
    } else {
      drag.corner = display.frame.clamp(
        CGPoint(x: point.x + drag.offset.dx, y: point.y + drag.offset.dy))
    }
    let distance = max(abs(drag.corner.x - drag.anchor.x), abs(drag.corner.y - drag.anchor.y))
    drag.travelled = drag.travelled || distance >= Self.clickDistance
    pointer = point
    self.drag = drag
  }

  private mutating func finish() -> Outcome? {
    defer { drag = nil }
    if mode == .area, let selection {
      guard selection.width > 0, selection.height > 0 else { return nil }
      return .area(Area(display: display.id, frame: selection))
    }
    return window.map(Outcome.window) ?? (takesDisplays ? .display(display.id) : nil)
  }
}

extension Display {
  /// The nearest corner of a pixel, so that an edge never runs through one.
  fileprivate func pixelAligned(_ point: CGPoint) -> CGPoint {
    let point = frame.clamp(point)
    return CGPoint(
      x: frame.minX + ((point.x - frame.minX) * scale).rounded() / scale,
      y: frame.minY + ((point.y - frame.minY) * scale).rounded() / scale
    )
  }
}

extension CGRect {
  init(from first: CGPoint, to second: CGPoint) {
    self.init(
      x: min(first.x, second.x),
      y: min(first.y, second.y),
      width: abs(first.x - second.x),
      height: abs(first.y - second.y)
    )
  }

  fileprivate func clamp(_ point: CGPoint) -> CGPoint {
    CGPoint(x: min(max(point.x, minX), maxX), y: min(max(point.y, minY), maxY))
  }
}
