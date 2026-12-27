package import CoreGraphics
import Foundation

/// Makes what is laid over an area that must not be readable.
///
/// A blur or a mosaic that is computed from the picture still depends on what was there: with the font known, every
/// candidate text can be put through the same steps and compared. So nothing here reads a pixel below any such area.
/// The colours come from the visible pixels right outside, and the pattern from random numbers.
package struct Redaction {
  package struct Patch {
    /// In pixels from the upper left of the picture.
    package let area: CGRect
    package let image: CGImage
  }

  fileprivate struct Color {
    var red: CGFloat
    var green: CGFloat
    var blue: CGFloat

    static let unknown = Color(red: 0.5, green: 0.5, blue: 0.5)
    var light: CGFloat { 0.2126 * red + 0.7152 * green + 0.0722 * blue }
  }

  /// Colours along the four sides, where there is anything to see.
  private struct Border {
    let top: [Color?]
    let bottom: [Color?]
    let left: [Color?]
    let right: [Color?]

    /// Whether the surroundings are light as a whole.
    var isLight: Bool {
      let seen = (top + bottom + left + right).compactMap(\.self)
      return seen.reduce(0) { $0 + $1.light } > 0.5 * CGFloat(seen.count)
    }
  }

  private static let bandInPoints: CGFloat = 3
  private static let mosaicContrast: CGFloat = 0.34
  private static let blurContrast: CGFloat = 0.3

  private let picture: Bitmap
  private let extent: CGRect
  private let marks: [Mark]
  private let hidden: [CGRect]

  package init(picture: Bitmap, drawing: Drawing) {
    self.picture = picture
    extent = drawing.extent(of: picture.pixels)
    marks = drawing.marks.filter { $0.hidden != nil }
    hidden = marks.compactMap(\.hidden)
  }

  /// One patch for each mark that hides something, in the order of the marks.
  package func patches() throws -> [Patch] { try marks.compactMap(patch) }

  private func patch(_ mark: Mark) throws -> Patch? {
    guard let area = mark.hidden?.intersection(extent), area.width >= 1, area.height >= 1 else {
      return nil
    }
    let canvas = try Canvas(size: area.size, opaque: true)
    let whole = CGRect(origin: .zero, size: area.size)
    switch mark.shape {
    case .cover:
      canvas.context.setFillColor(mark.style.ink.color)
      canvas.context.fill(whole)
    case .pixelate(_, let seed):
      try drawPattern(
        over: area, cell: mark.style.thickness.cell * picture.scale, contrast: Self.mosaicContrast,
        seed: seed,
        quality: .none, in: canvas.context)
    case .blur(_, let seed):
      try drawPattern(
        over: area, cell: mark.style.thickness.cell * picture.scale, contrast: Self.blurContrast,
        seed: seed,
        quality: .low, in: canvas.context)
    default: return nil
    }
    return Patch(area: area, image: try canvas.image())
  }

  /// One small square for each cell, enlarged with sharp or with soft edges.
  private func drawPattern(
    over area: CGRect, cell: CGFloat, contrast: CGFloat, seed: UInt64,
    quality: CGInterpolationQuality,
    in context: CGContext
  ) throws {
    let cell = max(2, cell.rounded())
    let columns = Int((area.width / cell).rounded(.up))
    let rows = Int((area.height / cell).rounded(.up))
    let border = try border(of: area, cell: cell, columns: columns, rows: rows)
    // One more cell on each side, so that a soft enlargement has no edge of its own.
    let small = try Canvas(size: CGSize(width: columns + 2, height: rows + 2), opaque: true)
    let direction: CGFloat = border.isLight ? -1 : 1
    let changes = changes(
      columns: columns + 2, rows: rows + 2, seed: seed, isSoft: quality != .none)
    for row in -1...rows {
      for column in -1...columns {
        let base = blend(
          border, column: min(max(column, 0), columns - 1), row: min(max(row, 0), rows - 1),
          columns: columns,
          rows: rows)
        let change = changes[row + 1][column + 1] * contrast * direction
        small.context.setFillColor(
          red: base.red + change, green: base.green + change, blue: base.blue + change, alpha: 1)
        small.context.fill(CGRect(x: column + 1, y: rows - row, width: 1, height: 1))
      }
    }
    context.interpolationQuality = quality
    let height = CGFloat(rows + 2) * cell
    context.draw(
      try small.image(),
      in: CGRect(
        x: -cell, y: area.height + cell - height, width: CGFloat(columns + 2) * cell, height: height
      ))
  }

  /// Random numbers from 0 to 1 for each cell. Soft ones differ less from their neighbours, but as much in all.
  private func changes(columns: Int, rows: Int, seed: UInt64, isSoft: Bool) -> [[CGFloat]] {
    var random = Random(state: seed)
    let sharp = (0..<rows).map { _ in (0..<columns).map { _ in random.fraction() } }
    guard isSoft else { return sharp }
    return (0..<rows).map { row in
      (0..<columns).map { column in
        let around = (max(0, row - 1)...min(rows - 1, row + 1)).flatMap { near in
          sharp[near][max(0, column - 1)...min(columns - 1, column + 1)]
        }
        let mean = around.reduce(0, +) / CGFloat(around.count)
        return min(1, max(0, 0.5 + (mean - 0.5) * 2.6))
      }
    }
  }

  private func blend(_ border: Border, column: Int, row: Int, columns: Int, rows: Int) -> Color {
    let sides: [(Color?, Int)] = [
      (border.top[column], row), (border.bottom[column], rows - 1 - row),
      (border.left[row], column),
      (border.right[row], columns - 1 - column),
    ]
    var sum = Color(red: 0, green: 0, blue: 0)
    var weights: CGFloat = 0
    for case (let color?, let distance) in sides {
      let weight = 1 / (CGFloat(distance) + 0.5)
      sum.red += color.red * weight
      sum.green += color.green * weight
      sum.blue += color.blue * weight
      weights += weight
    }
    guard weights > 0 else { return .unknown }
    return Color(red: sum.red / weights, green: sum.green / weights, blue: sum.blue / weights)
  }

  private func border(of area: CGRect, cell: CGFloat, columns: Int, rows: Int) throws -> Border {
    let band = (Self.bandInPoints * picture.scale).rounded(.up)
    func horizontal(_ y: CGFloat) throws -> [Color?] {
      try colors(
        (0..<columns).map {
          CGRect(x: area.minX + CGFloat($0) * cell, y: y, width: cell, height: band)
        },
        within: CGRect(x: area.minX, y: y, width: area.width, height: band))
    }
    func vertical(_ x: CGFloat) throws -> [Color?] {
      try colors(
        (0..<rows).map {
          CGRect(x: x, y: area.minY + CGFloat($0) * cell, width: band, height: cell)
        },
        within: CGRect(x: x, y: area.minY, width: band, height: area.height))
    }
    return Border(
      top: try horizontal(area.minY - band), bottom: try horizontal(area.maxY),
      left: try vertical(area.minX - band), right: try vertical(area.maxX))
  }

  /// The mean colour of each of `parts`, of the pixels in `strip` that stay visible.
  private func colors(_ parts: [CGRect], within strip: CGRect) throws -> [Color?] {
    let seen = strip.intersection(extent)
    guard seen.width >= 1, seen.height >= 1, let image = picture.image.cropping(to: seen) else {
      return parts.map { _ in nil }
    }
    let canvas = try Canvas(size: seen.size, opaque: false)
    canvas.context.interpolationQuality = .none
    canvas.context.draw(image, in: CGRect(origin: .zero, size: seen.size))
    for area in hidden {
      canvas.context.clear(
        CGRect(
          x: area.minX - seen.minX, y: seen.maxY - area.maxY, width: area.width, height: area.height
        ))
    }
    let pixels = try canvas.pixels()
    return parts.map { part in
      let part = part.intersection(seen).offsetBy(dx: -seen.minX, dy: -seen.minY)
      return part.isNull || part.isEmpty ? nil : pixels.mean(in: part)
    }
  }
}

