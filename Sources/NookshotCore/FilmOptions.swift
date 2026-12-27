package import CoreGraphics

package enum FilmFormat: String, Sendable, Codable, CaseIterable {
  case mp4
  case gif
}

package enum FilmCodec: String, Sendable, Codable, CaseIterable {
  case h264
  case hevc

  /// The longest side that every player and every encoder takes.
  var longestSide: CGFloat {
    switch self {
    case .h264: 4096
    case .hevc: 8192
    }
  }
}

/// How a recording is made.
package struct FilmOptions: Sendable, Codable, Equatable {
  package var format = FilmFormat.mp4
  package var codec = FilmCodec.h264
  package var framesPerSecond = 30
  /// The widest a GIF gets, in pixels. Zero is as wide as on the screen.
  package var gifWidth = 800
  package var systemSound = false
  package var microphone = false
  package var pointer = true
  package var clicks = false

  package static let rates = [30, 60]
  package static let gifWidths = [0, 480, 640, 800, 1200]

  package init() {}

  private enum CodingKeys: String, CodingKey {
    case format, codec, framesPerSecond, gifWidth, systemSound, microphone, pointer, clicks
  }

  /// Takes what it can read, and the usual value for the rest.
  package init(from decoder: any Decoder) throws {
    let values = try decoder.container(keyedBy: CodingKeys.self)
    func read<Value: Decodable>(_ key: CodingKeys, _ usual: Value) -> Value {
      (try? values.decode(Value.self, forKey: key)) ?? usual
    }
    format = read(.format, format)
    codec = read(.codec, codec)
    framesPerSecond = min(120, max(1, read(.framesPerSecond, framesPerSecond)))
    gifWidth = min(10_000, max(0, read(.gifWidth, gifWidth)))
    systemSound = read(.systemSound, systemSound)
    microphone = read(.microphone, microphone)
    pointer = read(.pointer, pointer)
    clicks = read(.clicks, clicks)
  }

  /// Whether sound is recorded. A GIF has none.
  package var hasSystemSound: Bool { systemSound && format == .mp4 }
  package var hasMicrophone: Bool { microphone && format == .mp4 }

  /// The size of a film of `area` pixels: even, and not larger than the codec takes.
  package func size(for area: CGSize) -> CGSize {
    let ratio = min(1, codec.longestSide / max(area.width, area.height))
    func even(_ value: CGFloat) -> CGFloat { max(2, (value * ratio / 2).rounded(.down) * 2) }
    return CGSize(width: even(area.width), height: even(area.height))
  }
}

/// The part of a film that is kept, in seconds.
package struct FilmRange: Sendable, Equatable {
  package static let shortest = 0.1

  package let duration: Double
  package private(set) var start: Double
  package private(set) var end: Double

  package init(duration: Double) {
    self.duration = max(0, duration)
    start = 0
    end = self.duration
  }

  package var isWhole: Bool { start == 0 && end == duration }
  package var length: Double { end - start }

  package mutating func setStart(_ time: Double) {
    start = min(max(0, time), max(0, end - Self.shortest))
  }

  package mutating func setEnd(_ time: Double) {
    end = max(min(duration, time), min(duration, start + Self.shortest))
  }
}

/// What becomes of one finished recording.
package struct FilmChoice: Sendable, Equatable {
  package var range: FilmRange
  package var format: FilmFormat
  package var gifWidth: Int

  package init(range: FilmRange, format: FilmFormat, gifWidth: Int) {
    self.range = range
    self.format = format
    self.gifWidth = gifWidth
  }
}

extension Double {
  /// These seconds with their tenths.
  package var preciseClock: String {
    let tenths = Int((self * 10).rounded())
    return "\((Double(tenths / 10)).clock).\(tenths % 10)"
  }

  /// These seconds as a clock shows them.
  package var clock: String {
    let whole = Int(self.rounded(.down))
    let (hours, minutes, seconds) = (whole / 3600, whole / 60 % 60, whole % 60)
    func two(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
    return hours > 0 ? "\(hours):\(two(minutes)):\(two(seconds))" : "\(minutes):\(two(seconds))"
  }
}
