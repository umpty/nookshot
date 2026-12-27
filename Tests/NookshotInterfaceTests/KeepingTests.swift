import AppKit
import Foundation
import NookshotCore
import NookshotFilm
import Testing

@testable import NookshotInterface

/// A capture that nobody saved, copied, dragged, closed or deleted is never lost.
@MainActor
@Suite struct KeepingTests {
  private func turnOffHistory(_ bench: Bench) async {
    bench.store.update { $0.historyLimit = 0 }
    await bench.history.keep(bench.store.current.history)
  }

  private func files(of bench: Bench) -> [String] {
    let folder = bench.folder.appending(path: "Files").path(percentEncoded: false)
    return (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
  }

  @Test func saveThatFailsShowsThePreviewThatIsOff() async throws {
    try await withBench { bench in
      await turnOffHistory(bench)
      bench.store.update {
        $0.afterCapture = .save
        $0.folder = URL(filePath: "/none/of/these")
      }
      await bench.capturer.take(.screen)
      let first = try #require(bench.previews.entries.first)
      #expect(first.card.messageText == "No folder these")
      await bench.recorder.toggle(.recordScreen)
      try await bench.camera.film(1)
      await bench.recorder.stop()
      let second = try #require(bench.previews.entries.first)
      #expect(second.id != first.id && second.card.messageText == "No folder these")
      #expect(Set(await bench.history.entries.map(\.id)) == [first.id, second.id])
      // The next attempt works, and lets go of both.
      bench.store.update { $0.folder = bench.folder.appending(path: "Saved") }
      bench.captures.act(.save, on: first.id)
      bench.films.act(.save, on: second.id)
      try await until { bench.previews.entries.isEmpty }
      try await until { await bench.history.entries.isEmpty }
      #expect(bench.savedFiles().count == 2)
    }
  }

  @Test func copyThatFailsShowsThePreviewThatIsOff() async throws {
    try await withBench { bench in
      await turnOffHistory(bench)
      bench.store.update { $0.afterCapture = [.copy, .save] }
      bench.clipboard.works = false
      await bench.capturer.take(.screen)
      #expect(bench.previews.entries.first?.card.messageText == "Not copied")
      bench.store.update { $0.afterCapture = [] }
      bench.clipboard.works = true
      await bench.capturer.take(.screen)
      #expect(bench.previews.entries.count == 2)
    }
  }

  @Test func previewsWithoutRoomWaitAndComeBack() async throws {
    try await withBench { bench in
      await turnOffHistory(bench)
      bench.previews.usableArea = { _ in CGRect(x: 0, y: 0, width: 1200, height: 420) }
      for _ in 0..<8 { await bench.capturer.take(.screen) }
      await bench.captures.settle()
      #expect(bench.previews.entries.count == 8)
      #expect(await bench.history.entries.count == 8)
      let shown = bench.previews.entries.filter(\.isShown)
      #expect(shown.count == 2 && shown.first?.id == bench.previews.entries.first?.id)
      let waiting = bench.previews.entries[2]
      bench.previews.close(shown[0].id)
      #expect(waiting.isShown)
    }
  }

  @Test func closedCaptureLeavesNoFile() async throws {
    try await withBench { bench in
      await turnOffHistory(bench)
      await bench.capturer.take(.screen)
      let id = try #require(bench.previews.entries.first?.id)
      try await until { bench.captures.file(of: id) != nil }
      bench.previews.close(id)
      await bench.captures.settle()
      #expect(files(of: bench).isEmpty)
      let film = try await bench.record(1)
      try await until { bench.films.file(of: film) != nil }
      bench.previews.close(film)
      await bench.films.settle()
      #expect(files(of: bench).isEmpty)
      #expect(await bench.history.entries.isEmpty)
    }
  }

  @Test func fileThatWasTakenStays() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let entry = try #require(bench.previews.entries.first)
      try await until { bench.captures.file(of: entry.id) != nil }
      entry.card.ended(with: .copy)
      await bench.captures.settle()
      #expect(files(of: bench) == [entry.id.uuidString])
      let film = try await bench.record(1)
      bench.films.act(.copy, on: film)
      try await until { bench.previews.entries.isEmpty }
      await bench.films.settle()
      let file = try #require(bench.clipboard.files.first)
      #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }
  }

