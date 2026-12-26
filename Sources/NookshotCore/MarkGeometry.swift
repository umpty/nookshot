package import CoreGraphics

/// A place on a mark that changes its form when it is dragged.
package enum Handle: Sendable, Equatable, CaseIterable {
  case start
  case end
  case topLeft
  case top
  case topRight
  case right
  case bottomRight
  case bottom
  case bottomLeft
  case left

  static let corners: [Handle] = [.topLeft, .topRight, .bottomRight, .bottomLeft]
  static let around: [Handle] = [
    .topLeft, .top, .topRight, .right, .bottomRight, .bottom, .bottomLeft, .left,
  ]

  /// Where it is on `area`, from 0 to 1 in both directions.
  private var place: CGPoint {
    switch self {
    case .start, .topLeft: CGPoint(x: 0, y: 0)
    case .top: CGPoint(x: 0.5, y: 0)
    case .topRight: CGPoint(x: 1, y: 0)
    case .right: CGPoint(x: 1, y: 0.5)
    case .end, .bottomRight: CGPoint(x: 1, y: 1)
    case .bottom: CGPoint(x: 0.5, y: 1)
    case .bottomLeft: CGPoint(x: 0, y: 1)
    case .left: CGPoint(x: 0, y: 0.5)
    }
  }

  package func position(on area: CGRect) -> CGPoint {
    CGPoint(x: area.minX + area.width * place.x, y: area.minY + area.height * place.y)
  }

  /// `area` after this handle was dragged to `point`. With `isEven` it keeps its proportions.
  package func resize(_ area: CGRect, to point: CGPoint, isEven: Bool) -> CGRect {
    var left = area.minX
    var right = area.maxX
    var top = area.minY
    var bottom = area.maxY
    if place.x == 0 { left = point.x } else if place.x == 1 { right = point.x }
    if place.y == 0 { top = point.y } else if place.y == 1 { bottom = point.y }
    if isEven, place.x != 0.5, place.y != 0.5 {
      let anchor = CGPoint(x: place.x == 0 ? right : left, y: place.y == 0 ? bottom : top)
      let ratio = area.width > 0 && area.height > 0 ? area.width / area.height : 1
      let corner = CGPoint(x: place.x == 0 ? left : right, y: place.y == 0 ? top : bottom)
      let even = corner.evenly(from: anchor, ratio: ratio)
      return CGRect(from: anchor, to: even)
    }
    return CGRect(
      from: CGPoint(x: left, y: top), to: CGPoint(x: right, y: bottom))
  }
}

extension CGPoint {
  func moved(by step: CGVector) -> CGPoint { CGPoint(x: x + step.dx, y: y + step.dy) }

  func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }

  func distance(toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
    let length = start.distance(to: end)
    guard length > 0 else { return distance(to: start) }
    let along =
      ((x - start.x) * (end.x - start.x) + (y - start.y) * (end.y - start.y)) / (length * length)
    let part = min(1, max(0, along))
    return distance(
      to: CGPoint(x: start.x + part * (end.x - start.x), y: start.y + part * (end.y - start.y)))
  }

  /// The nearest point on a line from `start` in steps of 45 degrees.
  func straight(from start: CGPoint) -> CGPoint {
    let step = CGFloat.pi / 4
    let angle = (atan2(y - start.y, x - start.x) / step).rounded() * step
    let length = distance(to: start)
    return CGPoint(
      x: (start.x + cos(angle) * length).rounded(), y: (start.y + sin(angle) * length).rounded())
  }

  /// The point that makes an area from `anchor` with `ratio` of width to height.
  func evenly(from anchor: CGPoint, ratio: CGFloat = 1) -> CGPoint {
    let height = max(abs(x - anchor.x) / ratio, abs(y - anchor.y))
    return CGPoint(
      x: anchor.x + (x < anchor.x ? -1 : 1) * height * ratio,
      y: anchor.y + (y < anchor.y ? -1 : 1) * height)
  }
}

