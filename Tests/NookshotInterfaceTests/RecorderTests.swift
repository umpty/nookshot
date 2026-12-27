import AVFoundation
import AppKit
import Foundation
import NookshotCore
import NookshotFilm
import NookshotInterface
import Testing

@MainActor
extension Bench {
  /// Records the screen for `seconds`, and waits for the preview.
  func record(_ seconds: Double = 2) async throws -> UUID {
    await recorder.toggle(.recordScreen)
    try await camera.film(seconds)
    await recorder.stop()
    return try #require(previews.entries.first?.id)
  }

  func chooseForRecording(_ body: (Overlay) throws -> Void) async throws {
    let start = Task { await recorder.toggle(.record) }
    try await until { self.overlay.isOpen }
    try body(overlay)
    await start.value
  }
}

@MainActor
@Suite struct RecorderTests {
  @Test func areaIsRecordedToTheSecondPress() async throws {
    try await withBench { bench in
      var changes: [Double?] = []
      bench.recorder.changed = { changes.append(bench.recorder.elapsed) }
      try await bench.chooseForRecording { overlay in
        overlay.handle(.press(CGPoint(x: 100, y: 100)))
        overlay.handle(.drag(CGPoint(x: 400.5, y: 300)))
        overlay.handle(.release(CGPoint(x: 400.5, y: 300)))
      }
      let order = try #require(bench.camera.orders.first)
      #expect(order.size == CGSize(width: 600, height: 400))
      #expect(
        order.source == .display(1, part: CGRect(x: 100, y: 100, width: 300, height: 200)))
      #expect(bench.recorder.isRecording && bench.camera.isRunning)
      let outline = try #require(bench.recorder.outlinePanel)
      #expect(outline.frame.size == CGSize(width: 304, height: 204) && outline.ignoresMouseEvents)
      #expect(!outline.hasShadow)
      try await bench.camera.film(2)
      try await until { changes.contains { ($0 ?? 0) >= 1 } }
      await bench.recorder.toggle(.recordScreen)
      #expect(!bench.recorder.isRecording && !bench.camera.isRunning)
      #expect(bench.recorder.outlinePanel == nil && changes.last == .some(nil))
      let entry = try #require(await bench.history.entries.first)
      #expect(abs((entry.film?.duration ?? 0) - 2) < 0.2 && entry.application == "Notes")
      let card = try #require(bench.previews.entries.first?.card)
      #expect(card.accessibilityLabel() == "Recording, 0:02")
      #expect(await bench.history.unfinishedFilms.isEmpty)
    }
  }

  @Test func clickTakesTheWindowAndBesideAllOfThemTheDisplay() async throws {
    try await withBench { bench in
      bench.screen.windowList = [
        WindowInfo(
          id: 7, application: "Mail", frame: CGRect(x: 100, y: 100, width: 300, height: 200),
          layer: 0, alpha: 1, process: 1)
      ]
      for (point, source, size) in [
        (CGPoint(x: 150, y: 150), FilmOrder.Source.window(7), CGSize(width: 600, height: 400)),
        (
          CGPoint(x: 900, y: 700),
          .display(1, part: CGRect(x: 0, y: 0, width: 1200, height: 800)),
          CGSize(width: 2400, height: 1600)
        ),
      ] {
        try await bench.chooseForRecording { overlay in
          overlay.handle(.press(point))
          overlay.handle(.release(point))
        }
        #expect(bench.camera.orders.last?.source == source)
        #expect(bench.camera.orders.last?.size == size)
        #expect(bench.recorder.outlinePanel == nil)
        await bench.recorder.stop()
      }
      // Nothing was filmed, so nothing is kept.
      #expect(await bench.history.entries.isEmpty)
      #expect(bench.told.count == 2 && bench.told[0].hasPrefix("Nothing was recorded"))
    }
  }

  @Test func howItIsRecordedCanBeChangedOnTheWay() async throws {
    try await withBench { bench in
      try await bench.chooseForRecording { overlay in
        for choice in [FilmSwitch.systemSound, .microphone, .pointer, .clicks] {
          overlay.change(choice)
        }
        overlay.handle(.press(CGPoint(x: 10, y: 10)))
        overlay.handle(.release(CGPoint(x: 210, y: 110)))
      }
      let options = try #require(bench.camera.orders.first?.options)
      #expect(options.hasSystemSound && options.hasMicrophone && !options.pointer && options.clicks)
      // It holds for this one recording. What the next one starts with is only set in Settings.
      #expect(bench.store.current.film == FilmOptions())
      #expect(bench.recorder.hasMicrophone)
      #expect(bench.camera.askedForMicrophone == 1)
      await bench.recorder.stop()
      try await bench.chooseForRecording { overlay in
        overlay.change(.microphone)
        overlay.handle(.cancel)
      }
      #expect(bench.camera.orders.count == 1)
      await bench.recorder.toggle(.recordScreen)
      #expect(bench.camera.orders.last?.options == FilmOptions() && !bench.recorder.hasMicrophone)
      await bench.recorder.stop()
    }
  }

  @Test func recordingWithoutTheMicrophoneHasToBeWanted() async throws {
    try await withBench { bench in
      bench.store.update { $0.film.microphone = true }
      bench.camera.givesMicrophone = false
      await bench.recorder.toggle(.recordScreen)
      #expect(!bench.recorder.isRecording)
      bench.recorder.askAboutMicrophone = { .without }
      await bench.recorder.toggle(.recordScreen)
      #expect(bench.recorder.isRecording && bench.camera.askedForMicrophone == 1)
      #expect(bench.camera.orders.first?.options.microphone == false)
      #expect(bench.store.current.film.microphone)
      await bench.recorder.stop()
    }
  }

  @Test func recordingEndsBeforeTheDiskIsFull() async throws {
    try await withBench { bench in
      await bench.recorder.toggle(.recordScreen)
      try await bench.camera.film(1)
      bench.camera.space = Recorder.leastSpace - 1
      try await until { bench.previews.entries.count == 1 }
      #expect(bench.previews.entries.first?.card.messageText == "Disk full")
      #expect(await bench.history.entries.first?.film?.duration != nil)
      await bench.recorder.toggle(.recordScreen)
      #expect(!bench.recorder.isRecording && bench.told == ["Recording did not start: Disk full"])
    }
  }

  @Test func recordingThatBreaksDownIsKept() async throws {
    try await withBench { bench in
      bench.camera.fails = true
      await bench.recorder.toggle(.recordScreen)
      #expect(!bench.recorder.isRecording && bench.told.count == 1)
      #expect(bench.told[0].hasPrefix("Recording did not start: "))
      #expect(await bench.history.entries.isEmpty)
      bench.camera.fails = false
      await bench.recorder.toggle(.recordScreen)
      try await bench.camera.film(1)
      bench.camera.breakDown()
      try await until { bench.previews.entries.count == 1 }
      #expect(bench.previews.entries.first?.card.messageText == "Stopped early")
    }
  }

  /// The folder as it is at one moment of a recording is what a crash leaves behind.
  @Test func recordingThatWasCutOffComesBack() async throws {
    try await withBench { bench in
      await bench.recorder.toggle(.recordScreen)
      try await bench.camera.film(5)
      let left = bench.folder.appending(path: "Left")
      try FileManager.default.copyItem(at: bench.folder.appending(path: "History"), to: left)
      let empty = left.appending(path: UUID().uuidString)
      try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
      let unreadable = History(root: left, limit: .init(count: 9))
      let broken = UUID()
      try Data("half a film".utf8).write(
        to: await unreadable.beginFilm(
          broken, date: .distantPast, application: nil, options: FilmOptions()))
      await bench.recorder.stop()

      let history = History(root: left, limit: .init(count: 9))
      let films = Films(
        clipboard: bench.clipboard, store: bench.store, history: history, previews: bench.previews,
        files: bench.folder.appending(path: "Files"), present: { _ in })
      let recorder = Recorder(
        screen: bench.screen, camera: bench.camera, store: bench.store, overlay: bench.overlay,
        history: history, films: films, place: { _ in })
      bench.previews.close(try #require(bench.previews.entries.first?.id))
      await recorder.recover()
      let entry = try #require(bench.previews.entries.first)
      #expect(entry.card.messageText == "Recovered")
      let duration = try #require(await history.entries.compactMap(\.film?.duration).first)
      #expect(duration >= 5 - 2 * FilmWriter.fragment, "\(duration)")
      // What cannot be read is not thrown away.
      #expect(await history.unfinishedFilms.map(\.id) == [broken])
      #expect(bench.previews.entries.count == 1)
      await history.keep(.init(count: 0))
      // The history is off, so it only lives as long as its preview.
      bench.previews.close(entry.id)
      try await until { await history.entries.filter { !$0.isDamaged }.map(\.id) == [broken] }
    }
  }
}

