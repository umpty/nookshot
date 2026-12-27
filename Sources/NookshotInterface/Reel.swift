import AVFoundation
package import Foundation
package import NookshotCore
package import NookshotFilm

/// A recording in use, and the file that is made of it.
@MainActor
package final class Reel {
  /// Everything the file depends on.
  private struct Wish: Equatable {
    let choice: FilmChoice
    let name: String
  }

  package let entry: History.Entry
  package private(set) var film: Film
  package var choice: FilmChoice
  /// Whether another program may still read a file that was made here.
  package var isTaken = false
  /// How much of the file is made, from 0 to 1.
  package var progress: (Double) -> Void = { _ in }
  /// Where the files are that are copied and dragged out.
  package let folder: URL
  private let history: History
  private var work: (wish: Wish, task: Task<URL, any Error>)?
  private var made: (wish: Wish, file: URL)?

  init(
    _ entry: History.Entry, _ film: Film, choice: FilmChoice, history: History, files: URL
  ) {
    self.entry = entry
    self.film = film
    self.choice = choice
    self.history = history
    folder = files.appending(path: entry.id.uuidString)
  }

  package func name(_ preferences: Preferences) -> String {
    NamePattern(preferences.namePattern).forRecordings.name(
      .init(
        date: entry.date, application: entry.application,
        pixels: choice.format == .gif ? film.gifSize(width: choice.gifWidth) : film.size))
  }

  private func wish(_ preferences: Preferences) -> Wish {
    Wish(choice: choice, name: name(preferences))
  }

  /// The file, when it is made already.
  package func readyFile(_ preferences: Preferences) -> URL? {
    guard let made, made.wish == wish(preferences),
      FileManager.default.fileExists(atPath: made.file.path(percentEncoded: false))
    else { return nil }
    return made.file
  }

  /// Makes the file, or waits for the one that is being made.
  package func file(_ preferences: Preferences) async throws -> URL {
    if let file = readyFile(preferences) { return file }
    let wish = wish(preferences)
    if let work, work.wish == wish { return try await work.task.value }
    work?.task.cancel()
    let place = folder.appending(path: UUID().uuidString)
    let (values, report) = AsyncStream.makeStream(
      of: Double.self, bufferingPolicy: .bufferingNewest(1))
    let listener = Task { for await value in values { progress(value) } }
    let whole = choice.format == .mp4 && choice.range.isWhole
    let task = Task { [film] in
      defer { report.finish() }
      try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
      let choice = wish.choice
      let file = place.appending(path: "\(wish.name).\(choice.format.rawValue)")
      if whole {
        // The file system shares the bytes, so this one takes no space of its own.
        let complete = try await complete { report.yield($0) }
        try FileManager.default.copyItem(at: complete, to: file)
      } else {
        try await film.export(
          choice.range, as: choice.format, gifWidth: choice.gifWidth, to: file
        ) { report.yield($0) }
      }
      return file
    }
    work = (wish, task)
    defer {
      listener.cancel()
      if work?.wish == wish { work = nil }
    }
    let file = try await task.value
    made = (wish, file)
    return file
  }

  /// The whole recording as an MP4 in the history, where it takes the place of the file it grew in.
  private func complete(_ progress: @escaping Film.Progress) async throws -> URL {
    let file = history.completeFile(of: entry.id)
    if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) { return file }
    let growing = file.deletingLastPathComponent().appending(
      path: UUID().uuidString + History.partSuffix)
    defer { try? FileManager.default.removeItem(at: growing) }
    try await film.export(
      FilmRange(duration: film.duration), as: .mp4, gifWidth: 0, to: growing, progress: progress)
    try FileManager.default.moveItem(at: growing, to: file)
    return file
  }

  /// Lets go of the file the recording grew in, once nothing plays it any more.
  package func settle() async {
    let file = history.completeFile(of: entry.id)
    guard film.asset.url != file, let film = try? await Film(file) else { return }
    self.film = film
    await history.dropGrowingFile(of: entry.id)
  }

  package func stop() { work?.task.cancel() }

  /// Returns when nothing is written any more.
  package func stopped() async {
    stop()
    _ = try? await work?.task.value
  }

  /// Removes the files, unless another program may still read them.
  package func removeFiles() {
    if !isTaken { try? FileManager.default.removeItem(at: folder) }
  }
}