extension Thickness {
  /// The width of a line in points.
  package var line: CGFloat { [2, 4, 6, 10][rawValue - 1] }
  package var highlighter: CGFloat { [12, 18, 26, 36][rawValue - 1] }
  package var text: CGFloat { [14, 20, 30, 44][rawValue - 1] }
  package var step: CGFloat { [10, 13, 18, 24][rawValue - 1] }
  package var cell: CGFloat { [5, 8, 12, 18][rawValue - 1] }
}

extension Mark {
  package func lineWidth(scale: CGFloat) -> CGFloat {
    (tool == .highlighter ? style.thickness.highlighter : style.thickness.line) * scale
  }

  /// The area that is dragged by its handles. `number` is the number of a step.
  package func frame(scale: CGFloat, number: Int = 1) -> CGRect {
    switch shape {
    case .arrow(let start, let end), .line(let start, let end): return CGRect(from: start, to: end)
    case .rectangle(let area), .ellipse(let area), .cover(let area), .spotlight(let area):
      return area.standardized
    case .blur(let area, _), .pixelate(let area, _): return area.standardized
    case .pen(let points), .highlighter(let points): return CGRect(around: points)
    case .text(let origin, let string, let size):
      return CGRect(origin: origin, size: TextLayout(string: string, size: size).size)
    case .step(let center, let radius):
      return CGRect(
        x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }
  }

  package var handles: [Handle] {
    switch shape {
    case .arrow, .line: [.start, .end]
    case .text, .step: Handle.corners
    default: Handle.around
    }
  }

  package func position(of handle: Handle, scale: CGFloat) -> CGPoint {
    switch (shape, handle) {
    case (.arrow(let start, _), .start), (.line(let start, _), .start): start
    case (.arrow(_, let end), .end), (.line(_, let end), .end): end
    default: handle.position(on: frame(scale: scale))
    }
  }

  package func moved(by step: CGVector) -> Mark {
    var mark = self
    switch shape {
    case .arrow(let start, let end):
      mark.shape = .arrow(from: start.moved(by: step), to: end.moved(by: step))
    case .line(let start, let end):
      mark.shape = .line(from: start.moved(by: step), to: end.moved(by: step))
    case .rectangle(let area): mark.shape = .rectangle(area.offsetBy(dx: step.dx, dy: step.dy))
    case .ellipse(let area): mark.shape = .ellipse(area.offsetBy(dx: step.dx, dy: step.dy))
    case .cover(let area): mark.shape = .cover(area.offsetBy(dx: step.dx, dy: step.dy))
    case .spotlight(let area): mark.shape = .spotlight(area.offsetBy(dx: step.dx, dy: step.dy))
    case .blur(let area, let seed):
      mark.shape = .blur(area.offsetBy(dx: step.dx, dy: step.dy), seed: seed)
    case .pixelate(let area, let seed):
      mark.shape = .pixelate(area.offsetBy(dx: step.dx, dy: step.dy), seed: seed)
    case .pen(let points): mark.shape = .pen(points.map { $0.moved(by: step) })
    case .highlighter(let points): mark.shape = .highlighter(points.map { $0.moved(by: step) })
    case .text(let origin, let string, let size):
      mark.shape = .text(origin: origin.moved(by: step), string: string, size: size)
    case .step(let center, let radius):
      mark.shape = .step(center: center.moved(by: step), radius: radius)
    }
    return mark
  }

  /// This mark after `handle` was dragged to `point`.
  package func resized(by handle: Handle, to point: CGPoint, isEven: Bool, scale: CGFloat) -> Mark {
    var mark = self
    let old = frame(scale: scale)
    let area = handle.resize(old, to: point, isEven: isEven)
    switch shape {
    case .arrow(let start, let end):
      mark.shape =
        handle == .start
        ? .arrow(from: isEven ? point.straight(from: end) : point, to: end)
        : .arrow(from: start, to: isEven ? point.straight(from: start) : point)
    case .line(let start, let end):
      mark.shape =
        handle == .start
        ? .line(from: isEven ? point.straight(from: end) : point, to: end)
        : .line(from: start, to: isEven ? point.straight(from: start) : point)
    case .rectangle: mark.shape = .rectangle(area)
    case .ellipse: mark.shape = .ellipse(area)
    case .cover: mark.shape = .cover(area)
    case .spotlight: mark.shape = .spotlight(area)
    case .blur(_, let seed): mark.shape = .blur(area, seed: seed)
    case .pixelate(_, let seed): mark.shape = .pixelate(area, seed: seed)
    case .pen(let points): mark.shape = .pen(points.map { $0.mapped(from: old, to: area) })
    case .highlighter(let points):
      mark.shape = .highlighter(points.map { $0.mapped(from: old, to: area) })
    case .text(_, let string, let size):
      let even = handle.resize(old, to: point, isEven: true)
      let next = min(2000, max(6, size * even.height / max(1, old.height)))
      let box = TextLayout(string: string, size: next).size
      let anchor = handle.opposite.position(on: old)
      mark.shape = .text(origin: handle.origin(of: box, anchor: anchor), string: string, size: next)
    case .step(let center, _):
      mark.shape = .step(
        center: center, radius: min(2000, max(4, center.distance(to: point) * 0.707)))
    }
    return mark
  }

  /// Whether a click at `point` means this mark. Inside a frame only counts when it covers something.
  package func isHit(at point: CGPoint, tolerance: CGFloat, scale: CGFloat) -> Bool {
    let reach = max(tolerance, lineWidth(scale: scale) / 2)
    switch shape {
    case .arrow(let start, let end), .line(let start, let end):
      return point.distance(toSegment: start, end) <= reach
    case .pen(let points), .highlighter(let points):
      if points.count == 1 { return point.distance(to: points[0]) <= reach }
      return zip(points, points.dropFirst()).contains { point.distance(toSegment: $0, $1) <= reach }
    case .rectangle(let area):
      let area = area.standardized
      return area.insetBy(dx: -reach, dy: -reach).contains(point)
        && !area.insetBy(dx: min(reach, area.width / 2), dy: min(reach, area.height / 2)).contains(
          point)
    case .ellipse(let area):
      let area = area.standardized
      let radius = CGSize(width: max(1, area.width / 2), height: max(1, area.height / 2))
      let away = hypot((point.x - area.midX) / radius.width, (point.y - area.midY) / radius.height)
      return abs(away - 1) * min(radius.width, radius.height) <= reach
    default:
      return frame(scale: scale).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
    }
  }
}

extension Handle {
  fileprivate var opposite: Handle {
    switch self {
    case .topLeft: .bottomRight
    case .topRight: .bottomLeft
    case .bottomLeft: .topRight
    default: .topLeft
    }
  }

  /// The upper left of a box whose corner opposite to this handle stays at `anchor`.
  fileprivate func origin(of box: CGSize, anchor: CGPoint) -> CGPoint {
    let isLeft = self == .topLeft || self == .bottomLeft
    let isTop = self == .topLeft || self == .topRight
    return CGPoint(
      x: isLeft ? anchor.x - box.width : anchor.x, y: isTop ? anchor.y - box.height : anchor.y)
  }
}

extension CGPoint {
  fileprivate func mapped(from old: CGRect, to new: CGRect) -> CGPoint {
    CGPoint(
      x: new.minX + (old.width > 0 ? (x - old.minX) / old.width * new.width : 0),
      y: new.minY + (old.height > 0 ? (y - old.minY) / old.height * new.height : 0))
  }
}

extension CGRect {
  init(around points: [CGPoint]) {
    guard let first = points.first else {
      self = .zero
      return
    }
    var (left, right, top, bottom) = (first.x, first.x, first.y, first.y)
    for point in points {
      left = min(left, point.x)
      right = max(right, point.x)
      top = min(top, point.y)
      bottom = max(bottom, point.y)
    }
    self.init(x: left, y: top, width: right - left, height: bottom - top)
  }
}
