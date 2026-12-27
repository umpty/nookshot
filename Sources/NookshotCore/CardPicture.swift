package import CoreGraphics

extension Bitmap {
  /// How much of a picture may be cut off so that the rest fills a card.
  private static let leastShown: CGFloat = 0.72
  /// How much larger than on the screen a small picture may become to fill a card.
  private static let mostEnlarged: CGFloat = 1.25
  /// The ground starts with this many pixels in a row, and gets twice as many in each step.
  private static let groundSide: CGFloat = 12
  private static let groundSteps = 5

  /// The picture as it lies in a card of `size` points, always of that size and without anything transparent.
  ///
  /// It fills the card. When too much would be lost or it would have to be blown up, all of it lies on a dark and
  /// blurred copy of itself, `inset` from the edges and with corners of `radius`.
  package func card(_ size: CGSize, scale: CGFloat, inset: CGFloat, radius: CGFloat) throws
    -> Bitmap
  {
    let canvas = try Canvas(
      size: CGSize(width: size.width * scale, height: size.height * scale), opaque: true)
    let context = canvas.context
    context.scaleBy(x: scale, y: scale)
    context.interpolationQuality = .high
    let whole = CGRect(origin: .zero, size: size)
    let filling = max(size.width / points.width, size.height / points.height)
    let fitting = min(size.width / points.width, size.height / points.height)
    if fitting / filling >= Self.leastShown, filling <= Self.mostEnlarged, image.isOpaque {
      context.draw(image, in: whole.holding(points, times: filling))
    } else {
      try drawGround(in: context, whole)
      let room = whole.insetBy(dx: inset, dy: inset)
      let factor = min(1, room.width / points.width, room.height / points.height)
      let area = whole.holding(points, times: factor).aligned(to: scale)
      let corner = min(radius, area.width / 2, area.height / 2)
      let edge = CGPath.round(area, corner)
      if image.isOpaque {
        context.saveGState()
        context.setShadow(
          offset: CGSize(width: 0, height: -2 * scale), blur: 8 * scale,
          color: CGColor(gray: 0, alpha: 0.4))
        context.addPath(edge)
        context.setFillColor(gray: 0, alpha: 1)
        context.fillPath()
        context.restoreGState()
      }
      context.addPath(edge)
      context.clip()
      context.draw(image, in: area)
    }
    return Bitmap(image: try canvas.image(), scale: scale)
  }

  /// A few large soft patches in the colours of the picture, dark enough for it to stand out.
  private func drawGround(in context: CGContext, _ area: CGRect) throws {
    var ground = image
    for step in 0..<Self.groundSteps {
      let side = Self.groundSide * CGFloat(1 << step)
      let canvas = try Canvas(
        size: CGSize(width: side, height: (side * area.height / area.width).rounded()),
        opaque: true)
      let context = canvas.context
      let bounds = CGRect(x: 0, y: 0, width: context.width, height: context.height)
      context.setFillColor(gray: 0.45, alpha: 1)
      context.fill(bounds)
      context.interpolationQuality = .high
      // The whole picture, so that no part of it decides the colour alone.
      context.draw(ground, in: bounds)
      let sharp = try canvas.image()
      // The mean of the picture and its four neighbours: a half, a third, a quarter and a fifth on top of each other.
      for (index, (x, y)) in [(-1, 0), (1, 0), (0, -1), (0, 1)].enumerated() {
        context.setAlpha(1 / CGFloat(index + 2))
        context.draw(sharp, in: bounds.offsetBy(dx: CGFloat(x), dy: CGFloat(y)))
      }
      ground = try canvas.image()
    }
    // A little larger, so that the edges of the small picture stay outside.
    context.draw(ground, in: area.insetBy(dx: -area.width / 12, dy: -area.height / 12))
    let colors = [0.52, 0.74].map { CGColor(srgbRed: 0.04, green: 0.04, blue: 0.06, alpha: $0) }
    // SAFETY: without places for the colours there is no pointer.
    guard
      let shade = unsafe CGGradient(
        colorsSpace: context.colorSpace, colors: colors as CFArray, locations: nil)
    else { return }
    context.drawLinearGradient(
      shade, start: CGPoint(x: 0, y: area.maxY), end: CGPoint(x: 0, y: area.minY), options: [])
  }
}

extension CGPath {
  package static func round(_ area: CGRect, _ radius: CGFloat) -> CGPath {
    let radius = max(0, min(radius, area.width / 2, area.height / 2))
    // SAFETY: there is no transform to point to.
    return unsafe CGPath(
      roundedRect: area, cornerWidth: radius, cornerHeight: radius, transform: nil)
  }
}

extension CGRect {
  /// Something of `size`, enlarged by `factor`, in the middle of this area.
  fileprivate func holding(_ size: CGSize, times factor: CGFloat) -> CGRect {
    let (width, height) = (size.width * factor, size.height * factor)
    return CGRect(x: midX - width / 2, y: midY - height / 2, width: width, height: height)
  }

  /// The same with its edges on whole pixels.
  fileprivate func aligned(to scale: CGFloat) -> CGRect {
    let (width, height) = (
      max(1, (self.width * scale).rounded()) / scale,
      max(1, (self.height * scale).rounded()) / scale
    )
    return CGRect(
      x: ((midX - width / 2) * scale).rounded() / scale,
      y: ((midY - height / 2) * scale).rounded() / scale, width: width, height: height)
  }
}
