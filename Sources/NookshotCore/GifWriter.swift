import Foundation

/// Writes an animated GIF that stays small: only what changed is stored, and a change that nobody sees is none.
struct GifWriter {
  /// Two colours this near are the same to the eye. The noise of a compressed video stays below it.
  private static let still = 9 * 6 * 6
  /// Below this error a colour is used as it is, so that plain areas and text have no pattern.
  private static let plain = 9 * 5 * 5
  private static let ditherStrength = 20
  /// An ordered pattern does not move between frames, so it costs nothing in areas that stand still.
  private static let pattern: [Int] = [
    0, 32, 8, 40, 2, 34, 10, 42, 48, 16, 56, 24, 50, 18, 58, 26, 12, 44, 4, 36, 14, 46, 6, 38, 60,
    28, 52, 20, 62, 30,
    54, 22, 3, 35, 11, 43, 1, 33, 9, 41, 51, 19, 59, 27, 49, 17, 57, 25, 15, 47, 7, 39, 13, 45, 5,
    37, 63, 31, 55, 23,
    61, 29, 53, 21,
  ]

  private let width: Int
  private let height: Int
  /// The number after the last colour stands for a pixel that stays as it is.
  private let transparent: UInt8
  /// How many bits a colour takes.
  private let depth: Int
  private var palette: GifPalette
  /// The colours that were asked for where a pixel was last stored.
  private var shown: [GifColor]
  private var isFirst = true
  private var waiting: (image: Data, time: Int)?
  private(set) var data = Data()

  init(width: Int, height: Int, palette: GifPalette) {
    self.width = width
    self.height = height
    self.palette = palette
    transparent = UInt8(palette.colors.count)
    depth = max(2, Int.bitWidth - palette.colors.count.leadingZeroBitCount)
    shown = [GifColor](repeating: GifColor(red: 0, green: 0, blue: 0), count: width * height)
    writeHeader()
  }

  private mutating func writeHeader() {
    data.append(contentsOf: Array("GIF89a".utf8))
    data.append(short: width)
    data.append(short: height)
    data.append(contentsOf: [0xf0 | UInt8(depth - 1), 0, 0])
    for index in 0..<1 << depth {
      let color =
        palette.colors.indices.contains(index)
        ? palette.colors[index] : GifColor(red: 0, green: 0, blue: 0)
      let (red, green, blue) = color.channels
      data.append(contentsOf: [UInt8(red), UInt8(green), UInt8(blue)])
    }
    // Repeats without end.
    data.append(contentsOf: [0x21, 0xff, 0x0b] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])
  }

  /// Adds a frame that is shown for `time` hundredths of a second.
  mutating func add(_ frame: GifFrame, time: Int) {
    var left = width
    var right = -1
    var top = height
    var bottom = -1
    var indices = [UInt8](repeating: transparent, count: width * height)
    for y in 0..<height {
      for x in 0..<width {
        let place = y * width + x
        let color = frame.colors[place]
        if !isFirst, color.distance(to: shown[place]) <= Self.still { continue }
        shown[place] = color
        indices[place] = index(of: color, x: x, y: y)
        left = min(left, x)
        right = max(right, x)
        top = min(top, y)
        bottom = y
      }
    }
    if right < 0 {
      waiting?.time += time
      return
    }
    flush()
    waiting = (image(indices, left: left, top: top, right: right, bottom: bottom), time)
    isFirst = false
  }

  /// The finished file.
  mutating func finish() -> Data {
    flush()
    data.append(0x3b)
    return data
  }

  private mutating func flush() {
    guard let waiting else { return }
    self.waiting = nil
    // The largest delay is about eleven minutes. A longer rest is several frames of nothing new.
    var rest = max(2, waiting.time)
    var image = waiting.image
    while rest > 0 {
      let time = min(rest, 65_535)
      data.append(contentsOf: [0x21, 0xf9, 4, 0b0000_0101])
      data.append(short: time)
      data.append(contentsOf: [transparent, 0])
      data.append(image)
      rest -= time
      image = self.image([transparent], left: 0, top: 0, right: 0, bottom: 0, rowLength: 1)
    }
  }

  private mutating func index(of color: GifColor, x: Int, y: Int) -> UInt8 {
    let nearest = palette.index(of: color)
    if color.distance(to: palette.colors[nearest]) <= Self.plain { return UInt8(nearest) }
    let step = (Self.pattern[(y & 7) * 8 + (x & 7)] - 32) * Self.ditherStrength / 32
    let (red, green, blue) = color.channels
    func shifted(_ value: Int) -> Int { min(255, max(0, value + step)) }
    return UInt8(
      palette.index(of: GifColor(red: shifted(red), green: shifted(green), blue: shifted(blue))))
  }

  private func image(
    _ indices: [UInt8], left: Int, top: Int, right: Int, bottom: Int, rowLength: Int? = nil
  ) -> Data {
    let rowLength = rowLength ?? width
    var part: [UInt8] = []
    part.reserveCapacity((right - left + 1) * (bottom - top + 1))
    for y in top...bottom { part += indices[y * rowLength + left...y * rowLength + right] }
    var result = Data([0x2c])
    for value in [left, top, right - left + 1, bottom - top + 1] { result.append(short: value) }
    result.append(contentsOf: [0, UInt8(depth)])
    let packed = GifCompression.pack(part, depth: depth)
    for start in stride(from: 0, to: packed.count, by: 255) {
      let block = packed[start..<min(start + 255, packed.count)]
      result.append(UInt8(block.count))
      result.append(contentsOf: block)
    }
    result.append(0)
    return result
  }
}

/// The compression of GIF: codes of growing length for runs seen before.
enum GifCompression {
  private static let mostCodes = 4096

  /// `values` take `depth` bits each.
  static func pack(_ values: [UInt8], depth: Int) -> [UInt8] {
    let clear = 1 << depth
    let end = clear + 1
    var bits = BitWriter()
    var length = depth + 1
    var next = end + 1
    // The code of a run and the value after it lead to the code of the longer run.
    var table = [UInt16](repeating: 0, count: mostCodes << 8)
    var used: [Int] = []
    bits.write(clear, length)
    guard var run = values.first.map(Int.init) else {
      bits.write(end, length)
      return bits.finish()
    }
    for value in values.dropFirst() {
      let place = run << 8 | Int(value)
      if table[place] != 0 {
        run = Int(table[place])
        continue
      }
      bits.write(run, length)
      if next < mostCodes {
        table[place] = UInt16(next)
        used.append(place)
        if next == 1 << length, length < 12 { length += 1 }
        next += 1
      } else {
        bits.write(clear, length)
        for place in used { table[place] = 0 }
        used.removeAll(keepingCapacity: true)
        length = depth + 1
        next = end + 1
      }
      run = Int(value)
    }
    bits.write(run, length)
    // A reader adds a code for this one too, which can make the last code longer.
    if next == 1 << length, length < 12, next < mostCodes { length += 1 }
    bits.write(end, length)
    return bits.finish()
  }

  private struct BitWriter {
    private var bytes: [UInt8] = []
    private var buffer = 0
    private var count = 0

    mutating func write(_ value: Int, _ length: Int) {
      buffer |= value << count
      count += length
      while count >= 8 {
        bytes.append(UInt8(buffer & 255))
        buffer >>= 8
        count -= 8
      }
    }

    mutating func finish() -> [UInt8] {
      if count > 0 { bytes.append(UInt8(buffer & 255)) }
      return bytes
    }
  }
}

extension Data {
  fileprivate mutating func append(short value: Int) {
    append(contentsOf: [UInt8(value & 255), UInt8(value >> 8 & 255)])
  }
}
