import Foundation
package import NookshotCore
package import Observation

/// Holds the global shortcuts and knows which of them do not work and why.
@MainActor
@Observable
package final class Shortcuts {
  package private(set) var problems: [Action: ShortcutProblem] = [:]
  @ObservationIgnored private var registrations: [Action: (Shortcut, HotKeyRegistration)] = [:]
  @ObservationIgnored private let hotKeys: any HotKeys
  @ObservationIgnored private let store: PreferencesStore
  @ObservationIgnored private var isPaused = false
  @ObservationIgnored package var pressed: (Action) -> Void = { _ in }

  package init(hotKeys: any HotKeys, store: PreferencesStore) {
    self.hotKeys = hotKeys
    self.store = store
    hotKeys.changed = { [weak self] in self?.registerAgain() }
  }

  package func start() { registerAll() }

  /// Gives the keys back to the system while the user types a new combination.
  package func pause() {
    isPaused = true
    releaseAll()
  }

  package func resume() {
    isPaused = false
    registerAll()
  }

  /// Hears the next key that is pressed with `modifiers`, whoever would get it.
  package func listen(
    with modifiers: Shortcut.Modifiers,
    heard: @escaping @MainActor (UInt16, ShortcutProblem?) -> Void
  ) -> HotKeyRegistration { hotKeys.listen(with: modifiers, heard: heard) }

  /// Uses `shortcut` from now on, or leaves everything as it was and says why.
  package func set(_ shortcut: Shortcut?, for action: Action) -> ShortcutProblem? {
    if let shortcut {
      if let other = store.current.shortcuts.first(where: {
        $0.key != action && $0.value == shortcut
      })?.key {
        return .usedHere(other)
      }
      switch hotKeys.register(shortcut, action: {}) {
      case .success(let trial): trial.release()
      case .failure(let problem):
        if shortcut != store.current.shortcuts[action] { return problem }
      }
    }
    store.update { $0.shortcuts[action] = shortcut }
    registerAgain()
    return nil
  }

  private func registerAgain() {
    guard !isPaused else { return }
    releaseAll()
    registerAll()
  }

  private func releaseAll() {
    for (_, registration) in registrations.values { registration.release() }
    registrations = [:]
  }

  private func registerAll() {
    var problems: [Action: ShortcutProblem] = [:]
    for action in Action.allCases {
      guard let shortcut = store.current.shortcuts[action] else { continue }
      switch hotKeys.register(
        shortcut, action: { [weak self] in self?.pressed(action) })
      {
      case .success(let registration): registrations[action] = (shortcut, registration)
      case .failure(let problem): problems[action] = problem
      }
    }
    if problems != self.problems { self.problems = problems }
  }
}

extension ShortcutProblem {
  package var label: String {
    switch self {
    case .usedByApplication: "Used by another application"
    case .usedBySystem: "Used by macOS"
    case .usedHere(let action): "Used for \(action.label)"
    case .refused: "Not possible"
    }
  }
}

extension Action {
  package var label: String {
    switch self {
    case .area: "Area"
    case .window: "Window"
    case .screen: "Screen"
    case .repeatArea: "Repeat Area"
    case .record: "Record"
    case .recordScreen: "Record Screen"
    }
  }
}