@MainActor
@Suite struct FilmsTests {
  @Test func previewCopiesAndSavesAFile() async throws {
    try await withBench { bench in
      let id = try await bench.record()
      try await until { bench.films.file(of: id) != nil }
      bench.films.act(.save, on: id)
      try await until { bench.previews.entries.isEmpty }
      let name = try #require(bench.savedFiles().first)
      #expect(name.hasPrefix("Recording ") && name.hasSuffix(".mp4"))
      let entry = try #require(await bench.history.entries.first)
      await bench.films.open(entry, on: 1)
      let window = try #require(bench.films.windows[id])
      window.choose(.gif, width: 480)
      window.perform(.copy)
      try await until { bench.films.windows.isEmpty }
      let file = try #require(bench.clipboard.files.first)
      #expect(file.pathExtension == "gif")
      #expect(try Bitmap.decoded(Data(contentsOf: file)).pixels == CGSize(width: 480, height: 320))
      #expect(bench.previews.entries.isEmpty)
    }
  }

  @Test func preferencesAreFollowedWithoutAPreview() async throws {
    try await withBench { bench in
      bench.store.update { $0.afterCapture = [.copy, .save] }
      await bench.recorder.toggle(.recordScreen)
      try await bench.camera.film(1)
      await bench.recorder.stop()
      #expect(bench.previews.entries.isEmpty)
      #expect(bench.savedFiles().count == 1 && bench.clipboard.files.count == 1)
    }
  }

