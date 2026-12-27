import CoreGraphics
import Foundation
import NookshotCore
import Testing

@Test func filmHasEvenSidesThatTheCodecTakes() {
  var options = FilmOptions()
  #expect(options.size(for: CGSize(width: 201, height: 120)) == CGSize(width: 200, height: 120))
  #expect(options.size(for: CGSize(width: 1, height: 1)) == CGSize(width: 2, height: 2))
  #expect(
    options.size(for: CGSize(width: 5120, height: 2880)) == CGSize(width: 4096, height: 2304))
  options.codec = .hevc
  #expect(
    options.size(for: CGSize(width: 5120, height: 2880)) == CGSize(width: 5120, height: 2880))
}

@Test func filmOptionsTakeWhatCanBeRead() throws {
  let data = Data(#"{"format":"gif","codec":"unknown","framesPerSecond":100000,"clicks":1}"#.utf8)
  let options = try JSONDecoder().decode(FilmOptions.self, from: data)
  #expect(options.format == .gif && options.codec == .h264 && options.framesPerSecond == 120)
  #expect(!options.clicks && options.pointer)
}

@Test func rangeNeverTurnsAround() {
  var range = FilmRange(duration: 10)
  #expect(range.isWhole)
  range.setStart(4)
  range.setEnd(2)
  #expect(range.start == 4 && abs(range.length - FilmRange.shortest) < 0.001)
  range.setEnd(50)
  range.setStart(-3)
  #expect(range.isWhole)
  range.setStart(50)
  #expect(abs(range.start - 9.9) < 0.001 && range.end == 10)
  var short = FilmRange(duration: 0.05)
  short.setStart(1)
  short.setEnd(0)
  #expect(short.isWhole)
}

@Test func timesReadLikeAClock() {
  #expect(0.0.clock == "0:00" && 61.9.clock == "1:01" && 3725.0.clock == "1:02:05")
  #expect(1.26.preciseClock == "0:01.3" && 59.96.preciseClock == "1:00.0")
}

@Test func recordingHasItsOwnName() {
  let facts = NamePattern.Facts(
    date: Date(), application: "Notes", pixels: CGSize(width: 2, height: 3))
  #expect(NamePattern("Screenshot {app}").forRecordings.name(facts) == "Recording Notes")
  #expect(NamePattern("{app}").forRecordings.name(facts) == "Notes")
}

@Test func recordingIsHeldUntilItIsReleased() async throws {
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "nookshot-\(UUID().uuidString)")
  defer { try? FileManager.default.removeItem(at: folder) }
  let history = History(root: folder, limit: 0)
  let id = UUID()
  let file = try await history.beginFilm(id, date: Date(), application: nil)
  try Data("film".utf8).write(to: file)
  #expect(await history.unfinishedFilms.isEmpty)
  #expect(await History(root: folder, limit: 0).unfinishedFilms.map(\.id) == [id])
  #expect(await history.completeFilm(id, duration: 4)?.film?.duration == 4)
  #expect(await history.completeFilm(UUID(), duration: 4) == nil)

  var range = FilmRange(duration: 4)
  range.setStart(1)
  range.setEnd(3)
  try await history.set(range, for: id)
  let again = History(root: folder, limit: 0)
  #expect(await again.unfinishedFilms.isEmpty)
  #expect(await again.range(of: id, duration: 4) == range)
  #expect(await again.range(of: UUID(), duration: 4).isWhole)

  #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
  await history.release(id)
  #expect(await history.entries.isEmpty)
  #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
}

@MainActor
@Test func newActionsGetTheirShortcutAfterAnUpdate() throws {
  let defaults = MemoryStorage()
  let taken = try #require([Action: Shortcut].standard[.record])
  defaults.set(
    try JSONEncoder().encode([
      Action.area: Shortcut(keyCode: 14, character: "e", modifiers: .command), .window: taken,
    ]), forKey: "shortcuts")
  let store = PreferencesStore(defaults: defaults)
  let shortcuts = store.current.shortcuts
  #expect(shortcuts[.recordScreen] == [Action: Shortcut].standard[.recordScreen])
  #expect(shortcuts[.record] == nil && shortcuts[.screen] == nil)
  store.update { $0.shortcuts[.recordScreen] = nil }
  #expect(PreferencesStore(defaults: defaults).current.shortcuts[.recordScreen] == nil)
}

@Test func clickBesideAllWindowsTakesTheDisplayOfARecording() throws {
  let display = Display(id: 3, frame: CGRect(x: 0, y: 0, width: 100, height: 100), scale: 2)
  let point = CGPoint(x: 50, y: 50)
  for takesDisplays in [true, false] {
    var selector = try #require(
      TargetSelector(
        mode: .area, displays: [display], windows: [], pointer: point, takesDisplays: takesDisplays)
    )
    #expect(selector.handle(.press(point)) == nil)
    #expect(selector.handle(.release(point)) == (takesDisplays ? .display(3) : nil))
  }
}
