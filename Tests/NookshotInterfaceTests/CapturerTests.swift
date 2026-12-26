import AppKit
import CoreGraphics
import Foundation
import NookshotCore
import NookshotInterface
import Testing

@MainActor
@Suite struct CapturerTests {
  @Test func areaGoesToThePreviewAndNowhereElse() async throws {
    try await withBench { bench in
      try await bench.takeArea(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 60))
      #expect(bench.previews.entries.count == 1)
      #expect(bench.clipboard.written.isEmpty)
      #expect(bench.savedFiles().isEmpty)
      #expect(!bench.overlay.isOpen)
      #expect(
        bench.store.lastArea
          == Area(display: 1, frame: CGRect(x: 10, y: 10, width: 100, height: 50)))
      try await until { await bench.history.entries.count == 1 }
      let entry = try #require(await bench.history.entries.first)
      #expect(entry.application == "Notes")
      #expect(
        try await bench.history.picture(of: entry.id).pixels == CGSize(width: 200, height: 100))
    }
  }

  @Test func areaHoldsThePixelsThatWereFrozen() async throws {
    try await withBench { bench in
      try await bench.takeArea(from: CGPoint(x: 96, y: 150), to: CGPoint(x: 396, y: 250))
      try await until { await bench.history.entries.count == 1 }
      let entry = try #require(await bench.history.entries.first)
      let taken = try await bench.history.picture(of: entry.id)
      let whole = try Pictures.desktop(size: CGSize(width: 1200, height: 800), scale: 2)
      let expected = try whole.cropped(to: CGRect(x: 192, y: 300, width: 600, height: 200))
      #expect(try taken.encoded(as: .png) == expected.encoded(as: .png))
    }
  }

  @Test func choiceAfterACaptureIsCarriedOut() async throws {
    try await withBench { bench in
      bench.store.update {
        $0.afterCapture = [.copy, .save]
        $0.format = .jpg
        $0.sound = true
      }
      var sounds = 0
      bench.capturer.playSound = { sounds += 1 }
      try await bench.takeArea(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 60))
      #expect(bench.previews.entries.isEmpty)
      #expect(sounds == 1)
      let copied = try Bitmap.decoded(#require(bench.clipboard.written.first))
      #expect(copied.pixels == CGSize(width: 200, height: 100))
      #expect(copied.scale == 2)
      #expect(bench.savedFiles().count == 1)
      #expect(bench.savedFiles().first?.hasSuffix(".jpg") == true)
    }
  }

  @Test func singleDensityIsHalfTheSize() async throws {
    try await withBench { bench in
      bench.store.update {
        $0.afterCapture = .copy
        $0.density = .single
      }
      try await bench.takeArea(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 60))
      #expect(
        try Bitmap.decoded(#require(bench.clipboard.written.first)).pixels
          == CGSize(width: 100, height: 50))
    }
  }

  @Test func escapeLeavesNothing() async throws {
    try await withBench { bench in
      let capture = Task { await bench.capturer.take(.area) }
      try await until { bench.overlay.isOpen }
      bench.overlay.handle(.cancel)
      await capture.value
      #expect(bench.previews.entries.isEmpty)
      #expect(bench.store.lastArea == nil)
      #expect(await bench.history.entries.isEmpty)
      #expect(bench.complaints == 0)
    }
  }

  @Test func secondShortcutWhileChoosingIsIgnored() async throws {
    try await withBench { bench in
      let capture = Task { await bench.capturer.take(.area) }
      try await until { bench.overlay.isOpen }
      await bench.capturer.take(.screen)
      #expect(bench.previews.entries.isEmpty)
      bench.overlay.handle(.cancel)
      await capture.value
      await bench.capturer.take(.screen)
      #expect(bench.previews.entries.count == 1)
    }
  }

  @Test func nextShortcutDoesNotWaitForSaving() async throws {
    try await withBench { bench in
      bench.store.update { $0.afterCapture = [.preview, .copy, .save] }
      let first = Task { await bench.capturer.take(.screen) }
      try await until { bench.previews.entries.count == 1 }
      let second = Task { await bench.capturer.take(.screen) }
      await first.value
      await second.value
      #expect(bench.previews.entries.count == 2)
      #expect(bench.clipboard.written.count == 2)
      #expect(bench.savedFiles().count == 2)
    }
  }

  @Test func repeatTakesTheSameAreaWithoutAsking() async throws {
    try await withBench { bench in
      try await bench.takeArea(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 110, y: 60))
      await bench.capturer.take(.repeatArea)
      #expect(bench.previews.entries.count == 2)
      try await until { await bench.history.entries.count == 2 }
      for entry in await bench.history.entries {
        #expect(
          try await bench.history.picture(of: entry.id).pixels == CGSize(width: 200, height: 100))
      }
    }
  }

  @Test func repeatAsksWhenTheDisplayIsGone() async throws {
    try await withBench { bench in
      bench.store.lastArea = Area(display: 99, frame: CGRect(x: 0, y: 0, width: 10, height: 10))
      let capture = Task { await bench.capturer.take(.repeatArea) }
      try await until { bench.overlay.isOpen }
      bench.overlay.handle(.cancel)
      await capture.value
    }
  }

  @Test func screenTakesTheDisplayUnderThePointer() async throws {
    try await withBench { bench in
      bench.screen.displays.append(
        Display(id: 2, frame: CGRect(x: 1200, y: 0, width: 640, height: 480), scale: 1))
      bench.screen.pointer = CGPoint(x: 1300, y: 100)
      await bench.capturer.take(.screen)
      #expect(bench.screen.takenDisplays == [[2]])
      try await until { await bench.history.entries.count == 1 }
      let entry = try #require(await bench.history.entries.first)
      #expect(
        try await bench.history.picture(of: entry.id).pixels == CGSize(width: 640, height: 480))
    }
  }

  private static let window = WindowInfo(
    id: 5, application: "Mail", frame: CGRect(x: 50, y: 50, width: 400, height: 300), layer: 0,
    alpha: 1, process: 1)

  @Test(arguments: [true, false])
  func windowIsTakenWithOrWithoutShadow(_ shadow: Bool) async throws {
    try await withBench { bench in
      bench.screen.windowList = [Self.window]
      bench.store.update { $0.windowShadow = shadow }
      let capture = Task { await bench.capturer.take(.window) }
      try await until { bench.overlay.isOpen }
      bench.overlay.handle(.press(CGPoint(x: 100, y: 100)))
      bench.overlay.handle(.release(CGPoint(x: 100, y: 100)))
      await capture.value
      #expect(bench.screen.takenShadows == [shadow])
      try await until { await bench.history.entries.count == 1 }
      #expect(await bench.history.entries.first?.application == "Mail")
    }
  }

  @Test func windowThatClosedComesFromTheFrozenPicture() async throws {
    try await withBench { bench in
      bench.screen.windowList = [Self.window]
      bench.screen.goneWindows = [5]
      let capture = Task { await bench.capturer.take(.window) }
      try await until { bench.overlay.isOpen }
      bench.overlay.handle(.confirm)
      await capture.value
      try await until { await bench.history.entries.count == 1 }
      let entry = try #require(await bench.history.entries.first)
      #expect(
        try await bench.history.picture(of: entry.id).pixels == CGSize(width: 800, height: 600))
    }
  }

  @Test func withoutPermissionItAsksAndTakesNothing() async throws {
    try await withBench { bench in
      bench.screen.isAllowed = false
      var asked = 0
      bench.capturer.needsPermission = { asked += 1 }
      await bench.capturer.take(.area)
      #expect(asked == 1)
      #expect(!bench.overlay.isOpen)
      #expect(!bench.store.hadPermission)
    }
  }

  @Test func failureOfTheSystemIsHeard() async throws {
    try await withBench { bench in
      bench.screen.fails = true
      await bench.capturer.take(.area)
      #expect(bench.complaints == 1)
      bench.screen.fails = false
      await bench.capturer.take(.screen)
      #expect(bench.previews.entries.count == 1)
    }
  }

  private func card(_ bench: Bench) async throws -> Previews.Entry {
    await bench.capturer.take(.screen)
    return try #require(bench.previews.entries.first)
  }

  @Test func copyFromThePreviewClosesIt() async throws {
    try await withBench { bench in
      let entry = try await card(bench)
      bench.previews.act(entry.id, .copy)
      try await until { bench.previews.entries.isEmpty }
      #expect(bench.clipboard.written.count == 1)
    }
  }

  @Test func copyThatFailsStaysAndSaysSo() async throws {
    try await withBench { bench in
      bench.clipboard.works = false
      let entry = try await card(bench)
      bench.previews.act(entry.id, .copy)
      try await until { entry.card.messageText == "Not copied" }
      #expect(bench.previews.entries.count == 1)
    }
  }

  @Test func saveFromThePreviewWritesTheFile() async throws {
    try await withBench { bench in
      let entry = try await card(bench)
      bench.previews.act(entry.id, .save)
      try await until { bench.previews.entries.isEmpty }
      #expect(bench.savedFiles().count == 1)
      #expect(bench.savedFiles().first?.hasSuffix(".png") == true)
    }
  }

  @Test func saveInAMissingFolderStaysAndSaysSo() async throws {
    try await withBench { bench in
      bench.store.update { $0.folder = bench.folder.appending(path: "gone/deep") }
      let entry = try await card(bench)
      bench.previews.act(entry.id, .save)
      try await until { entry.card.messageText == "No folder deep" }
      #expect(bench.previews.entries.count == 1)
    }
  }

  @Test func captureThatCannotBeKeptSaysSo() async throws {
    try await withBench { bench in
      try Data().write(to: bench.folder.appending(path: "History"))
      let entry = try await card(bench)
      try await until { entry.card.messageText == "Not kept in Recent" }
    }
  }

  @Test func deleteRemovesEveryTrace() async throws {
    try await withBench { bench in
      let entry = try await card(bench)
      let files = bench.folder.appending(path: "Files/\(entry.id.uuidString)").path(
        percentEncoded: false)
      try await until { bench.previews.file(entry.id) != nil }
      #expect(FileManager.default.fileExists(atPath: files))
      bench.previews.act(entry.id, .delete)
      #expect(bench.previews.entries.isEmpty)
      try await until {
        let isStored = await !bench.history.entries.isEmpty
        return !isStored && !FileManager.default.fileExists(atPath: files)
      }
    }
  }

  @Test func reopenedCaptureIsNotStoredTwice() async throws {
    try await withBench { bench in
      let entry = try await card(bench)
      try await until { await bench.history.entries.count == 1 }
      let stored = try #require(await bench.history.entries.first)
      await bench.capturer.reopen(stored)
      #expect(bench.previews.entries.count == 1)
      bench.previews.close(entry.id)
      await bench.capturer.reopen(stored)
      #expect(bench.previews.entries.map(\.id) == [stored.id])
      try await bench.history.remove(stored.id)
      bench.previews.close(stored.id)
      await bench.capturer.reopen(stored)
      #expect(bench.complaints == 1)
      #expect(await bench.history.entries.isEmpty)
    }
  }
}
