/// Up to 255 colours that fit a set of frames, and the way to the nearest one.
struct GifPalette {
  static let largest = 255
  private static let bits = 5
  private static let side = 1 << bits

  /// Counts colours with five bits per channel, and their exact sums.
  struct Histogram {
    fileprivate struct Bin {
      var count = 0
      var red = 0
      var green = 0
      var blue = 0
    }

    fileprivate var bins = [Bin](
      repeating: Bin(), count: GifPalette.side * GifPalette.side * GifPalette.side)

    mutating func add(_ frame: GifFrame) {
      for color in frame.colors {
        let (red, green, blue) = color.channels
        let index = GifPalette.bin(red, green, blue)
        bins[index].count += 1
        bins[index].red += red
        bins[index].green += green
        bins[index].blue += blue
      }
    }
  }

  let colors: [GifColor]
  /// The nearest colour for each value with six bits per channel, or -1 where nobody asked yet.
  private var nearest = [Int16](repeating: -1, count: 1 << 18)

  private static func bin(_ red: Int, _ green: Int, _ blue: Int) -> Int {
    let cut = 8 - bits
    return (red >> cut) << (2 * bits) | (green >> cut) << bits | blue >> cut
  }

  /// Splits the box with the largest spread until there are enough of them.
  init(_ histogram: Histogram, count: Int = GifPalette.largest) {
    var boxes = [Box(histogram.bins.filter { $0.count > 0 }.map(Point.init))]
    while boxes.count < count {
      guard let widest = boxes.indices.max(by: { boxes[$0].spread < boxes[$1].spread }),
        boxes[widest].spread > 0,
        let (first, second) = boxes[widest].split()
      else { break }
      boxes[widest] = first
      boxes.append(second)
    }
    colors = boxes.filter { !$0.points.isEmpty }.map(\.mean)
  }

  mutating func index(of color: GifColor) -> Int {
    let (red, green, blue) = color.channels
    let place = (red >> 2) << 12 | (green >> 2) << 6 | blue >> 2
    if nearest[place] >= 0 { return Int(nearest[place]) }
    var best = 0
    var least = Int.max
    for (index, candidate) in colors.enumerated() {
      let distance = color.distance(to: candidate)
      if distance < least {
        least = distance
        best = index
      }
    }
    nearest[place] = Int16(best)
    return best
  }

  private struct Point {
    let weight: Double
    let value: SIMD3<Double>

    init(_ bin: Histogram.Bin) {
      weight = Double(bin.count)
      value = SIMD3(Double(bin.red), Double(bin.green), Double(bin.blue)) / Double(bin.count)
    }
  }

  private struct Box {
    let points: [Point]
    let center: SIMD3<Double>
    /// How much is lost when every point becomes the centre, and along which channel most.
    let spread: Double
    let channel: Int

    init(_ points: [Point]) {
      self.points = points
      // A large plain area must not take all colours from the rest, so its weight counts less than fully.
      let weights = points.map { $0.weight.squareRoot() }
      let sum = max(weights.reduce(0, +), 1)
      center = zip(points, weights).reduce(SIMD3<Double>()) { $0 + $1.0.value * $1.1 } / sum
      var spreads = SIMD3<Double>()
      for (point, weight) in zip(points, weights) {
        let away = point.value - center
        spreads += away * away * weight
      }
      spread = points.count > 1 ? spreads.sum() : 0
      channel = (0..<3).max { spreads[$0] < spreads[$1] } ?? 0
    }

    var mean: GifColor {
      let sum = max(points.reduce(0) { $0 + $1.weight }, 1)
      let mean = points.reduce(SIMD3<Double>()) { $0 + $1.value * $1.weight } / sum
      return GifColor(
        red: Int(mean.x.rounded()), green: Int(mean.y.rounded()), blue: Int(mean.z.rounded()))
    }

    func split() -> (Box, Box)? {
      let low = points.filter { $0.value[channel] <= center[channel] }
      let high = points.filter { $0.value[channel] > center[channel] }
      return low.isEmpty || high.isEmpty ? nil : (Box(low), Box(high))
    }
  }
}

/// A colour of eight bits per channel in one number.
struct GifColor: Equatable {
  let value: UInt32

  init(red: Int, green: Int, blue: Int) {
    value = UInt32(red << 16 | green << 8 | blue)
  }

  var channels: (red: Int, green: Int, blue: Int) {
    (Int(value >> 16 & 255), Int(value >> 8 & 255), Int(value & 255))
  }

  /// Weighted the way the eye does.
  func distance(to other: GifColor) -> Int {
    let (first, second) = (channels, other.channels)
    let red = first.red - second.red
    let green = first.green - second.green
    let blue = first.blue - second.blue
    return 3 * red * red + 4 * green * green + 2 * blue * blue
  }
}

/// The colours of one frame from the upper left.
struct GifFrame {
  let width: Int
  let height: Int
  var colors: [GifColor]
}
