package import CoreGraphics
import Foundation

/// Pixels and how many of them make one point.
package struct Bitmap: Sendable {
  package let image: CGImage
  package let scale: CGFloat

  package init(image: CGImage, scale: CGFloat) {
    self.image = image
    self.scale = scale
  }

  package var pixels: CGSize { CGSize(width: image.width, height: image.height) }
  package var points: CGSize { CGSize(width: pixels.width / scale, height: pixels.height / scale) }
}

package enum BitmapError: Error, Equatable {
  case empty
  case notDrawn
  case notEncoded
}

package enum Density: String, Sendable, CaseIterable, Codable {
  case full
  case single
}

extension Bitmap {
  /// The part inside `area`, in pixels from the upper left, as an sRGB copy that does not hold on to the rest.
  package func cropped(to area: CGRect) throws -> Bitmap {
    let area = area.integral.intersection(CGRect(origin: .zero, size: pixels))
    guard area.width >= 1, area.height >= 1, let part = image.cropping(to: area) else {
      throw BitmapError.empty
    }
    return try Bitmap(image: part, scale: scale).redrawn(size: area.size, scale: scale)
  }

  /// The part that is not fully transparent.
  package func trimmed() throws -> Bitmap {
    if image.isOpaque { return self }
    let canvas = try Canvas(size: pixels, opaque: false)
    canvas.context.draw(image, in: CGRect(origin: .zero, size: pixels))
    guard let bytes = try canvas.image().dataProvider?.data as Data? else {
      throw BitmapError.notDrawn
    }
    let stride = canvas.context.bytesPerRow
    let alpha = 3
    var left = image.width
    var right = -1
    var top = image.height
    var bottom = -1
    bytes.forEachRow(stride: stride, count: image.height) { row, values in
      guard let first = (0..<image.width).first(where: { values[$0 * 4 + alpha] != 0 }) else {
        return
      }
      let last = (first..<image.width).last { values[$0 * 4 + alpha] != 0 } ?? first
      left = min(left, first)
      right = max(right, last)
      top = min(top, row)
      bottom = max(bottom, row)
    }
    guard right >= left else { throw BitmapError.empty }
    return try cropped(
      to: CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1))
  }

  /// An sRGB copy of eight bits per channel, so that the colours are right in programs that ignore profiles.
  package func standard(density: Density = .full) throws -> Bitmap {
    switch density {
    case .full: try redrawn(size: pixels, scale: scale)
    case .single:
      try redrawn(
        size: CGSize(
          width: max(1, (pixels.width / scale).rounded()),
          height: max(1, (pixels.height / scale).rounded())),
        scale: 1
      )
    }
  }

  /// A copy that fits inside `size` points at `scale`, never larger than the original.
  package func thumbnail(fitting size: CGSize, scale: CGFloat) throws -> Bitmap {
    let ratio = min(1, size.width * scale / pixels.width, size.height * scale / pixels.height)
    return try redrawn(
      size: CGSize(
        width: max(1, (pixels.width * ratio).rounded()),
        height: max(1, (pixels.height * ratio).rounded())),
      scale: scale
    )
  }

  private func redrawn(size: CGSize, scale: CGFloat) throws -> Bitmap {
    let canvas = try Canvas(size: size, opaque: image.isOpaque)
    canvas.context.interpolationQuality = size == pixels ? .none : .high
    canvas.context.draw(image, in: CGRect(origin: .zero, size: size))
    return Bitmap(image: try canvas.image(), scale: scale)
  }
}

extension CGImage {
  var isOpaque: Bool {
    switch alphaInfo {
    case .none, .noneSkipFirst, .noneSkipLast: true
    default: false
    }
  }
}

extension Data {
  /// Calls `body` for each row with its bytes, counted from zero.
  fileprivate func forEachRow(stride: Int, count: Int, _ body: (Int, Data) -> Void) {
    for row in 0..<count {
      let start = startIndex + row * stride
      body(row, Data(self[start..<start + stride]))
    }
  }
}

/// A bitmap in sRGB to draw into.
struct Canvas {
  let context: CGContext

  init(size: CGSize, opaque: Bool) throws {
    let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
    guard
      let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = unsafe CGContext(
        // SAFETY: no buffer is passed, the context allocates and frees its own.
        data: nil,
        width: Int(size.width),
        height: Int(size.height),
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      )
    else { throw BitmapError.notDrawn }
    self.context = context
  }

  func image() throws -> CGImage {
    guard let image = context.makeImage() else { throw BitmapError.notDrawn }
    return image
  }
}
