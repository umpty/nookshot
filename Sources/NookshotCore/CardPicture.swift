package import CoreGraphics

extension Bitmap {
  /// How many places are looked at along the longer side to find where a picture is not transparent.
  private static let mostPlaces = 256.0
  /// How much of its shorter side a window may lose, so that nothing of its round corners is seen.
  private static let mostCut = 0.1

  /// The picture as it lies in a card of `size` points, always of that size and without anything transparent.
  ///
  /// It fills the card up to every edge. What does not fit is cut off, at both sides or at the bottom, because a picture
  /// is recognized by its top.
  package func card(_ size: CGSize, scale: CGFloat) throws -> Bitmap {
    let canvas = try Canvas(
      size: CGSize(width: size.width * scale, height: size.height * scale), opaque: true)
    let context = canvas.context
    context.scaleBy(x: scale, y: scale)
    context.interpolationQuality = .high
    let seen = image.isOpaque ? CGRect(origin: .zero, size: pixels) : try solidPart()
    let factor = max(size.width / seen.width, size.height / seen.height)
    // The origin of the card is at the lower left, that of `seen` at the upper left.
    let area = CGRect(
      x: size.width / 2 - seen.midX * factor,
      y: size.height + (seen.minY - pixels.height) * factor, width: pixels.width * factor,
      height: pixels.height * factor)
    context.draw(image, in: area)
    return Bitmap(image: try canvas.image(), scale: scale)
  }

  /// The part of a window without its shadow and its round corners, in pixels from the upper left. All of it when
  /// nothing is solid.
  private func solidPart() throws -> CGRect {
    let whole = CGRect(origin: .zero, size: pixels)
    let step = max(1, max(pixels.width, pixels.height) / Self.mostPlaces)
    let canvas = try Canvas(
      size: CGSize(
        width: max(1, (pixels.width / step).rounded()),
        height: max(1, (pixels.height / step).rounded())), opaque: false)
    let (width, height) = (canvas.context.width, canvas.context.height)
    canvas.context.interpolationQuality = .high
    canvas.context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    let values = try canvas.pixels()
    var columns: ClosedRange<Int>?
    var rows: ClosedRange<Int>?
    for y in 0..<height {
      for x in 0..<width where values[x, y].alpha >= 250 {
        columns = min(columns?.lowerBound ?? x, x)...max(columns?.upperBound ?? x, x)
        rows = (rows?.lowerBound ?? y)...y
      }
    }
    guard let columns, let rows else { return whole }
    func isSolid(_ cut: Int) -> Bool {
      [columns.lowerBound + cut, columns.upperBound - cut].allSatisfy { x in
        [rows.lowerBound + cut, rows.upperBound - cut].allSatisfy { values[x, $0].alpha >= 250 }
      }
    }
    let most = Int(Double(min(columns.count, rows.count)) * Self.mostCut)
    let cut = (0...most).first(where: isSolid) ?? 0
    let (across, down) = (pixels.width / CGFloat(width), pixels.height / CGFloat(height))
    return CGRect(
      x: CGFloat(columns.lowerBound + cut) * across, y: CGFloat(rows.lowerBound + cut) * down,
      width: CGFloat(columns.count - 2 * cut) * across,
      height: CGFloat(rows.count - 2 * cut) * down)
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
