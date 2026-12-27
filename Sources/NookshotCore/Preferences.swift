package import Foundation

package struct AfterCapture: OptionSet, Sendable, Codable {
  package let rawValue: Int
  package init(rawValue: Int) { self.rawValue = rawValue }
  package static let preview = AfterCapture(rawValue: 1)
  package static let copy = AfterCapture(rawValue: 2)
  package static let save = AfterCapture(rawValue: 4)
}

package enum PreviewSide: String, Sendable, CaseIterable, Codable {
  case left
  case right
}

package enum PreviewSize: String, Sendable, CaseIterable, Codable {
  case small
  case medium
  case large
}

package struct Preferences: Sendable, Equatable {
  package var shortcuts = [Action: Shortcut].standard
  package var afterCapture: AfterCapture = .preview
  package var previewSide = PreviewSide.left
  package var previewSize = PreviewSize.medium
  package var folder = URL.picturesDirectory
  package var namePattern = NamePattern.standard
  package var format = BitmapFormat.png
  package var quality = 0.9
  package var density = Density.full
  package var windowShadow = true
  package var sound = false
  package var historyLimit = 50
  /// In billions of bytes. Zero is no limit.
  package var historySize = 5
  package var film = FilmOptions()
  /// What the editor starts with.
  package var tool = Tool.arrow
  package var styles: [Tool: Style] = [:]

  package static let historyLimits = [0, 10, 50, 200, 1000]
  package static let historySizes = [1, 5, 20, 50, 0]

  package var history: History.Limit {
    History.Limit(count: historyLimit, bytes: Int64(historySize) * 1_000_000_000)
  }

  package static let qualities = 0.3...1.0

  package init() {}
}

/// Where preferences are kept. For the application these are the defaults of the user.
@MainActor
package protocol PreferencesStorage: AnyObject {
  func object(forKey key: String) -> Any?
  func set(_ value: Any?, forKey key: String)
}

extension UserDefaults: PreferencesStorage {}

extension PreferencesStorage {
  fileprivate func data(_ key: String) -> Data? { object(forKey: key) as? Data }
  fileprivate func string(_ key: String) -> String? { object(forKey: key) as? String }
}

