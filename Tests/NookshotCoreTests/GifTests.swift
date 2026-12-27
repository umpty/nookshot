import CoreGraphics
import Foundation
import ImageIO
import NookshotCore
import Testing
import UniformTypeIdentifiers

private struct Film {
  let frames: [Bitmap]
  let delays: [Double]
  let loops: Int?

  init(_ data: Data) throws {
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let count = CGImageSourceGetCount(source)
    frames = try (0..<count).map {
      Bitmap(image: try #require(CGImageSourceCreateImageAtIndex(source, $0, nil)), scale: 1)
    }
    delays = try (0..<count).map { index in
      let all = try #require(
        CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any])
      let gif = try #require(all[kCGImagePropertyGIFDictionary as String] as? [String: Any])
      return try #require(gif[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double)
    }
    let properties = CGImageSourceCopyProperties(source, nil) as? [String: Any]
    loops =
      (properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any])?[
        kCGImagePropertyGIFLoopCount as String] as? Int
  }
}

/// A window with text on a desktop, and a pointer at a place that changes.
private func scene(_ step: Int, width: Int = 320, height: Int = 200) throws -> CGImage {
  try bitmap(width: width, height: height) { context in
    context.setFillColor(red: 0.36, green: 0.52, blue: 0.6, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 40, y: 30, width: width - 100, height: height - 60))
    context.setFillColor(red: 0.9, green: 0.16, blue: 0.18, alpha: 1)
    context.fillEllipse(in: CGRect(x: 20 + step * 12, y: 40 + step * 5, width: 16, height: 16))
  }.image
}

private func gif(_ pictures: [CGImage], time: Int = 7) throws -> Data {
  var gif = try Gif(
    size: CGSize(width: pictures[0].width, height: pictures[0].height), samples: pictures)
  for picture in pictures { try gif.add(picture, time: time) }
  return gif.finish()
}

private func distance(_ first: Bitmap, _ second: CGImage) throws -> Double {
  let other = Bitmap(image: second, scale: 1)
  var sum = 0
  var count = 0
  for y in stride(from: 0, to: Int(first.pixels.height), by: 7) {
    for x in stride(from: 0, to: Int(first.pixels.width), by: 7) {
      sum += zip(try color(of: first, x: x, y: y), try color(of: other, x: x, y: y)).reduce(0) {
        $0 + abs($1.0 - $1.1)
      }
      count += 3
    }
  }
  return Double(sum) / Double(count)
}

@Test func otherReaderSeesTheSameFilm() throws {
  let scenes = try (0..<12).map { try scene($0) }
  let film = try Film(gif(scenes))
  #expect(film.frames.count == 12 && film.loops == 0)
  #expect(film.delays.allSatisfy { abs($0 - 0.07) < 0.001 })
  for (frame, scene) in zip(film.frames, scenes) {
    #expect(frame.pixels == CGSize(width: 320, height: 200))
    #expect(try distance(frame, scene) < 2)
  }
}

@Test func restCostsNothing() throws {
  let still = try Array(repeating: scene(0), count: 50)
  let film = try Film(gif(still))
  #expect(film.frames.count == 1)
  #expect(abs((film.delays.first ?? 0) - 3.5) < 0.001)
  #expect(try gif(still).count == gif([still[0]]).count)
}

@Test func veryLongRestIsKeptInParts() throws {
  let film = try Film(gif([scene(0), scene(1)], time: 100_000))
  #expect(abs(film.delays.reduce(0, +) - 2000) < 0.1)
  #expect(try distance(film.frames[1], scene(0)) < 2)
}

@Test func noiseOfAVideoIsNotStored() throws {
  var random = SeededGenerator(state: 3)
  let clean = try scene(0)
  let noisy = try (0..<6).map { _ in
    try bitmap(width: 320, height: 200) { context in
      context.draw(clean, in: CGRect(x: 0, y: 0, width: 320, height: 200))
      for _ in 0..<4000 {
        let gray = CGFloat.random(in: 0...1, using: &random)
        context.setFillColor(gray: gray, alpha: 0.012)
        context.fill(
          CGRect(
            x: Int.random(in: 0..<320, using: &random), y: Int.random(in: 0..<200, using: &random),
            width: 1, height: 1))
      }
    }.image
  }
  #expect(try gif(noisy).count < 2 * gif([clean]).count)
}

@Test func randomPicturesFillEveryCodeAndSurvive() throws {
  var random = SeededGenerator(state: 9)
  for size in [1, 2, 17, 150] {
    let pictures = try (0..<3).map { _ in
      try bitmap(width: size, height: size) { context in
        for y in 0..<size {
          for x in 0..<size {
            let level = [CGFloat(0), 0.25, 0.5, 0.75, 1]
            context.setFillColor(
              red: level.randomElement(using: &random) ?? 0,
              green: level.randomElement(using: &random) ?? 0,
              blue: level.randomElement(using: &random) ?? 0, alpha: 1)
            context.fill(CGRect(x: x, y: y, width: 1, height: 1))
          }
        }
      }.image
    }
    let film = try Film(gif(pictures))
    #expect(film.frames.count == 3)
    for (frame, picture) in zip(film.frames, pictures) { #expect(try distance(frame, picture) < 3) }
  }
}

@Test func smoothColorsStayCloseInTheMean() throws {
  let gradient = try bitmap(width: 256, height: 128) { context in
    for x in 0..<256 {
      for band in 0..<8 {
        context.setFillColor(
          red: CGFloat(x) / 255, green: CGFloat(band) / 7, blue: 1 - CGFloat(x) / 255, alpha: 1)
        context.fill(CGRect(x: x, y: band * 16, width: 1, height: 16))
      }
    }
  }.image
  #expect(try distance(Film(gif([gradient])).frames[0], gradient) < 9)
}

/// A scene with the faint noise that the compression of a video leaves behind.
private func noisyScene(_ step: Int, _ random: inout SeededGenerator) throws -> CGImage {
  let clean = try scene(step)
  return try bitmap(width: 320, height: 200) { context in
    context.draw(clean, in: CGRect(x: 0, y: 0, width: 320, height: 200))
    for _ in 0..<6000 {
      context.setFillColor(gray: Bool.random(using: &random) ? 1 : 0, alpha: 0.012)
      let place = CGPoint(
        x: Int.random(in: 0..<320, using: &random), y: Int.random(in: 0..<200, using: &random))
      context.fill(CGRect(origin: place, size: CGSize(width: 1, height: 1)))
    }
  }.image
}

@Test func muchSmallerThanTheEncoderOfTheSystemForAVideo() throws {
  var random = SeededGenerator(state: 5)
  let scenes = try (0..<12).map { try noisyScene($0, &random) }
  let data = NSMutableData()
  let other = try #require(
    CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, scenes.count, nil))
  for scene in scenes { CGImageDestinationAddImage(other, scene, nil) }
  #expect(CGImageDestinationFinalize(other))
  let ours = try gif(scenes)
  #expect(ours.count * 3 < data.length, "\(ours.count) and \(data.length)")
  let film = try Film(ours)
  #expect(try distance(film.frames[11], scenes[11]) < 3)
}
