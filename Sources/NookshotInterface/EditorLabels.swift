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

  var icon: Icon {
    switch self {
    case .select: .select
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
    case .crop: .crop
    }
  }

  /// The tools as they stand in the toolbar.
  static let groups: [[Tool]] = [
    [.select], [.arrow, .line, .rectangle, .ellipse, .pen, .highlighter], [.text, .step],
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
