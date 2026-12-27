import AppKit
import Darwin
import NookshotCore
import Testing

@testable import NookshotInterface

/// What the process uses at a moment.
private struct Usage {
  let megabytes: Double
  let seconds: Double
  let files: Int

  static func now() throws -> Usage {
    var info = rusage_info_v4()
    // SAFETY: the call fills the value, whose kind belongs to the flavour.
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      unsafe pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
        unsafe proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
      }
    }
    try #require(result == 0)
    var used = rusage()
    // SAFETY: the call fills the value.
    unsafe getrusage(RUSAGE_SELF, &used)
    let seconds =
      Double(used.ru_utime.tv_sec + used.ru_stime.tv_sec)
      + Double(used.ru_utime.tv_usec + used.ru_stime.tv_usec) / 1_000_000
    return Usage(
      megabytes: Double(info.ri_phys_footprint) / 1_048_576, seconds: seconds,
      files: try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count)
  }
}

/// Hours of use in a row, with nothing on the screen. `NOOKSHOT_LONG` says for how many minutes.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOOKSHOT_LONG"] != nil), .serialized)
struct Endurance {
  private static let captures = 500
  /// The first rounds fill what is kept on purpose, such as the small pictures of the lists.
  private static let warmUp = 3
  private static let mostGrowth = 40.0

  private func turnRunLoop(_ seconds: Double = 0.02) {
    autoreleasepool { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }
  }

  private func fill(_ bench: Bench) async throws {
    await bench.history.keep(.init(count: Self.captures))
    let png = try Pictures.desktop(size: CGSize(width: 700, height: 440), scale: 2).encoded(
      as: .png)
    for index in 0..<Self.captures {
      try await bench.history.add(
        History.Entry(
          id: UUID(), date: Date(timeIntervalSince1970: 900_000_000 + Double(index) * 600),
          application: "Notes"), png: png)
    }
  }

  private func previewsComeAndGo(_ bench: Bench) async throws {
    for _ in 0..<8 { await bench.capturer.take(.screen) }
    try await bench.takeArea(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 380))
    for entry in bench.previews.entries {
      entry.card.setHovered(true)
      entry.card.show(message: "Saved", isProblem: false)
      _ = try Pictures.render(entry.card, scale: 2)
      entry.card.setHovered(false)
      bench.previews.close(entry.id)
    }
    await bench.captures.settle()
  }

  /// Nobody took care of what was in the window.
  private func closePreviewThatComesBack(_ bench: Bench) async throws {
    try await until { !bench.previews.entries.isEmpty }
    for entry in bench.previews.entries { bench.previews.close(entry.id) }
  }

  private func editorOpensAndCloses(_ bench: Bench) async throws {
    await bench.capturer.take(.screen)
    let id = try #require(bench.previews.entries.first?.id)
    bench.captures.act(.edit, on: id)
    try await until { bench.captures.editors[id] != nil }
    if let editor = bench.captures.editors[id] {
      editor.canvas.take(.crop)
      editor.canvas.take(.arrow)
      editor.canvas.change { editor in
        _ = editor.press(at: CGPoint(x: 200, y: 200), reach: 12)
        editor.drag(to: CGPoint(x: 900, y: 700))
        editor.release(at: CGPoint(x: 900, y: 700), reach: 12)
      }
      if let view = editor.window.contentView?.above { _ = try Pictures.render(view, scale: 2) }
      editor.close()
    }
    try await until { bench.captures.editors.isEmpty }
    try await closePreviewThatComesBack(bench)
    await bench.captures.settle()
  }

  private func recorderOpensAndCloses(_ bench: Bench) async throws {
    let id = try await bench.record(1)
    bench.films.act(.edit, on: id)
    let window = try #require(bench.films.windows[id])
    try await until { window.isDrawn }
    window.choose(.gif, width: 400)
    window.press(.step(0.4))
    if let view = window.window.contentView?.above { _ = try Pictures.render(view, scale: 2) }
    window.window.close()
    try await until { bench.films.windows.isEmpty }
    try await closePreviewThatComesBack(bench)
    await bench.films.settle()
  }

  @Test func memoryGoesBackAfterEachRound() async throws {
    let minutes = Double(ProcessInfo.processInfo.environment["NOOKSHOT_LONG"] ?? "") ?? 1
    try await withBench { bench in
      try await fill(bench)
      let thumbnails = Thumbnails(history: bench.history)
      let library = Library(thumbnails: thumbnails)
      let begin = ContinuousClock.now
      var rounds: [Usage] = []
      repeat {
        try await previewsComeAndGo(bench)
        try await editorOpensAndCloses(bench)
        try await recorderOpensAndCloses(bench)
        library.show(await bench.history.entries)
        library.select([])
        library.window.contentView?.layoutSubtreeIfNeeded()
        try await until { library.isDrawn }
        bench.forgetWindows()
        for _ in 0..<10 { turnRunLoop() }
        let usage = try Usage.now()
        rounds.append(usage)
        let time = (ContinuousClock.now - begin).components.seconds
        print(
          "round \(rounds.count) at \(time) s: \(Int(usage.megabytes)) MB, "
            + "\(usage.files) files, \(Int(usage.seconds)) s of processor time")
        #expect(await bench.history.entries.count == Self.captures)
        #expect(bench.previews.entries.isEmpty)
      } while ContinuousClock.now - begin < .seconds(minutes * 60) || rounds.count <= Self.warmUp
      let (first, last) = (rounds[Self.warmUp - 1], rounds[rounds.count - 1])
      #expect(last.megabytes < first.megabytes + Self.mostGrowth)
      #expect(last.files <= first.files + 4)
    }
  }
}
