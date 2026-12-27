import CoreGraphics
import Foundation
import NookshotCore
import Testing

private func names(in folder: URL) -> [String] {
  ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? [])
    .sorted()
}

/// Puts in a small picture that was taken `seconds` after the beginning of time.
@discardableResult
private func add(
  _ seconds: TimeInterval, to history: History, isOpen: Bool = false, bytes: Int = 0
) async throws -> UUID {
  let entry = History.Entry(
    id: UUID(), date: Date(timeIntervalSince1970: seconds), application: "Notes", isOpen: isOpen)
  let png = try bitmap(width: 8, height: 6).encoded(as: .png)
  try await history.add(entry, png: png + Data(count: bytes))
  return entry.id
}

private func limit(_ count: Int, _ bytes: Int64 = 0) -> History.Limit {
  History.Limit(count: count, bytes: bytes)
}

@Suite struct HistoryTests {
  @Test func newestStay() async throws {
    try await inTemporaryDirectory { folder in
      let history = History(root: folder, limit: limit(2))
      var ids: [UUID] = []
      for second in 1...3 { ids.append(try await add(TimeInterval(second), to: history)) }
      #expect(await history.entries.map(\.id) == [ids[2], ids[1]])
      #expect(names(in: folder).count == 2)
      #expect(try await history.picture(of: ids[2]).pixels == CGSize(width: 8, height: 6))
      await history.keep(limit(1))
      #expect(await history.entries.map(\.id) == [ids[2]])
      try await history.remove(ids[2])
      try await history.remove(ids[2])
      #expect(names(in: folder).isEmpty)
    }
  }

  @Test func folderIsForItsOwnerAndNotForBackups() async throws {
    try await inTemporaryDirectory { folder in
      let root = folder.appending(path: "History")
      let id = try await add(1, to: History(root: root, limit: limit(1)))
      for place in [root, root.appending(path: id.uuidString)] {
        let attributes = try FileManager.default.attributesOfItem(
          atPath: place.path(percentEncoded: false))
        #expect(attributes[.posixPermissions] as? Int == 0o700)
      }
      let values = try root.resourceValues(forKeys: [.isExcludedFromBackupKey])
      #expect(values.isExcludedFromBackup == true)
    }
  }

  /// Also with the history off, a capture is there until somebody took care of it.
  @Test func openCaptureIsNeverRemoved() async throws {
    try await inTemporaryDirectory { folder in
      let history = History(root: folder, limit: limit(0))
      let open = try await add(1, to: history, isOpen: true)
      try await add(2, to: history)
      for second in 3...9 { try await add(TimeInterval(second), to: history) }
      await history.keep(limit(0))
      #expect(await history.entries.map(\.id) == [open])
      #expect(await History(root: folder, limit: limit(0)).entries.map(\.isOpen) == [true])
      await history.close(open)
      #expect(names(in: folder).isEmpty)
    }
  }

  @Test func recordingWithoutAnEndIsNeverRemoved() async throws {
    try await inTemporaryDirectory { folder in
      let history = History(root: folder, limit: limit(0))
      let id = UUID()
      let file = try await history.beginFilm(
        id, date: Date(timeIntervalSince1970: 1), application: nil, options: FilmOptions())
      try Data("film".utf8).write(to: file)
      let later = History(root: folder, limit: limit(1))
      await later.keep(limit(1))
      for second in 2...4 { try await add(TimeInterval(second), to: later) }
      await later.close(id)
      #expect(await later.unfinishedFilms.map(\.id) == [id])
      #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
      #expect(await later.completeFilm(id, duration: 4)?.film?.duration == 4)
      #expect(await later.completeFilm(UUID(), duration: 4) == nil)
      #expect(await later.entries.count == 1)
    }
  }

  /// While another copy of the application still runs, its files are none of our business.
  @Test func nothingIsRemovedBeforeTheHistoryBegins() async throws {
    try await inTemporaryDirectory { folder in
      let first = History(root: folder, limit: limit(9))
      for second in 1...4 { try await add(TimeInterval(second), to: first) }
      let second = History(root: folder, limit: limit(1), waits: true)
      await second.keep(limit(1))
      #expect(await second.entries.count == 4)
      let late = try await add(5, to: first)
      await second.begin()
      #expect(await second.entries.first?.id == late)
      await second.keep(limit(1))
      #expect(await second.entries.map(\.id) == [late])
    }
  }

  @Test func oldestGoWhenThereIsTooMuch() async throws {
    try await inTemporaryDirectory { folder in
      let history = History(root: folder, limit: limit(100, 1_000_000))
      let open = try await add(1, to: history, isOpen: true, bytes: 300_000)
      var ids: [UUID] = []
      for second in 2...6 {
        ids.append(try await add(TimeInterval(second), to: history, bytes: 300_000))
      }
      #expect(await history.entries.map(\.id) == [ids[4], ids[3], ids[2], open])
      #expect(await history.size(of: open) >= 300_000)
      await history.keep(limit(100))
      #expect(await history.entries.count == 4)
    }
  }

  @Test func damagedEntryIsListedAndCanBeRemoved() async throws {
    try await inTemporaryDirectory { folder in
      let history = History(root: folder, limit: limit(5))
      let id = try await add(1, to: history)
      let folders = [UUID().uuidString, "other"]
      for name in folders {
        try FileManager.default.createDirectory(
          at: folder.appending(path: name), withIntermediateDirectories: false)
        try Data("{".utf8).write(to: folder.appending(path: "\(name)/capture.json"))
      }
      let again = History(root: folder, limit: limit(0))
      let damaged = try #require(await again.entries.first { $0.isDamaged })
      #expect(damaged.id.uuidString == folders[0])
      #expect(await again.entries.count == 2)
      await again.keep(limit(0))
      #expect(await again.entries.map(\.id) == [damaged.id])
      try await again.remove(damaged.id)
      #expect(names(in: folder) == ["other"])
      #expect(!names(in: folder).contains(id.uuidString))
    }
  }

  @Test func choiceForARecordingIsRemembered() async throws {
    try await inTemporaryDirectory { folder in
      let history = History(root: folder, limit: limit(3))
      let id = UUID()
      var options = FilmOptions()
      options.format = .gif
      options.gifWidth = 480
      let part = folder.appending(path: "\(id.uuidString)/left.part")
      let growing = try await history.beginFilm(
        id, date: Date(), application: nil, options: options)
      try Data("film".utf8).write(to: growing)
      try Data("half".utf8).write(to: part)
      let entry = try #require(await history.completeFilm(id, duration: 4))
      var choice = await history.choice(for: entry, duration: 4, usual: FilmOptions())
      #expect(choice.format == .gif && choice.gifWidth == 480 && choice.range.isWhole)
      choice.format = .mp4
      choice.range.setStart(1)
      choice.range.setEnd(3)
      try await history.set(choice, for: id)
      let again = History(root: folder, limit: limit(3), waits: true)
      await again.begin()
      #expect(!FileManager.default.fileExists(atPath: part.path(percentEncoded: false)))
      #expect(await again.choice(for: entry, duration: 4, usual: options) == choice)

      #expect(again.filmFile(of: id) == growing)
      await again.dropGrowingFile(of: id)
      #expect(FileManager.default.fileExists(atPath: growing.path(percentEncoded: false)))
      let complete = again.completeFile(of: id)
      try Data("film".utf8).write(to: complete)
      await again.dropGrowingFile(of: id)
      #expect(!FileManager.default.fileExists(atPath: growing.path(percentEncoded: false)))
      #expect(again.filmFile(of: id) == complete)
    }
  }
}
