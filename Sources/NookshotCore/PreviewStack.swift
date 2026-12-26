package import CoreGraphics

/// Places previews in a corner, the newest at the bottom. The origin is at the lower left.
package struct PreviewStack: Sendable {
  package static let gap: CGFloat = 12
  package static let margin: CGFloat = 16

  package let side: PreviewSide

  package init(side: PreviewSide) {
    self.side = side
  }

  /// One frame for each size, newest first, as many as fit in `area`. The newest always gets one.
  package func frames(for sizes: [CGSize], in area: CGRect) -> [CGRect] {
    var frames: [CGRect] = []
    var bottom = area.minY + Self.margin
    for size in sizes {
      guard frames.isEmpty || bottom + size.height <= area.maxY - Self.margin else { break }
      let left = side == .left ? area.minX + Self.margin : area.maxX - Self.margin - size.width
      frames.append(CGRect(origin: CGPoint(x: left, y: bottom), size: size))
      bottom += size.height + Self.gap
    }
    return frames
  }

  /// Whether a movement goes off the near edge of the screen rather than into it.
  package func leaves(_ movement: CGVector) -> Bool {
    let outward = side == .left ? -movement.dx : movement.dx
    return outward > abs(movement.dy)
  }
}

extension PreviewSize {
  /// The largest and the smallest size of a preview in points.
  package var limits: (largest: CGSize, smallest: CGSize) {
    switch self {
    case .small: (CGSize(width: 176, height: 132), CGSize(width: 176, height: 96))
    case .medium: (CGSize(width: 232, height: 174), CGSize(width: 232, height: 112))
    case .large: (CGSize(width: 320, height: 240), CGSize(width: 320, height: 144))
    }
  }

  /// The size of the preview of a picture of `points`.
  package func card(for points: CGSize) -> CGSize {
    let (largest, smallest) = limits
    guard points.width > 0, points.height > 0 else { return smallest }
    let height = (largest.width * points.height / points.width).rounded()
    return CGSize(width: largest.width, height: min(largest.height, max(smallest.height, height)))
  }
}