extension Pixels {
  fileprivate func mean(in area: CGRect) -> Redaction.Color? {
    var sums = (red: 0, green: 0, blue: 0, alpha: 0)
    for y in Int(area.minY)..<Int(area.maxY) {
      for x in Int(area.minX)..<Int(area.maxX) {
        let pixel = self[x, y]
        sums.red += Int(pixel.red)
        sums.green += Int(pixel.green)
        sums.blue += Int(pixel.blue)
        sums.alpha += Int(pixel.alpha)
      }
    }
    guard sums.alpha > 0 else { return nil }
    let whole = CGFloat(sums.alpha)
    return Redaction.Color(
      red: CGFloat(sums.red) / whole, green: CGFloat(sums.green) / whole,
      blue: CGFloat(sums.blue) / whole)
  }
}

/// Numbers that look random and are the same for the same seed, so that a pattern does not flicker.
private struct Random {
  var state: UInt64

  mutating func fraction() -> CGFloat {
    state &+= 0x9e37_79b9_7f4a_7c15
    var value = state
    value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
    value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
    return CGFloat((value ^ (value >> 31)) >> 11) / CGFloat(1 << 53)
  }
}

extension Bitmap {
  /// The picture with `drawing` as one flat layer. Nothing of what was hidden or cut off is in it.
  package func drawn(_ drawing: Drawing) throws -> Bitmap {
    let extent = drawing.extent(of: pixels)
    guard let part = image.cropping(to: extent) else { throw BitmapError.empty }
    let canvas = try Canvas(size: extent.size, opaque: image.isOpaque)
    let context = canvas.context
    context.interpolationQuality = .none
    context.setBlendMode(.copy)
    context.draw(part, in: CGRect(origin: .zero, size: extent.size))
    for patch in try Redaction(picture: self, drawing: drawing).patches() {
      context.draw(
        patch.image,
        in: CGRect(
          x: patch.area.minX - extent.minX, y: extent.maxY - patch.area.maxY,
          width: patch.area.width,
          height: patch.area.height))
    }
    context.setBlendMode(.normal)
    context.translateBy(x: -extent.minX, y: extent.maxY)
    context.scaleBy(x: 1, y: -1)
    Painter(context: context, scale: scale).paint(drawing, on: extent)
    return Bitmap(image: try canvas.image(), scale: scale)
  }
}
