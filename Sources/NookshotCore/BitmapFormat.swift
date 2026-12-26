import CoreGraphics
package import Foundation
import ImageIO
package import UniformTypeIdentifiers

package enum BitmapFormat: String, Sendable, CaseIterable, Codable {
  case png
  case jpg

  package var type: UTType {
    switch self {
    case .png: .png
    case .jpg: .jpeg
    }
  }
}

extension Bitmap {
  private static let pointsPerInch = 72.0

  /// The bytes of a file. Its density says how large the picture is meant to be shown.
  package func encoded(as format: BitmapFormat, quality: Double = 0.9) throws -> Data {
    let source = format == .jpg ? try flattened() : self
    let data = NSMutableData()
    guard
      let destination = CGImageDestinationCreateWithData(
        data, format.type.identifier as CFString, 1, nil)
    else {
      throw BitmapError.notEncoded
    }
    let density = Self.pointsPerInch * scale
    let properties =
      [
        kCGImageDestinationLossyCompressionQuality: min(1, max(0, quality)),
        kCGImagePropertyDPIWidth: density,
        kCGImagePropertyDPIHeight: density,
      ] as [CFString: Any]
    CGImageDestinationAddImage(destination, source.image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { throw BitmapError.notEncoded }
    return data as Data
  }

  /// The picture on white, for a format without transparency.
  private func flattened() throws -> Bitmap {
    if image.isOpaque { return self }
    let canvas = try Canvas(size: pixels, opaque: true)
    let area = CGRect(origin: .zero, size: pixels)
    canvas.context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
    canvas.context.fill(area)
    canvas.context.draw(image, in: area)
    return Bitmap(image: try canvas.image(), scale: scale)
  }

  package static func decoded(_ data: Data) throws -> Bitmap {
    guard
      let source = CGImageSourceCreateWithData(data as CFData, nil),
      let image = CGImageSourceCreateImageAtIndex(
        source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    else { throw BitmapError.notDrawn }
    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    let density = properties?[kCGImagePropertyDPIWidth] as? Double ?? pointsPerInch
    return Bitmap(image: image, scale: max(1, (density / pointsPerInch).rounded()))
  }
}
