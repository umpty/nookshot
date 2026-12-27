package import CoreGraphics

extension Bitmap {
  /// How much of a picture may be cut off so that the rest fills a card.
  private static let leastShown: CGFloat = 0.72
  /// How much larger than on the screen a small picture may become to fill a card.
  private static let mostEnlarged: CGFloat = 1.25
  /// How bright the ground is, and how much it leans to the colour of the picture.
  private static let groundTone = 0.2
  private static let groundLean = 0.14

  /// The picture as it lies in a card of `size` points, always of that size and without anything transparent.
  ///
  /// It fills the card. When too much would be lost or it would have to be blown up, all of it lies on one
  /// dark tone that leans to its colour, `inset` from the edges and with corners of `radius`.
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
      context.setFillColor(try groundColor())
      context.fill(whole)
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

  /// The same dark tone for every picture, with a little of the mean colour of this one.
  private func groundColor() throws -> CGColor {
    let side = 16
    let canvas = try Canvas(size: CGSize(width: side, height: side), opaque: true)
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    canvas.context.setFillColor(gray: 0.5, alpha: 1)
    canvas.context.fill(bounds)
    canvas.context.interpolationQuality = .high
    canvas.context.draw(image, in: bounds)
    let pixels = try canvas.pixels()
    var mean = (red: 0.0, green: 0.0, blue: 0.0)
    for y in 0..<side {
      for x in 0..<side {
        let pixel = pixels[x, y]
        mean.red += Double(pixel.red)
        mean.green += Double(pixel.green)
        mean.blue += Double(pixel.blue)
      }
    }
    let whole = Double(side * side) * 255
    let gray = (mean.red + mean.green + mean.blue) / 3
    func tone(_ sum: Double) -> Double {
      Self.groundTone + Self.groundLean * (sum - gray) / whole
    }
    return CGColor(
      srgbRed: tone(mean.red), green: tone(mean.green), blue: tone(mean.blue), alpha: 1)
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
