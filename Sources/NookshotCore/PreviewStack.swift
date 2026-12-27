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
  /// The one size of every preview in points.
  package var card: CGSize {
    switch self {
    case .small: CGSize(width: 176, height: 112)
    case .medium: CGSize(width: 236, height: 148)
    case .large: CGSize(width: 320, height: 200)
    }
  }
}
