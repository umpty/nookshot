import CoreGraphics
import Foundation
import ImageIO
import NookshotCore
import Testing

/// Reads one pixel, from the upper left, as red, green, blue and alpha in sRGB.
func color(of bitmap: Bitmap, x: Int, y: Int) throws -> [Int] {
  let pixel = try #require(bitmap.image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
  let copy = try NookshotCoreTests.bitmap(width: 1, height: 1, opaque: false) { context in
    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
  }
  let bytes = try #require(copy.image.dataProvider?.data) as Data
  return bytes.prefix(4).map(Int.init)
}

func bitmap(
  width: Int, height: Int, scale: CGFloat = 2, space name: CFString = CGColorSpace.sRGB,
  opaque: Bool = true,
  draw: (CGContext) -> Void = { _ in }
) throws -> Bitmap {
  let space = try #require(CGColorSpace(name: name))
  let alpha: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
  // SAFETY: the context allocates its own buffer.
  let context = try #require(
    unsafe CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
      bitmapInfo: alpha.rawValue))
  draw(context)
  return Bitmap(image: try #require(context.makeImage()), scale: scale)
}

private func properties(of data: Data) throws -> [String: Any] {
  let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
  return try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
}

private func isNear(_ first: [Int], _ second: [Int], within distance: Int) -> Bool {
  zip(first, second).allSatisfy { abs($0 - $1) <= distance }
}

@Test func cropTakesThePartFromTheUpperLeft() throws {
  let source = try bitmap(width: 40, height: 20) { context in
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 10, width: 20, height: 10))
  }
  let part = try source.cropped(to: CGRect(x: 10, y: 5, width: 20, height: 10))
  #expect(part.pixels == CGSize(width: 20, height: 10))
  #expect(try color(of: part, x: 0, y: 0) == [255, 0, 0, 255])
  #expect(try color(of: part, x: 9, y: 4) == [255, 0, 0, 255])
  #expect(try color(of: part, x: 10, y: 4) == [0, 0, 0, 255])
  #expect(try color(of: part, x: 9, y: 5) == [0, 0, 0, 255])
}

@Test func cropOutsideThePictureFails() throws {
  let source = try bitmap(width: 10, height: 10)
  #expect(throws: BitmapError.empty) {
    try source.cropped(to: CGRect(x: 20, y: 0, width: 5, height: 5))
  }
}

@Test(arguments: [BitmapFormat.png, .jpg])
func wideColorsAreConvertedAndTagged(_ format: BitmapFormat) throws {
  // P3 (0.4, 0.6, 0.4) is sRGB (85, 155, 97) of 255 by the published matrices.
  let source = try bitmap(width: 32, height: 32, space: CGColorSpace.displayP3) { context in
    context.setFillColor([0.4, 0.6, 0.4, 1].withComponents(in: CGColorSpace.displayP3))
    context.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
  }
  let data = try source.standard().encoded(as: format, quality: 1)
  let profile = try #require(properties(of: data)["ProfileName"] as? String)
  #expect(profile.contains("sRGB"))
  let result = try color(of: Bitmap.decoded(data), x: 16, y: 16)
  #expect(isNear(result, [85, 155, 97, 255], within: 3), "\(result)")
}

@Test(arguments: [BitmapFormat.png, .jpg], [CGFloat(1), 2])
func fileSaysHowLargeItIsShown(_ format: BitmapFormat, _ scale: CGFloat) throws {
  let data = try bitmap(width: 20, height: 20, scale: scale).encoded(as: format)
  let density = try #require(properties(of: data)["DPIWidth"] as? Double)
  #expect(abs(density - 72 * scale) < 1)
  #expect(try Bitmap.decoded(data).scale == scale)
}

@Test func singleDensityHalvesTheSize() throws {
  let small = try bitmap(width: 41, height: 20).standard(density: .single)
  #expect(small.pixels == CGSize(width: 21, height: 10))
  #expect(small.scale == 1)
}

@Test func transparencySurvivesInPngAndIsWhiteInJpg() throws {
  let source = try bitmap(width: 16, height: 16, opaque: false).standard()
  #expect(try color(of: Bitmap.decoded(source.encoded(as: .png)), x: 8, y: 8) == [0, 0, 0, 0])
  #expect(
    try color(of: Bitmap.decoded(source.encoded(as: .jpg)), x: 8, y: 8) == [255, 255, 255, 255])
}

@Test func trimKeepsWhatCanBeSeen() throws {
  let source = try bitmap(width: 30, height: 20, opaque: false) { context in
    context.setFillColor(red: 1, green: 0, blue: 0, alpha: 0.1)
    context.fill(CGRect(x: 4, y: 3, width: 10, height: 5))
  }
  #expect(try source.trimmed().pixels == CGSize(width: 10, height: 5))
  #expect(try bitmap(width: 9, height: 9).trimmed().pixels == CGSize(width: 9, height: 9))
  #expect(throws: BitmapError.empty) { try bitmap(width: 9, height: 9, opaque: false).trimmed() }
}

@Test func thumbnailFitsAndNeverGrows() throws {
  let source = try bitmap(width: 400, height: 100)
  let thumbnail = try source.thumbnail(fitting: CGSize(width: 100, height: 100), scale: 2)
  #expect(thumbnail.pixels == CGSize(width: 200, height: 50))
  let small = try bitmap(width: 10, height: 10).thumbnail(
    fitting: CGSize(width: 100, height: 100), scale: 2)
  #expect(small.pixels == CGSize(width: 10, height: 10))
}

@Test func lowerQualityMakesASmallerFile() throws {
  let source = try bitmap(width: 200, height: 200) { context in
    for step in 0..<200 {
      context.setFillColor(
        red: Double(step % 7) / 7, green: Double(step % 5) / 5, blue: Double(step % 3) / 3, alpha: 1
      )
      context.fill(CGRect(x: step, y: step * 37 % 200, width: 40, height: 9))
    }
  }
  #expect(
    try source.encoded(as: .jpg, quality: 0.3).count < source.encoded(as: .jpg, quality: 0.95).count
  )
}

@Test func damagedFileIsRefused() {
  #expect(throws: BitmapError.self) { try Bitmap.decoded(Data("not a picture".utf8)) }
}

extension [CGFloat] {
  fileprivate func withComponents(in name: CFString) -> CGColor {
    guard let space = CGColorSpace(name: name) else { return CGColor(gray: 0, alpha: 1) }
    // SAFETY: the array holds a value for each component and alpha.
    return unsafe CGColor(colorSpace: space, components: self) ?? CGColor(gray: 0, alpha: 1)
  }
}
