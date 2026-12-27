import CoreGraphics
import CoreText
import Foundation
import ImageIO
import NookshotCore
import Testing

private let area = CGRect(x: 60, y: 40, width: 200, height: 48)
private let red = Style(ink: .red, thickness: .regular)

/// A white page with `text` inside `area`, and a coloured frame far outside.
private func page(_ text: String, at place: CGPoint = CGPoint(x: 64, y: 44)) throws -> Bitmap {
  try bitmap(width: 320, height: 128) { context in
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 320, height: 128))
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 320, height: 20))
    let font = CTFontCreateWithName("Menlo" as CFString, 32, nil)
    let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
    let line = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: attributes))
    context.setFillColor(gray: 0, alpha: 1)
    context.textPosition = CGPoint(x: place.x, y: 128 - place.y - 30)
    CTLineDraw(line, context)
  }
}

private func bytes(_ bitmap: Bitmap) throws -> [UInt8] {
  Array(try #require(bitmap.image.dataProvider?.data) as Data)
}

private let hiders: [Mark.Shape] = [.blur(area, seed: 7), .pixelate(area, seed: 7), .cover(area)]

/// The mosaic of most programs: each block is the mean of what was there.
private func usualMosaic(_ picture: Bitmap, cell: Int) throws -> Bitmap {
  let part = try picture.cropped(to: area)
  let columns = Int(area.width) / cell
  let rows = Int(area.height) / cell
  return try bitmap(width: columns, height: rows) { context in
    context.interpolationQuality = .high
    context.draw(part.image, in: CGRect(x: 0, y: 0, width: columns, height: rows))
  }
}

private func distance(_ first: Bitmap, _ second: Bitmap) throws -> Int {
  zip(try bytes(first), try bytes(second)).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
}

/// Puts every candidate through the same steps and takes the one that looks most like `result`.
private func readBack(_ result: Bitmap, candidates: [String], hide: (Bitmap) throws -> Bitmap)
  throws -> String?
{
  try candidates.map { ($0, try distance(hide(page($0)), result)) }.min { $0.1 < $1.1 }?.0
}

private let secrets = ["4711", "4712", "4117", "9711", "0000", "1234", "8888", "3838"]

@Test func attackReadsTheUsualMosaic() throws {
  for secret in secrets {
    let result = try usualMosaic(page(secret), cell: 16)
    #expect(try readBack(result, candidates: secrets) { try usualMosaic($0, cell: 16) } == secret)
  }
}

@Test(arguments: hiders)
func attackLearnsNothingFromOurs(_ shape: Mark.Shape) throws {
  let drawing = Drawing(marks: [Mark(shape: shape, style: red)])
  let results = try secrets.map { try bytes(page($0).drawn(drawing)) }
  #expect(Set(results).count == 1)
  // The pages do differ, so the test would notice when something came through.
  #expect(Set(try secrets.map { try bytes(page($0)) }).count == secrets.count)
}

@Test func attackFindsWhatIsNotHidden() throws {
  let small = Mark(shape: .blur(area.insetBy(dx: 30, dy: 0), seed: 7), style: red)
  let results = try secrets.map { try bytes(page($0).drawn(Drawing(marks: [small]))) }
  #expect(Set(results).count > 1)
}

@Test(arguments: Thickness.allCases)
func oneHiddenAreaDoesNotColorTheNext(_ thickness: Thickness) throws {
  let style = Style(ink: .red, thickness: thickness)
  let left = CGRect(x: 60, y: 40, width: 100, height: 48)
  let right = CGRect(x: 160, y: 30, width: 110, height: 70)
  let overlapping = CGRect(x: 100, y: 60, width: 90, height: 40)
  let marks = [
    Mark(shape: .pixelate(left, seed: 1), style: style),
    Mark(shape: .blur(right, seed: 2), style: style),
    Mark(shape: .pixelate(overlapping, seed: 3), style: style),
  ]
  let results = try secrets.map { try bytes(page($0).drawn(Drawing(marks: marks))) }
  #expect(Set(results).count == 1)
}

@Test func whatIsCutOffColorsNothing() throws {
  let crop = CGRect(x: 60, y: 90, width: 200, height: 30)
  let mark = Mark(shape: .blur(CGRect(x: 50, y: 88, width: 100, height: 40), seed: 5), style: red)
  let results = try secrets.map {
    try bytes(page($0, at: CGPoint(x: 64, y: 58)).drawn(Drawing(marks: [mark], crop: crop)))
  }
  #expect(Set(results).count == 1)
}

/// Secrets that lie only in the outermost pixels, of which the area covers a part.
@Test func fractionsOfAPixelAreHiddenWhole() throws {
  let ragged = CGRect(x: 60.6, y: 40.6, width: 198.8, height: 46.8)
  let edge = [
    CGRect(x: 60, y: 40, width: 200, height: 1), CGRect(x: 60, y: 87, width: 200, height: 1),
    CGRect(x: 60, y: 40, width: 1, height: 48), CGRect(x: 259, y: 40, width: 1, height: 48),
  ]
  let pages = try [0.0, 0.5].map { gray in
    try bitmap(width: 320, height: 128) { context in
      context.setFillColor(gray: 1, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: 320, height: 128))
      context.setFillColor(gray: gray, alpha: 1)
      for line in edge {
        context.fill(
          CGRect(x: line.minX, y: 128 - line.maxY, width: line.width, height: line.height))
      }
    }
  }
  for shape in [Mark.Shape.blur(ragged, seed: 7), .pixelate(ragged, seed: 7), .cover(ragged)] {
    let drawing = Drawing(marks: [Mark(shape: shape, style: red)])
    #expect(Set(try pages.map { try bytes($0.drawn(drawing)) }).count == 1)
  }
}

