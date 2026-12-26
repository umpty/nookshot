import AppKit
import Foundation
import NookshotCore
import NookshotInterface
import Testing

/// Draws displays instead of recording them.
@MainActor
final class FakeScreen: ScreenSource {
  var isAllowed = true
  var pointer = CGPoint(x: 100, y: 100)
  var displays = [Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1200, height: 800), scale: 2)]
  var windowList: [WindowInfo] = []
  var goneWindows: Set<CGWindowID> = []
  var fails = false
  var askedForAccess = 0
  var forgotAccess = 0
  var lookedUp = 0
  var takenDisplays: [[CGDirectDisplayID]] = []
  var takenShadows: [Bool] = []

  struct Failure: Error {}

  func askForAccess() { askedForAccess += 1 }
  func forgetAccess() async { forgotAccess += 1 }
  func windows() -> [WindowInfo] { windowList }
  func ownWindowsChanged() { lookedUp += 1 }

  func pictures(of ids: [CGDirectDisplayID]) async throws -> [DisplayPicture] {
    if fails { throw Failure() }
    takenDisplays.append(ids)
    return try displays.filter { ids.contains($0.id) }.map {
      DisplayPicture(
        display: $0, picture: try Pictures.desktop(size: $0.frame.size, scale: $0.scale))
    }
  }

  func picture(of window: WindowInfo, shadow: Bool) async throws -> Bitmap {
    if goneWindows.contains(window.id) { throw Failure() }
    takenShadows.append(shadow)
    return try Pictures.desktop(size: window.frame.size, scale: 2)
  }
}

@MainActor
final class FakeHotKeys: HotKeys {
  var changed: () -> Void = {}
  var taken: [Shortcut: ShortcutProblem] = [:]
  private(set) var active: [(shortcut: Shortcut, action: @MainActor () -> Void, id: Int)] = []
  private var lastID = 0

  func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistration, ShortcutProblem>
  {
    if let problem = taken[shortcut] { return .failure(problem) }
    lastID += 1
    let id = lastID
    active.append((shortcut, action, id))
    return .success(HotKeyRegistration { [weak self] in self?.active.removeAll { $0.id == id } })
  }

  private(set) var listening: Shortcut.Modifiers?
  private(set) var heard: (@MainActor (UInt16, ShortcutProblem?) -> Void)?

  func listen(
    with modifiers: Shortcut.Modifiers,
    heard: @escaping @MainActor (UInt16, ShortcutProblem?) -> Void
  )
    -> HotKeyRegistration
  {
    listening = modifiers
    self.heard = heard
    return HotKeyRegistration { [weak self] in
      self?.listening = nil
      self?.heard = nil
    }
  }

  func press(_ shortcut: Shortcut) { active.first { $0.shortcut == shortcut }?.action() }
}

@MainActor
final class FakeClipboard: Clipboard {
  var works = true
  var written: [Data] = []

  func write(png: Data) -> Bool {
    if works { written.append(png) }
    return works
  }
}

@MainActor
final class FakeLogin: LoginItem {
  struct Refused: Error {}
  var isEnabled = false
  var refuses = false

  func setEnabled(_ enabled: Bool) throws {
    if refuses { throw Refused() }
    isEnabled = enabled
  }
}

/// Preferences that leave nothing on the machine.
@MainActor
final class MemoryStorage: PreferencesStorage {
  private var values: [String: Any] = [:]
  func object(forKey key: String) -> Any? { values[key] }
  func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// Everything of the application except the system below it.
@MainActor
final class Bench {
  let screen = FakeScreen()
  let hotKeys = FakeHotKeys()
  let clipboard = FakeClipboard()
  let store: PreferencesStore
  let history: History
  let overlay: Overlay
  let previews: Previews
  let captures: Captures
  let capturer: Capturer
  private(set) var presented: [NSWindow] = []
  let folder: URL
  private(set) var complaints = 0

  init() throws {
    folder = FileManager.default.temporaryDirectory.appending(path: "nookshot-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let store = PreferencesStore(defaults: MemoryStorage())
    self.store = store
    store.update { [folder] in $0.folder = folder.appending(path: "Saved") }
    history = History(root: folder.appending(path: "History"), limit: 10)
    overlay = Overlay(place: { _ in })
    previews = Previews(hotKeys: hotKeys, preferences: { store.current }, place: { _ in })
    previews.usableArea = { _ in CGRect(x: 0, y: 0, width: 1200, height: 760) }
    let relay = Relay()
    captures = Captures(
      clipboard: clipboard, store: store, history: history, previews: previews,
      files: folder.appending(path: "Files"), present: { relay.present($0) })
    capturer = Capturer(screen: screen, store: store, overlay: overlay, captures: captures)
    relay.present = { [weak self] in self?.presented.append($0) }
    captures.complain = { [weak self] in self?.complaints += 1 }
    capturer.now = { Date(timeIntervalSince1970: 1_000_000_000) }
    capturer.frontApplication = { "Notes" }
    capturer.complain = { [weak self] in self?.complaints += 1 }
  }

  private final class Relay {
    var present: (NSWindow) -> Void = { _ in }
  }

  func tearDown() {
    try? FileManager.default.removeItem(at: folder)
  }

  /// Takes an area by dragging from `start` to `end`.
  func takeArea(from start: CGPoint, to end: CGPoint) async throws {
    let capture = Task { await capturer.take(.area) }
    try await until { self.overlay.isOpen }
    overlay.handle(.press(start))
    overlay.handle(.drag(end))
    overlay.handle(.release(end))
    await capture.value
  }

  func savedFiles() -> [String] {
    let path = folder.appending(path: "Saved").path(percentEncoded: false)
    return ((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []).sorted()
  }
}

struct TimedOut: Error {}

/// Waits for a condition and gives a slow machine plenty of time.
@MainActor
func until(_ condition: @MainActor () async -> Bool) async throws {
  let end = ContinuousClock.now + .seconds(300)
  while !(await condition()) {
    guard ContinuousClock.now < end else { throw TimedOut() }
    try await Task.sleep(for: .milliseconds(5))
  }
}

/// Makes a bench, and removes its files afterwards.
@MainActor
func withBench(_ body: (Bench) async throws -> Void) async throws {
  let bench = try Bench()
  defer { bench.tearDown() }
  try await body(bench)
}
