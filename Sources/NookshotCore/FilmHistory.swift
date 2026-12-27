package import Foundation

extension History {
  package struct FilmFacts: Sendable, Codable, Equatable {
    /// Its length in seconds. Missing as long as the recording goes on, and after it was cut off.
    package let duration: Double?
    /// What it was meant to become.
    package let format: FilmFormat?
    package let gifWidth: Int?

    package init(duration: Double?, format: FilmFormat? = nil, gifWidth: Int? = nil) {
      self.duration = duration
      self.format = format
      self.gifWidth = gifWidth
    }
  }

  /// What was chosen for a finished recording.
  private struct Cut: Codable {
    var version = 1
    let start: Double
    let end: Double
    let format: FilmFormat?
    let gifWidth: Int?
  }

  private static let growingName = "recording.mov"
  private static let completeName = "recording.mp4"
  private static let cutName = "cut.json"

  /// Makes room for a recording, and returns where it is written while it is made.
  package func beginFilm(_ id: UUID, date: Date, application: String?, options: FilmOptions) throws
    -> URL
  {
    let entry = Entry(
      id: id, date: date, application: application,
      film: FilmFacts(duration: nil, format: options.format, gifWidth: options.gifWidth),
      isOpen: true)
    _ = entries
    try prepareFolder(of: id)
    try write(entry)
    know(entry)
    return growingFile(of: id)
  }

  /// Remembers that a recording has its whole length. When that cannot be written, it is recovered at the next start.
  package func completeFilm(_ id: UUID, duration: Double) -> Entry? {
    guard let old = entries.first(where: { $0.id == id }) else { return nil }
    let entry = Entry(
      id: id, date: old.date, application: old.application,
      film: FilmFacts(
        duration: duration, format: old.film?.format, gifWidth: old.film?.gifWidth),
      isOpen: old.isOpen)
    know(entry)
    try? write(entry)
    prune()
    return entry
  }

  /// Recordings that were cut off, by a crash for example.
  package var unfinishedFilms: [Entry] { entries.filter(\.isUnfinished) }

  /// The file that is written while the recording goes on.
  package nonisolated func growingFile(of id: UUID) -> URL {
    folder(of: id).appending(path: Self.growingName)
  }

  /// The file with an index and one track of sound that takes its place.
  package nonisolated func completeFile(of id: UUID) -> URL {
    folder(of: id).appending(path: Self.completeName)
  }

  /// The recording, in the form it has at the moment.
  package nonisolated func filmFile(of id: UUID) -> URL {
    let complete = completeFile(of: id)
    return FileManager.default.fileExists(atPath: complete.path(percentEncoded: false))
      ? complete : growingFile(of: id)
  }

  /// Removes the first file of a recording once the complete one is there, so that it does not take its place twice.
  package func dropGrowingFile(of id: UUID) {
    guard filmFile(of: id) == completeFile(of: id) else { return }
    try? FileManager.default.removeItem(at: growingFile(of: id))
    if let entry = entries.first(where: { $0.id == id }) { know(entry) }
    prune()
  }

  /// What was chosen for a recording. All of it, when nothing was chosen or it cannot be read.
  package func choice(for entry: Entry, duration: Double, usual: FilmOptions) -> FilmChoice {
    var choice = FilmChoice(
      range: FilmRange(duration: duration), format: entry.film?.format ?? usual.format,
      gifWidth: entry.film?.gifWidth ?? usual.gifWidth)
    let file = folder(of: entry.id).appending(path: Self.cutName)
    if let data = try? Data(contentsOf: file),
      let cut = try? JSONDecoder().decode(Cut.self, from: data),
      cut.version == Self.version
    {
      choice.range.setEnd(cut.end)
      choice.range.setStart(cut.start)
      choice.format = cut.format ?? choice.format
      choice.gifWidth = min(10_000, max(0, cut.gifWidth ?? choice.gifWidth))
    }
    return choice
  }

  package func set(_ choice: FilmChoice, for id: UUID) throws {
    let cut = Cut(
      start: choice.range.start, end: choice.range.end, format: choice.format,
      gifWidth: choice.gifWidth)
    try JSONEncoder().encode(cut).write(
      to: folder(of: id).appending(path: Self.cutName), options: .atomic)
  }
}
