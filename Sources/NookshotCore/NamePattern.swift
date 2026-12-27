package import Foundation

/// Makes a file name from a pattern such as `Screenshot {date} at {time}`.
package struct NamePattern: Sendable, Equatable {
  package static let standard = "Screenshot {date} at {time}"
  package static let fields = ["{date}", "{time}", "{app}", "{size}"]
  private static let longestName = 200

  package let text: String

  package init(_ text: String) {
    self.text = text
  }

  /// The same pattern for a recording, which is not a screenshot.
  package var forRecordings: NamePattern {
    NamePattern(text.replacing("Screenshot", with: "Recording"))
  }

  package struct Facts: Sendable {
    package let date: Date
    package let application: String?
    package let pixels: CGSize

    package init(date: Date, application: String?, pixels: CGSize) {
      self.date = date
      self.application = application
      self.pixels = pixels
    }
  }

  /// A name without extension that every file system takes and that never leaves its folder.
  package func name(_ facts: Facts, calendar: Calendar = .current) -> String {
    let part = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second], from: facts.date)
    func number(_ value: Int?, _ digits: Int = 2) -> String {
      let text = String(value ?? 0)
      return String(repeating: "0", count: max(0, digits - text.count)) + text
    }
    let values = [
      "{date}": "\(number(part.year, 4))-\(number(part.month))-\(number(part.day))",
      "{time}": "\(number(part.hour)).\(number(part.minute)).\(number(part.second))",
      "{app}": facts.application ?? "Screen",
      "{size}": "\(Int(facts.pixels.width))x\(Int(facts.pixels.height))",
    ]
    return Self.safe(filled(with: values)) ?? Self.safe(
      NamePattern(Self.standard).filled(with: values)) ?? "Screenshot"
  }

  /// Goes through the text once, so that a value that looks like a field stays what it is.
  private func filled(with values: [String: String]) -> String {
    var result = ""
    var rest = text[...]
    while let start = rest.firstIndex(of: "{") {
      result += rest[..<start]
      rest = rest[start...]
      if let (field, value) = values.first(where: { rest.hasPrefix($0.key) }) {
        result += value
        rest = rest.dropFirst(field.count)
      } else {
        result += "{"
        rest = rest.dropFirst()
      }
    }
    return result + rest
  }

  private static func safe(_ name: String) -> String? {
    let kept = name.unicodeScalars.map { scalar -> Character in
      let category = scalar.properties.generalCategory
      if scalar == "/" || scalar == ":" { return "-" }
      return category == .control || category == .format || category == .lineSeparator
        || category == .paragraphSeparator
        ? " " : Character(scalar)
    }
    var result = String(kept).split(separator: " ").joined(separator: " ")
    while result.hasPrefix(".") { result.removeFirst() }
    while result.utf8.count > longestName { result.removeLast() }
    result = result.trimmingCharacters(in: .whitespaces)
    return result.isEmpty ? nil : result
  }
}
