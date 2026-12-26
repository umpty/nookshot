package import NookshotCore

extension Tool {
  package var label: String {
    switch self {
    case .select: "Select"
    case .arrow: "Arrow"
    case .line: "Line"
    case .rectangle: "Rectangle"
    case .ellipse: "Ellipse"
    case .pen: "Pen"
    case .highlighter: "Highlighter"
    case .text: "Text"
    case .step: "Step"
    case .blur: "Blur"
    case .pixelate: "Pixelate"
    case .cover: "Cover"
    case .spotlight: "Spotlight"
    case .crop: "Crop"
    }
  }

  var symbol: String {
    switch self {
    case .select: "cursorarrow"
    case .arrow: "arrow.up.right"
    case .line: "line.diagonal"
    case .rectangle: "rectangle"
    case .ellipse: "circle"
    case .pen: "scribble"
    case .highlighter: "highlighter"
    case .text: "textformat"
    case .step: "1.circle"
    case .blur: "drop"
    case .pixelate: "checkerboard.rectangle"
    case .cover: "rectangle.fill"
    case .spotlight: "sun.max"
    case .crop: "crop"
    }
  }

  /// The tools as they stand in the toolbar.
  static let groups: [[Tool]] = [
    [.select], [.arrow, .line, .rectangle, .ellipse, .pen, .highlighter, .text, .step],
    [.blur, .pixelate, .cover, .spotlight], [.crop],
  ]
}

extension Ink {
  package var label: String {
    switch self {
    case .red: "Red"
    case .orange: "Orange"
    case .yellow: "Yellow"
    case .green: "Green"
    case .blue: "Blue"
    case .purple: "Purple"
    case .black: "Black"
    case .white: "White"
    }
  }
}

extension Thickness {
  package var label: String {
    switch self {
    case .thin: "Thin"
    case .regular: "Regular"
    case .bold: "Bold"
    case .heavy: "Heavy"
    }
  }
}

extension Mark {
  /// What a person hears about this mark.
  func label(number: Int, isSelected: Bool) -> String {
    var parts = [tool.label]
    switch shape {
    case .text(_, let string, _): parts.append(string)
    case .step: parts[0] = "Step \(number)"
    default: break
    }
    if tool.hasInk { parts.append(style.ink.label) }
    if isSelected { parts.append("selected") }
    return parts.joined(separator: ", ")
  }
}