  /// The movie takes its place once: what is dragged out shares the bytes of the history.
  @Test func recordingIsOnDiskOnce() async throws {
    try await withBench { bench in
      let id = try await bench.record(2)
      try await until { bench.films.file(of: id) != nil }
      try await until {
        !FileManager.default.fileExists(
          atPath: bench.history.growingFile(of: id).path(percentEncoded: false))
      }
      let kept = bench.history.filmFile(of: id)
      #expect(kept == bench.history.completeFile(of: id))
      #expect(abs(try await Film(kept).duration - 2) < 0.2)
      // It still opens, plays and exports from there.
      bench.films.act(.edit, on: id)
      let window = try #require(bench.films.windows[id])
      window.press(.step(1))
      window.press(.start)
      window.perform(.copy)
      try await until { bench.films.windows.isEmpty }
      let part = try #require(bench.clipboard.files.first)
      #expect(abs(try await Film(part).duration - 1) < 0.2)
    }
  }

  @Test func gifOfOneRecordingChangesNothingForTheNext() async throws {
    try await withBench { bench in
      bench.store.update { $0.film.systemSound = true }
      let id = try await bench.record(1)
      bench.films.act(.edit, on: id)
      let window = try #require(bench.films.windows[id])
      window.choose(.gif, width: 480)
      window.window.close()
      try await until { bench.previews.entries.count == 1 }
      #expect(bench.store.current.film.format == .mp4)
      await bench.recorder.toggle(.recordScreen)
      #expect(bench.camera.orders.last?.options.hasSystemSound == true)
      await bench.recorder.stop()
      bench.films.act(.copy, on: id)
      try await until { !bench.clipboard.files.isEmpty }
      #expect(bench.clipboard.files.first?.pathExtension == "gif")
    }
  }

  @Test func closedPreviewsAreGivenBack() async throws {
    try await withBench { bench in
      weak var entry: Previews.Entry?
      weak var card: PreviewCard?
      await bench.capturer.take(.screen)
      autoreleasepool {
        entry = bench.previews.entries.first
        card = entry?.card
        #expect(entry != nil && card != nil)
        bench.previews.entries.first.map { bench.previews.close($0.id) }
      }
      await bench.captures.settle()
      try await until {
        autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        return entry == nil && card == nil
      }
    }
  }

  @Test func editorAndWindowDeleteTheirCapture() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let id = try #require(bench.previews.entries.first?.id)
      bench.captures.act(.edit, on: id)
      try await until { bench.captures.editors[id] != nil }
      let editor = try #require(bench.captures.editors[id])
      editor.confirmDelete = { _ in false }
      editor.perform(.delete)
      await Task.yield()
      #expect(bench.captures.editors[id] != nil)
      editor.confirmDelete = { _ in true }
      try await until {
        editor.perform(.delete)
        return bench.captures.editors.isEmpty
      }
      await bench.captures.settle()
      #expect(await bench.history.entries.isEmpty && bench.previews.entries.isEmpty)