/// Keeps each preference under its own key, so that one that cannot be read does not take the others with it.
@MainActor
package final class PreferencesStore {
  private enum Key {
    static let shortcuts = "shortcuts"
    static let actions = "actions"
    static let afterCapture = "afterCapture"
    static let previewSide = "previewSide"
    static let previewSize = "previewSize"
    static let folder = "folder"
    static let namePattern = "namePattern"
    static let format = "format"
    static let quality = "quality"
    static let density = "density"
    static let windowShadow = "windowShadow"
    static let sound = "sound"
    static let historyLimit = "historyLimit"
    static let historySize = "historySize"
    static let film = "film"
    static let tool = "tool"
    static let styles = "styles"
    static let lastArea = "lastArea"
    static let hadPermission = "hadPermission"
    static let permittedBuild = "permittedBuild"
    static let wasAsked = "wasAsked"
    static let knowsHistorySize = "knowsHistorySize"
  }

  private let defaults: any PreferencesStorage
  package var changed: (Preferences) -> Void = { _ in }
  package private(set) var current: Preferences

  package init(defaults: any PreferencesStorage) {
    self.defaults = defaults
    current = Self.read(defaults)
  }

  package func update(_ change: (inout Preferences) -> Void) {
    var next = current
    change(&next)
    guard next != current else { return }
    current = next
    write(next)
    changed(next)
  }

  package var lastArea: Area? {
    get {
      defaults.data(Key.lastArea).flatMap { try? JSONDecoder().decode(Area.self, from: $0) }
    }
    set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.lastArea) }
  }

  /// Whether the screen could be recorded before. When it no longer can, the permission belongs to another build.
  package var hadPermission: Bool {
    get { defaults.object(forKey: Key.hadPermission) as? Bool ?? false }
    set { defaults.set(newValue, forKey: Key.hadPermission) }
  }

  /// The build that could record the screen.
  package var permittedBuild: String? {
    get { defaults.string(Key.permittedBuild) }
    set { defaults.set(newValue, forKey: Key.permittedBuild) }
  }

  /// Whether the size of the history is one that the user knows. The limit came with an update, and must not cut what was
  /// there before.
  package var knowsHistorySize: Bool {
    get { defaults.object(forKey: Key.knowsHistorySize) as? Bool ?? false }
    set { defaults.set(newValue, forKey: Key.knowsHistorySize) }
  }

  /// What the history may keep now.
  package var historyLimit: History.Limit {
    knowsHistorySize ? current.history : History.Limit(count: current.historyLimit)
  }

  /// Whether the system asked for the permission already, which it does once.
  package var wasAsked: Bool {
    get { defaults.object(forKey: Key.wasAsked) as? Bool ?? false }
    set { defaults.set(newValue, forKey: Key.wasAsked) }
  }

  private static func read(_ defaults: any PreferencesStorage) -> Preferences {
    var result = Preferences()
    func choice<Value: RawRepresentable>(_ key: String, _ standard: Value) -> Value
    where Value.RawValue == String {
      defaults.string(key).flatMap { Value(rawValue: $0) } ?? standard
    }
    if let data = defaults.data(Key.shortcuts),
      let shortcuts = try? JSONDecoder().decode([Action: Shortcut].self, from: data)
    {
      result.shortcuts = shortcuts
      // An action that came with an update has its usual shortcut, unless that is in use.
      let known =
        defaults.object(forKey: Key.actions) as? [String]
        ?? [Action.area, .window, .screen, .repeatArea].map(\.rawValue)
      for (action, shortcut) in [Action: Shortcut].standard
      where !known.contains(action.rawValue) && !shortcuts.values.contains(shortcut) {
        result.shortcuts[action] = shortcut
      }
    }
    if let value = defaults.object(forKey: Key.afterCapture) as? Int {
      result.afterCapture = AfterCapture(rawValue: value).intersection([.preview, .copy, .save])
    }
    result.previewSide = choice(Key.previewSide, result.previewSide)
    result.previewSize = choice(Key.previewSize, result.previewSize)
    if let path = defaults.string(Key.folder), path.hasPrefix("/") {
      result.folder = URL(filePath: path, directoryHint: .isDirectory)
    }
    result.namePattern = defaults.string(Key.namePattern) ?? result.namePattern
    result.format = choice(Key.format, result.format)
    if let value = defaults.object(forKey: Key.quality) as? Double,
      Preferences.qualities.contains(value)
    {
      result.quality = value
    }
    result.density = choice(Key.density, result.density)
    result.windowShadow = defaults.object(forKey: Key.windowShadow) as? Bool ?? result.windowShadow
    result.sound = defaults.object(forKey: Key.sound) as? Bool ?? result.sound
    if let value = defaults.object(forKey: Key.historyLimit) as? Int, 0...10_000 ~= value {
      result.historyLimit = value
    }
    if let value = defaults.object(forKey: Key.historySize) as? Int, 0...100_000 ~= value {
      result.historySize = value
    }
    if let data = defaults.data(Key.film),
      let film = try? JSONDecoder().decode(FilmOptions.self, from: data)
    {
      result.film = film
    }
    result.tool = choice(Key.tool, result.tool)
    if let data = defaults.data(Key.styles),
      let styles = try? JSONDecoder().decode([Tool: Style].self, from: data)
    {
      result.styles = styles
    }
    return result
  }

  private func write(_ value: Preferences) {
    defaults.set(try? JSONEncoder().encode(value.shortcuts), forKey: Key.shortcuts)
    defaults.set(Action.allCases.map(\.rawValue), forKey: Key.actions)
    defaults.set(value.afterCapture.rawValue, forKey: Key.afterCapture)
    defaults.set(value.previewSide.rawValue, forKey: Key.previewSide)
    defaults.set(value.previewSize.rawValue, forKey: Key.previewSize)
    defaults.set(value.folder.path(percentEncoded: false), forKey: Key.folder)
    defaults.set(value.namePattern, forKey: Key.namePattern)
    defaults.set(value.format.rawValue, forKey: Key.format)
    defaults.set(value.quality, forKey: Key.quality)
    defaults.set(value.density.rawValue, forKey: Key.density)
    defaults.set(value.windowShadow, forKey: Key.windowShadow)
    defaults.set(value.sound, forKey: Key.sound)
    defaults.set(value.historyLimit, forKey: Key.historyLimit)
    defaults.set(value.historySize, forKey: Key.historySize)
    defaults.set(try? JSONEncoder().encode(value.film), forKey: Key.film)
    defaults.set(value.tool.rawValue, forKey: Key.tool)
    defaults.set(try? JSONEncoder().encode(value.styles), forKey: Key.styles)
  }
}
