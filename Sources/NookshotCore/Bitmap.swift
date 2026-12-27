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
  package static func blank(size: CGSize) throws -> Bitmap {
    Bitmap(image: try Canvas(size: size, opaque: true).image(), scale: 1)
  }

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
    let pixels = try canvas.pixels()
    var left = pixels.width
    var right = -1
    var top = pixels.height
    var bottom = -1
    for row in 0..<pixels.height {
      guard let first = (0..<pixels.width).first(where: { pixels[$0, row].alpha != 0 }) else {
        continue
      }
      let last = (first..<pixels.width).last { pixels[$0, row].alpha != 0 } ?? first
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

/// The values of a picture, counted from the upper left.
struct Pixels {
  let width: Int
  let height: Int
  private let stride: Int
  private let bytes: [UInt8]

  init(width: Int, height: Int, stride: Int, bytes: [UInt8]) {
    self.width = width
    self.height = height
    self.stride = stride
    self.bytes = bytes
  }

  subscript(x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
    let start = y * stride + x * 4
    return (bytes[start + 2], bytes[start + 1], bytes[start], bytes[start + 3])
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

  func pixels() throws -> Pixels {
    guard let data = try image().dataProvider?.data as Data? else { throw BitmapError.notDrawn }
    return Pixels(
      width: context.width, height: context.height, stride: context.bytesPerRow, bytes: Array(data))
  }
}