      let film = try await bench.record(1)
      bench.films.act(.edit, on: film)
      let window = try #require(bench.films.windows[film])
      window.confirmDelete = { _ in true }
      window.press(.delete)
      try await until { bench.films.windows.isEmpty }
      await bench.films.settle()
      #expect(await bench.history.entries.isEmpty && bench.previews.entries.isEmpty)
    }
  }

  @Test func damagedCaptureCanBeRemovedWhenItIsOpened() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      bench.previews.entries.first.map { bench.previews.close($0.id) }
      await bench.captures.settle()
      let entry = try #require(await bench.history.entries.first)
      try Data("broken".utf8).write(to: bench.history.pictureFile(of: entry.id))
      await bench.captures.open(entry, on: 1)
      #expect(await bench.history.entries.first?.isDamaged == true)
      bench.captures.askAboutDamage = { true }
      await bench.captures.open(entry, on: 1)
      await bench.captures.settle()
      #expect(await bench.history.entries.isEmpty)
    }
  }

  /// What was hidden must not come back without a word because its marks cannot be read.
  @Test func pictureWithLostMarksDoesNotLeave() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      await bench.captures.settle()
      let entry = try #require(await bench.history.entries.first)
      let marks = bench.history.folder(of: entry.id).appending(path: "drawing.json")
      try Data("broken".utf8).write(to: marks)
      let hotKeys = FakeHotKeys()
      let store = bench.store
      let previews = Previews(hotKeys: hotKeys, preferences: { store.current }, place: { _ in })
      previews.usableArea = { _ in CGRect(x: 0, y: 0, width: 1200, height: 760) }
      let clipboard = FakeClipboard()
      let captures = Captures(
        clipboard: clipboard, store: store, history: bench.history, previews: previews,
        files: bench.folder.appending(path: "Again"), present: { _ in })
      await captures.restore(entry, on: 1)
      let card = try #require(previews.entries.first?.card)
      #expect(card.messageText == "Marks could not be read")
      for action in [CardAction.copy, .save] {
        card.clearMessage()
        captures.act(action, on: entry.id)
        try await until { card.messageText == "Marks could not be read" }
      }
      #expect(clipboard.written.isEmpty && bench.savedFiles().isEmpty)
      #expect(captures.file(of: entry.id) == nil && previews.entries.count == 1)
      captures.act(.edit, on: entry.id)
      try await until { !captures.editors.isEmpty }
      #expect(captures.editors.values.first?.notice == "Marks could not be read")
      #expect(captures.editors[entry.id] == nil)
      #expect(try Data(contentsOf: marks) == Data("broken".utf8))
    }
  }

  @Test func closedLibraryGivesItsPicturesBack() async throws {
    try await withBench { bench in
      for _ in 0..<4 { await bench.capturer.take(.screen) }
      await bench.captures.settle()
      let entries = await bench.history.entries
      let thumbnails = Thumbnails(history: bench.history)
      for entry in entries { _ = await thumbnails.picture(of: entry, Theme.Size.recent) }
      let library = Library(thumbnails: thumbnails)
      library.show(entries)
      library.select([])
      library.window.contentView?.layoutSubtreeIfNeeded()
      try await until { library.isDrawn && thumbnails.count == 8 }
      library.window.close()
      #expect(thumbnails.count == 4)
      thumbnails.forget(Theme.Size.recent, except: [entries[0]])
      #expect(thumbnails.count == 1)
      // It is filled again when it opens again.
      library.windowDidBecomeKey(Notification(name: NSWindow.didBecomeKeyNotification))
      library.window.contentView?.layoutSubtreeIfNeeded()
      try await until { library.isDrawn && thumbnails.count == 5 }
    }
  }

  @Test func libraryOpensAndDeletesWhatIsSelected() async throws {
    try await withBench { bench in
      for _ in 0..<3 { await bench.capturer.take(.screen) }
      await bench.captures.settle()
      let entries = await bench.history.entries
      let library = Library(thumbnails: Thumbnails(history: bench.history))
      library.show(entries)
      var opened: [UUID] = []
      var deleted: [UUID] = []
      library.open = { opened.append($0.id) }
      library.delete = { deleted.append($0.id) }
      library.confirmDelete = { _, count in count == 2 }
      library.select([entries[1].id])
      library.openSelected()
      #expect(opened == [entries[1].id])
      library.select([entries[0].id, entries[2].id])
      library.deleteSelected()
      try await until { deleted == [entries[0].id, entries[2].id] }
      library.window.contentView?.layoutSubtreeIfNeeded()
      try await until { library.isDrawn }
      try Pictures.drawWindow(library.window, named: "library-light", appearance: .aqua)
    }
  }
}
