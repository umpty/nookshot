package import CoreGraphics
package import Foundation

/// Makes a GIF from pictures of the same size.
///
/// The colours are chosen once for the whole film, from a sample of it, so that nothing flickers.
package struct Gif {
  private let width: Int
  private let height: Int
  private var writer: GifWriter

  /// `samples` are pictures from everywhere in the film.
  package init(size: CGSize, samples: [CGImage]) throws {
    width = Int(size.width)
    height = Int(size.height)
    var histogram = GifPalette.Histogram()
    for sample in samples { histogram.add(try Self.frame(sample, width: width, height: height)) }
    writer = GifWriter(width: width, height: height, palette: GifPalette(histogram))
  }

  /// Adds a picture that is shown for `time` hundredths of a second.
  package mutating func add(_ picture: CGImage, time: Int) throws {
    writer.add(try Self.frame(picture, width: width, height: height), time: time)
  }

  package mutating func finish() -> Data { writer.finish() }

  private static func frame(_ picture: CGImage, width: Int, height: Int) throws -> GifFrame {
    let canvas = try Canvas(size: CGSize(width: width, height: height), opaque: true)
    canvas.context.interpolationQuality = .high
    canvas.context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
    return try canvas.pixels().frame()
  }
}

extension Pixels {
  fileprivate func frame() -> GifFrame {
    var colors: [GifColor] = []
    colors.reserveCapacity(width * height)
    for y in 0..<height {
      for x in 0..<width {
        let pixel = self[x, y]
        colors.append(GifColor(red: Int(pixel.red), green: Int(pixel.green), blue: Int(pixel.blue)))
      }
    }
    return GifFrame(width: width, height: height, colors: colors)
  }
}
