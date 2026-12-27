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

@Test func manyWritersMakeTheSameFolder() async throws {
  try await inTemporaryDirectory { directory in
    for round in 0..<20 {
      let folder = directory.appending(path: "\(round)")
      try await withThrowingTaskGroup(of: URL.self) { group in
        for number in 0..<8 {
          group.addTask {
            try FolderWriter(folder: folder).write(Data(), name: "\(number)", type: "png")
          }
        }
        try await group.waitForAll()
      }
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