@Test func hiddenAreaFitsItsSurroundings() throws {
  let picture = try page("")
  let drawn = try picture.drawn(Drawing(marks: [Mark(shape: .blur(area, seed: 7), style: red)]))
  let inside = try color(of: drawn, x: 160, y: 60)
  #expect(inside[0] > 120 && abs(inside[0] - inside[1]) < 12)
  #expect(try color(of: drawn, x: 10, y: 10) == [255, 255, 255, 255])
}

@Test func hiddenAreaWithoutSurroundingsIsStillHidden() throws {
  let whole = CGRect(x: -10, y: -10, width: 400, height: 200)
  for shape in [Mark.Shape.blur(whole, seed: 1), .pixelate(whole, seed: 1)] {
    let drawing = Drawing(marks: [Mark(shape: shape, style: red)])
    #expect(Set(try secrets.map { try bytes(page($0).drawn(drawing)) }).count == 1)
  }
}

@Test func filesHoldNothingButTheResult() throws {
  let drawing = Drawing(marks: [Mark(shape: .blur(area, seed: 7), style: red)])
  for secret in secrets.prefix(2) {
    let png = try page(secret).drawn(drawing).encoded(as: .png)
    #expect(
      Set(chunks(of: png)).isSubset(of: [
        "IHDR", "sRGB", "gAMA", "cHRM", "iCCP", "pHYs", "eXIf", "IDAT", "IEND",
      ]))
    let jpg = try page(secret).drawn(drawing).encoded(as: .jpg)
    for data in [png, jpg] {
      let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
      #expect(CGImageSourceGetCount(source) == 1)
    }
    #expect(starts(of: jpg) == 1)
  }
  let results = try secrets.map { try page($0).drawn(drawing).encoded(as: .jpg) }
  #expect(Set(results).count == 1)
}

private func chunks(of png: Data) -> [String] {
  let bytes = Array(png)
  var names: [String] = []
  var place = 8
  while place + 8 <= bytes.count {
    let length = bytes[place..<place + 4].reduce(0) { $0 << 8 | Int($1) }
    names.append(String(decoding: bytes[place + 4..<place + 8], as: UTF8.self))
    place += length + 12
  }
  return names
}

/// How many pictures begin in a jpg. A thumbnail would be a second one.
private func starts(of jpg: Data) -> Int {
  let bytes = Array(jpg)
  return zip(bytes, zip(bytes.dropFirst(), bytes.dropFirst(2))).filter {
    $0 == 0xff && $1.0 == 0xd8 && $1.1 == 0xff
  }.count
}