  @Test func problemsAreSaid() async throws {
    try await withBench { bench in
      let id = try await bench.record(1)
      let card = try #require(bench.previews.entries.first?.card)
      bench.clipboard.works = false
      bench.films.act(.copy, on: id)
      try await until { card.messageText == "Not copied" }
      bench.store.update { $0.folder = URL(filePath: "/none/of/these") }
      bench.films.act(.save, on: id)
      try await until { card.messageText == "No folder these" }
      bench.films.act(.delete, on: id)
      try await until { await bench.history.entries.isEmpty }
      #expect(bench.previews.entries.isEmpty)
      await bench.films.open(
        History.Entry(id: UUID(), date: Date(), application: nil, film: .init(duration: 1)), on: 1)
      #expect(bench.films.windows.isEmpty)
    }
  }

  private func key(_ code: UInt16, _ letter: String = "", _ flags: NSEvent.ModifierFlags = [])
    throws -> NSEvent
  {
    try #require(
      NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false,
        keyCode: code))
  }

  @Test func partIsChosenWithKeysAndRemembered() async throws {
    try await withBench { bench in
      let id = try await bench.record(3)
      bench.films.act(.edit, on: id)
      let window = try #require(bench.films.windows[id])
      #expect(bench.presented == [window.window] && bench.previews.entries.isEmpty)
      let screen = try #require(window.window.initialFirstResponder)
      screen.keyDown(with: try key(124, "", .shift))
      screen.keyDown(with: try key(34, "i"))
      screen.keyDown(with: try key(124, "", .shift))
      screen.keyDown(with: try key(31, "o"))
      #expect(abs(window.time - 2) < 0.01)
      screen.keyDown(with: try key(115))
      #expect(abs(window.time - 1) < 0.01)
      screen.keyDown(with: try key(53))
      try await until { bench.previews.entries.count == 1 }
      #expect(bench.films.windows.isEmpty)
      #expect(bench.previews.entries.first?.card.accessibilityLabel() == "Recording, 0:01")
      bench.films.act(.copy, on: id)
      try await until { bench.previews.entries.isEmpty }
      let film = try await Film(#require(bench.clipboard.files.first))
      #expect(abs(film.duration - 1) < 0.1, "\(film.duration)")

      let entry = try #require(await bench.history.entries.first)
      await bench.films.open(entry, on: 1)
      let again = try #require(bench.films.windows[id])
      #expect(abs(again.time - 1) < 0.01)
      #expect(
        again.window.initialFirstResponder?.performKeyEquivalent(
          with: try key(6, "z", .command)) == true)
      again.window.initialFirstResponder?.keyDown(with: try key(119))
      #expect(again.time > 2.8)
      again.perform(.save)
      try await until { again.notice.hasPrefix("Saved") }
      again.window.close()
      try await until { bench.films.windows.isEmpty }
      #expect(bench.previews.entries.isEmpty)
    }
  }

  @Test func playingStaysWithinThePart() async throws {
    try await withBench { bench in
      let id = try await bench.record(1)
      bench.films.act(.edit, on: id)
      let window = try #require(bench.films.windows[id])
      window.player.isMuted = true
      window.press(.step(0.3))
      window.press(.start)
      window.press(.play)
      #expect(window.isPlaying)
      try await until { !window.isPlaying }
      #expect(window.time > 0.8 && window.time < 1.2, "\(window.time)")
      window.press(.play)
      window.press(.play)
      #expect(!window.isPlaying)
      window.window.close()
    }
  }

  private func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
    try #require(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 1))
  }

  private func strip(in view: NSView?) -> NSView? {
    guard let view else { return nil }
    if view.accessibilityChildren()?.count == 3, view.accessibilityLabel() == "Recording" {
      return view
    }
    return view.subviews.lazy.compactMap { self.strip(in: $0) }.first
  }

  @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
  func windowIsDrawnAndItsGripsMove(_ appearance: NSAppearance.Name) async throws {
    let suffix = appearance == .aqua ? "light" : "dark"
    try await withBench { bench in
      let id = try await bench.record(3)
      let card = try #require(bench.previews.entries.first?.card)
      try Pictures.draw(card, named: "film-card-\(suffix)", appearance: appearance, padding: 16)
      bench.films.act(.edit, on: id)
      let window = try #require(bench.films.windows[id])
      let bar = try #require(strip(in: window.window.contentView))
      window.window.contentView?.layoutSubtreeIfNeeded()
      let left = bar.convert(CGPoint(x: 6, y: 20), to: nil)
      let middle = bar.convert(CGPoint(x: bar.bounds.midX, y: 20), to: nil)
      bar.mouseDown(with: try mouse(.leftMouseDown, left))
      bar.mouseDragged(with: try mouse(.leftMouseDragged, middle))
      bar.mouseUp(with: try mouse(.leftMouseUp, middle))
      #expect(abs(window.time - 1.55) < 0.1, "\(window.time)")
      let end = try #require(bar.accessibilityChildren()?[1] as? NSAccessibilityElement)
      #expect(end.accessibilityPerformDecrement() && end.accessibilityLabel() == "End")
      try await Task.sleep(for: .milliseconds(500))
      try Pictures.drawWindow(window.window, named: "film-\(suffix)", appearance: appearance)
      window.choose(.gif, width: 800)
      window.window.close()
      try await until { bench.previews.entries.count == 1 }
      bench.films.act(.edit, on: id)
      let gif = try #require(bench.films.windows[id])
      try await Task.sleep(for: .milliseconds(500))
      try Pictures.drawWindow(gif.window, named: "film-gif-\(suffix)", appearance: appearance)
      gif.window.close()
    }
  }

  @Test func choicesAreDrawnOnTheOverlay() async throws {
    try await withBench { bench in
      bench.store.update { $0.film.systemSound = true }
      try await bench.chooseForRecording { overlay in
        let view = try #require(overlay.openViews.first)
        overlay.handle(.move(CGPoint(x: 500, y: 320)))
        try Pictures.draw(view, named: "overlay-record")
        view.keyDown(with: try key(5, "g"))
        try Pictures.draw(view, named: "overlay-record-gif")
        overlay.handle(.cancel)
      }
    }
  }
}
