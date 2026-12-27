import AppKit
import CoreMedia
import Foundation
import NookshotCore
import NookshotFilm
import NookshotInterface
import Testing

/// Draws displays instead of recording them.
@MainActor
final class FakeScreen: ScreenSource {
  var isAllowed = true
  var build = "one"
  var openedSettings = 0
  var problem: ScreenProblem?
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
  func openAccessSettings() { openedSettings += 1 }
  func forgetAccess() async { forgotAccess += 1 }
  func windows() -> [WindowInfo] { windowList }
  func ownWindowsChanged() { lookedUp += 1 }

  func pictures(of ids: [CGDirectDisplayID]) async throws -> [DisplayPicture] {
    if let problem { throw problem }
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

/// Films a made desktop, without sound. Its time only goes on when it is told to.
@MainActor
final class FakeCamera: FilmCamera {
  var isMicrophoneAllowed: Bool?
  var givesMicrophone = true
  var fails = false
  var space: Int64 = .max
  private(set) var askedForMicrophone = 0
  private(set) var orders: [FilmOrder] = []
  private(set) var isRunning = false
  private(set) var seconds = 1000.0
  private var writer: FilmWriter?
  private var ended: @Sendable (FilmProblem?) -> Void = { _ in }

  struct Failure: Error {}

  var now: CMTime { CMTime(seconds: seconds, preferredTimescale: 600) }

  func askForMicrophone() async -> Bool {
    askedForMicrophone += 1
    isMicrophoneAllowed = givesMicrophone
    return givesMicrophone
  }

  func start(
    _ order: FilmOrder, into writer: FilmWriter, ended: @escaping @Sendable (FilmProblem?) -> Void
  ) async throws {
    if fails { throw Failure() }
    orders.append(order)
    self.writer = writer
    self.ended = ended
    isRunning = true
  }

  func stop() async { isRunning = false }
  func freeSpace(at file: URL) -> Int64 { space }
  func breakDown() { ended(.failed) }

  /// Lets `time` seconds go by, with ten frames in each.
  func film(_ time: Double) async throws {
    let size = try #require(orders.last).size
    for _ in 0..<Int(time * 10) {
      let picture = try Pictures.desktop(size: size, scale: 1)
      let context = CIContext(options: [.useSoftwareRenderer: true])
      let dot = CIImage(color: .red).cropped(
        to: CGRect(
          x: (seconds * 100).truncatingRemainder(dividingBy: 200), y: 10, width: 20, height: 20))
      var made: CVPixelBuffer?
      // SAFETY: the pointer is only used during the call.
      unsafe CVPixelBufferCreate(
        nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
        [kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()] as CFDictionary, &made)
      let buffer = try #require(made)
      let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
      CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
      context.render(
        dot.composited(over: CIImage(cgImage: picture.image)), to: buffer,
        bounds: CGRect(origin: .zero, size: size), colorSpace: space)
      writer?.add(
        FilmSample(
          try CMSampleBuffer(
            imageBuffer: buffer, formatDescription: CMVideoFormatDescription(imageBuffer: buffer),
            sampleTiming: CMSampleTimingInfo(
              duration: .invalid, presentationTimeStamp: now, decodeTimeStamp: .invalid))))
      seconds += 0.1
      try await Task.sleep(for: .milliseconds(10))
    }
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
  var files: [URL] = []

  func write(png: Data) -> Bool {
    if works { written.append(png) }
    return works
  }

  func write(file: URL) -> Bool {
    if works { files.append(file) }
    return works
  }
}

@MainActor
final class FakeLogin: LoginItem {
  struct Refused: Error {}
  var isEnabled = false
  var refuses = false
  private(set) var openedSettings = 0

  func openSettings() { openedSettings += 1 }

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
  let camera = FakeCamera()
  let hotKeys = FakeHotKeys()
  let clipboard = FakeClipboard()
  let store: PreferencesStore
  let history: History
  let overlay: Overlay
  let previews: Previews
  let captures: Captures
  let capturer: Capturer
  let films: Films
  let recorder: Recorder
  private(set) var presented: [NSWindow] = []
  let folder: URL
  private(set) var told: [String] = []

  init() throws {
    folder = FileManager.default.temporaryDirectory.appending(path: "nookshot-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let store = PreferencesStore(defaults: MemoryStorage())
    self.store = store
    store.update { [folder] in $0.folder = folder.appending(path: "Saved") }
    history = History(root: folder.appending(path: "History"), limit: .init(count: 10))
    overlay = Overlay(place: { _ in })
    previews = Previews(hotKeys: hotKeys, preferences: { store.current }, place: { _ in })
    previews.usableArea = { _ in CGRect(x: 0, y: 0, width: 1200, height: 760) }
    let relay = Relay()
    captures = Captures(
      clipboard: clipboard, store: store, history: history, previews: previews,
      files: folder.appending(path: "Files"), present: { relay.present($0) })
    films = Films(
      clipboard: clipboard, store: store, history: history, previews: previews,
      files: folder.appending(path: "Files"), present: { relay.present($0) })
    recorder = Recorder(
      screen: screen, camera: camera, store: store, overlay: overlay, history: history,
      films: films, place: { _ in })
    capturer = Capturer(screen: screen, store: store, overlay: overlay, captures: captures)
    relay.present = { [weak self] in self?.presented.append($0) }
    recorder.tell = { [weak self] in self?.told.append("\($0): \($1)") }
    recorder.now = { Date(timeIntervalSince1970: 1_000_000_000) }
    recorder.frontApplication = { "Notes" }
    capturer.now = { Date(timeIntervalSince1970: 1_000_000_000) }
    capturer.frontApplication = { "Notes" }
    capturer.tell = { [weak self] in self?.told.append("\($0): \($1)") }
  }

  private final class Relay {
    var present: (NSWindow) -> Void = { _ in }
  }

  /// Lets go of the windows that would be on the screen, as the system does when they are closed.
  func forgetWindows() { presented = [] }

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
