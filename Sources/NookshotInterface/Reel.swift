package import Foundation
package import NookshotCore
package import NookshotFilm

/// A recording in use, and the file that is made of it.
@MainActor
package final class Reel {
  /// Everything the file depends on.
  private struct Wish: Equatable {
    let range: FilmRange
    let format: FilmFormat
    let gifWidth: Int
    let name: String
  }

  package let entry: History.Entry
  package let film: Film
  package var range: FilmRange
  /// How much of the file is made, from 0 to 1.
  package var progress: (Double) -> Void = { _ in }
  private let folder: URL
  private var work: (wish: Wish, task: Task<URL, any Error>)?
  private var made: (wish: Wish, file: URL)?

  init(_ entry: History.Entry, _ film: Film, range: FilmRange, folder: URL) {
    self.entry = entry
    self.film = film
    self.range = range
    self.folder = folder
  }

  package func name(_ preferences: Preferences) -> String {
    NamePattern(preferences.namePattern).forRecordings.name(
      .init(
        date: entry.date, application: entry.application,
        pixels: preferences.film.format == .gif
          ? film.gifSize(width: preferences.film.gifWidth) : film.size))
  }

  private func wish(_ preferences: Preferences) -> Wish {
    Wish(
      range: range, format: preferences.film.format, gifWidth: preferences.film.gifWidth,
      name: name(preferences))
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
    let place = folder.appending(path: entry.id.uuidString).appending(path: UUID().uuidString)
    let (values, report) = AsyncStream.makeStream(
      of: Double.self, bufferingPolicy: .bufferingNewest(1))
    let listener = Task { for await value in values { progress(value) } }
    let task = Task { [film] in
      defer { report.finish() }
      try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
      let file = place.appending(path: "\(wish.name).\(wish.format.rawValue)")
      try await film.export(wish.range, as: wish.format, gifWidth: wish.gifWidth, to: file) {
        report.yield($0)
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

  package func stop() { work?.task.cancel() }
}
