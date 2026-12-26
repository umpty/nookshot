import CoreGraphics
import Foundation
import NookshotCore
import Testing

/// Runs `body` in a directory of its own.
func inTemporaryDirectory<Result>(_ body: (URL) async throws -> Result) async throws -> Result {
  let directory = FileManager.default.temporaryDirectory.appending(
    path: "nookshot-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
  defer { try? FileManager.default.removeItem(at: directory) }
  return try await body(directory)
}

private func names(in folder: URL) throws -> [String] {
  try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted()
}

private var utc: Calendar {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = .gmt
  return calendar
}

private func name(_ pattern: String, application: String? = "Safari") -> String {
  let facts = NamePattern.Facts(
    date: Date(timeIntervalSince1970: 1_000_000_000), application: application,
    pixels: CGSize(width: 640, height: 480))
  return NamePattern(pattern).name(facts, calendar: utc)
}

@Test func patternFillsItsFields() {
  #expect(name(NamePattern.standard) == "Screenshot 2001-09-09 at 01.46.40")
  #expect(name("{app} {size} {other}") == "Safari 640x480 {other}")
  #expect(name("{app}", application: nil) == "Screen")
}

@Test func nameNeverLeavesItsFolder() {
  #expect(name("../../{app}", application: "a/b:c") == "-..-a-b-c")
  #expect(name("..") == "Screenshot 2001-09-09 at 01.46.40")
  #expect(name(" \n ") == "Screenshot 2001-09-09 at 01.46.40")
}

@Test func nameHidesNothing() {
  #expect(name("a\u{202E}gpj.exe\u{0007}") == "a gpj.exe")
}

@Test func valueThatLooksLikeAFieldStays() {
  #expect(name("{app}", application: "{date}") == "{date}")
}

@Test func longNameIsCutBetweenCharacters() {
  let long = name(String(repeating: "é", count: 300))
  #expect(long.utf8.count == 200)
  #expect(long.allSatisfy { $0 == "é" })
}

@Test func secondFileGetsAnotherName() async throws {
  try await inTemporaryDirectory { folder in
    let writer = FolderWriter(folder: folder)
    try writer.write(Data("one".utf8), name: "shot", type: "png")
    let second = try writer.write(Data("two".utf8), name: "shot", type: "png")
    #expect(second.lastPathComponent == "shot 2.png")
    #expect(try names(in: folder) == ["shot 2.png", "shot.png"])
    #expect(try Data(contentsOf: folder.appending(path: "shot.png")) == Data("one".utf8))
  }
}

@Test func missingFolderIsMadeButNotItsParent() async throws {
  try await inTemporaryDirectory { folder in
    try FolderWriter(folder: folder.appending(path: "new")).write(Data(), name: "shot", type: "png")
    #expect(try names(in: folder.appending(path: "new")) == ["shot.png"])
    #expect(throws: SaveProblem.noFolder("deep")) {
      try FolderWriter(folder: folder.appending(path: "gone/deep")).write(
        Data(), name: "shot", type: "png")
    }
  }
}

@Test func lockedFolderIsNamedAndLeftClean() async throws {
  try await inTemporaryDirectory { folder in
    let locked = folder.appending(path: "locked")
    try FileManager.default.createDirectory(
      at: locked, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o500])
    #expect(throws: SaveProblem.notAllowed("locked")) {
      try FolderWriter(folder: locked).write(Data(), name: "shot", type: "png")
    }
    #expect(try names(in: locked).isEmpty)
  }
}

@Test func onlyOldContentsAreRemoved() async throws {
  try await inTemporaryDirectory { folder in
    for name in ["old", "new"] {
      try FileManager.default.createDirectory(
        at: folder.appending(path: name), withIntermediateDirectories: false)
    }
    try FileManager.default.setAttributes(
      [.modificationDate: Date(timeIntervalSinceNow: -500)],
      ofItemAtPath: folder.appending(path: "old").path(percentEncoded: false))
    folder.removeContents(olderThan: 400)
    #expect(try names(in: folder) == ["new"])
    folder.appending(path: "missing").removeContents(olderThan: 0)
  }
}

private func capture(_ seconds: TimeInterval) throws -> Capture {
  Capture(
    date: Date(timeIntervalSince1970: seconds), application: "Notes",
    picture: try bitmap(width: 8, height: 6))
}

@Test func historyKeepsTheNewest() async throws {
  try await inTemporaryDirectory { folder in
    let history = History(root: folder.appending(path: "History"), limit: 2)
    let captures = try [capture(1), capture(2), capture(3)]
    for capture in captures { try await history.add(capture) }
    #expect(await history.entries.map(\.id) == [captures[2].id, captures[1].id])
    #expect(try names(in: folder.appending(path: "History")).count == 2)
    #expect(try await history.picture(of: captures[2].id).pixels == CGSize(width: 8, height: 6))
  }
}

@Test func historyIsReadAgainAndSkipsWhatItDoesNotKnow() async throws {
  try await inTemporaryDirectory { folder in
    let first = try capture(1)
    let second = try capture(2)
    let history = History(root: folder, limit: 10)
    try await history.add(second)
    try await history.add(first)
    try FileManager.default.createDirectory(
      at: folder.appending(path: "other"), withIntermediateDirectories: false)
    try Data("{".utf8).write(to: folder.appending(path: "other/capture.json"))
    let again = History(root: folder, limit: 10)
    #expect(await again.entries.map(\.id) == [second.id, first.id])
    #expect(await again.entries.first?.application == "Notes")
    #expect(try names(in: folder).contains("other"))
  }
}

@Test func historyIsForItsOwnerOnly() async throws {
  try await inTemporaryDirectory { folder in
    let capture = try capture(1)
    try await History(root: folder.appending(path: "History"), limit: 1).add(capture)
    for path in ["History", "History/\(capture.id.uuidString)"] {
      let attributes = try FileManager.default.attributesOfItem(
        atPath: folder.appending(path: path).path(percentEncoded: false))
      #expect(attributes[.posixPermissions] as? Int == 0o700)
    }
  }
}

@Test func historyThatIsOffStoresNothing() async throws {
  try await inTemporaryDirectory { folder in
    let history = History(root: folder.appending(path: "History"), limit: 0)
    try await history.add(capture(1))
    #expect(try names(in: folder).isEmpty)
  }
}

@Test func removedCaptureIsGoneFromDisk() async throws {
  try await inTemporaryDirectory { folder in
    let history = History(root: folder, limit: 5)
    let capture = try capture(1)
    try await history.add(capture)
    try await history.remove(capture.id)
    #expect(await history.entries.isEmpty)
    #expect(try names(in: folder).isEmpty)
    try await history.remove(capture.id)
  }
}

@Test func smallerLimitRemovesTheOldest() async throws {
  try await inTemporaryDirectory { folder in
    let history = History(root: folder, limit: 5)
    for second in 1...4 { try await history.add(capture(TimeInterval(second))) }
    await history.keep(1)
    #expect(await history.entries.map(\.date.timeIntervalSince1970) == [4])
    #expect(try names(in: folder).count == 1)
  }
}
