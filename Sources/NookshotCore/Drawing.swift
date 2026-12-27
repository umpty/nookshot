package import CoreGraphics
package import Foundation

/// The colours of marks.
package enum Ink: String, Sendable, Codable, CaseIterable {
  case red
  case orange
  case yellow
  case green
  case blue
  case purple
  case black
  case white

  package var color: CGColor {
    let (red, green, blue) = components
    return CGColor(srgbRed: red, green: green, blue: blue, alpha: 1)
  }

  package var components: (red: CGFloat, green: CGFloat, blue: CGFloat) {
    switch self {
    case .red: (0.90, 0.16, 0.18)
    case .orange: (0.96, 0.50, 0.09)
    case .yellow: (1.00, 0.82, 0.10)
    case .green: (0.13, 0.65, 0.33)
    case .blue: (0.10, 0.45, 0.94)
    case .purple: (0.55, 0.28, 0.85)
    case .black: (0.07, 0.07, 0.08)
    case .white: (1, 1, 1)
    }
  }

  /// The colour that can be read on this one.
  package var contrast: Ink {
    switch self {
    case .yellow, .white, .orange: .black
    case .red, .green, .blue, .purple, .black: .white
    }
  }
}

package enum Thickness: Int, Sendable, Codable, CaseIterable {
  case thin = 1
  case regular
  case bold
  case heavy
}

package struct Style: Sendable, Codable, Equatable {
  package var ink: Ink
  package var thickness: Thickness

  package init(ink: Ink, thickness: Thickness) {
    self.ink = ink
    self.thickness = thickness
  }
}

package enum Tool: String, Sendable, Codable, CaseIterable, CodingKeyRepresentable {
  case select
  case arrow
  case line
  case rectangle
  case ellipse
  case pen
  case highlighter
  case text
  case step
  case blur
  case pixelate
  case cover
  case spotlight
  case crop

  /// The key that takes the tool.
  package var key: String {
    switch self {
    case .select: "v"
    case .arrow: "a"
    case .line: "l"
    case .rectangle: "r"
    case .ellipse: "o"
    case .pen: "p"
    case .highlighter: "h"
    case .text: "t"
    case .step: "n"
    case .blur: "b"
    case .pixelate: "x"
    case .cover: "f"
    case .spotlight: "s"
    case .crop: "c"
    }
  }

  package var hasInk: Bool {
    switch self {
    case .blur, .pixelate, .spotlight, .crop, .select: false
    default: true
    }
  }

  package var hasThickness: Bool {
    switch self {
    case .cover, .spotlight, .crop, .select: false
    default: true
    }
  }

  package var style: Style {
    switch self {
    case .highlighter: Style(ink: .yellow, thickness: .regular)
    case .cover: Style(ink: .black, thickness: .regular)
    default: Style(ink: .red, thickness: .regular)
    }
  }
}

/// One object on a picture. Positions and lengths are in pixels from the upper left.
package struct Mark: Sendable, Codable, Equatable, Identifiable {
  package enum Shape: Sendable, Codable, Equatable {
    case arrow(from: CGPoint, to: CGPoint)
    case line(from: CGPoint, to: CGPoint)
    case rectangle(CGRect)
    case ellipse(CGRect)
    case pen([CGPoint])
    case highlighter([CGPoint])
    case text(origin: CGPoint, string: String, size: CGFloat)
    case step(center: CGPoint, radius: CGFloat)
    case blur(CGRect, seed: UInt64)
    case pixelate(CGRect, seed: UInt64)
    case cover(CGRect)
    case spotlight(CGRect)
  }

  package let id: UUID
  package var shape: Shape
  package var style: Style

  package init(id: UUID = UUID(), shape: Shape, style: Style) {
    self.id = id
    self.shape = shape
    self.style = style
  }

  package var tool: Tool {
    switch shape {
    case .arrow: .arrow
    case .line: .line
    case .rectangle: .rectangle
    case .ellipse: .ellipse
    case .pen: .pen
    case .highlighter: .highlighter
    case .text: .text
    case .step: .step
    case .blur: .blur
    case .pixelate: .pixelate
    case .cover: .cover
    case .spotlight: .spotlight
    }
  }

  /// The area whose content has to be gone from the result.
  package var hidden: CGRect? {
    switch shape {
    case .blur(let area, _), .pixelate(let area, _), .cover(let area): area.standardized.integral
    default: nil
    }
  }
}

/// Everything that was done to a picture. The picture itself is never changed.
package struct Drawing: Sendable, Codable, Equatable {
  /// From the back to the front.
  package var marks: [Mark]
  package var crop: CGRect?

  package init(marks: [Mark] = [], crop: CGRect? = nil) {
    self.marks = marks
    self.crop = crop
  }

  package var isEmpty: Bool { marks.isEmpty && crop == nil }

  /// The part of a picture of `size` that is kept.
  package func extent(of size: CGSize) -> CGRect {
    let whole = CGRect(origin: .zero, size: size)
    guard let crop else { return whole }
    let kept = crop.standardized.integral.intersection(whole)
    return kept.isEmpty ? whole : kept
  }

  /// The number of a step: its place among the steps.
  package func number(of id: UUID) -> Int {
    let steps = marks.filter { $0.tool == .step }
    return (steps.firstIndex { $0.id == id } ?? steps.count) + 1
  }
}

package enum DrawingError: Error, Equatable {
  case newerVersion
  case notValid
}

extension Drawing {
  private struct File: Codable {
    let version: Int
    let drawing: Drawing
  }

  private struct Version: Decodable {
    let version: Int
  }

  private static let version = 1
  private static let mostMarks = 10_000
  private static let farthest: CGFloat = 1_000_000

  package func encoded() throws -> Data {
    try JSONEncoder().encode(File(version: Self.version, drawing: self))
  }

  /// Refuses what a newer version wrote and what this one could never have written.
  package static func decoded(_ data: Data) throws -> Drawing {
    guard let version = try? JSONDecoder().decode(Version.self, from: data) else {
      throw DrawingError.notValid
    }
    guard version.version == Self.version else { throw DrawingError.newerVersion }
    guard let file = try? JSONDecoder().decode(File.self, from: data), file.drawing.isValid else {
      throw DrawingError.notValid
    }
    return file.drawing
  }

  private var isValid: Bool {
    let areas = marks.map { $0.frame(scale: 1, number: 1) } + [crop].compactMap(\.self)
    let isNear = areas.allSatisfy { area in
      [area.minX, area.minY, area.maxX, area.maxY].allSatisfy { abs($0) <= Self.farthest }
    }
    return isNear && marks.count <= Self.mostMarks && marks.allSatisfy(\.isValid)
      && Set(marks.map(\.id)).count == marks.count
  }
}

extension Mark {
  private static let sizes: ClosedRange<CGFloat> = 1...4000
  private static let mostPoints = 200_000
  private static let longestText = 100_000

  fileprivate var isValid: Bool {
    switch shape {
    case .pen(let points), .highlighter(let points): (1...Self.mostPoints).contains(points.count)
    case .text(_, let string, let size):
      string.count <= Self.longestText && Self.sizes.contains(size)
    case .step(_, let radius): Self.sizes.contains(radius)
    default: true
    }
  }
}
