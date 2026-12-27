package import Foundation

/// One picture that was taken, with what its file name is made of.
package struct Capture: Sendable, Identifiable {
  package let id: UUID
  package let date: Date
  package let application: String?
  package let picture: Bitmap

  package init(id: UUID = UUID(), date: Date, application: String?, picture: Bitmap) {
    self.id = id
    self.date = date
    self.application = application
    self.picture = picture
  }

  package var facts: NamePattern.Facts {
    NamePattern.Facts(date: date, application: application, pixels: picture.pixels)
  }
}

/// The last captures on disk, readable by this user only.
package actor History {
  package struct Entry: Sendable, Codable, Identifiable, Equatable {
    package let id: UUID
    package let date: Date
    package let application: String?

    package init(id: UUID, date: Date, application: String?) {
      self.id = id
      self.date = date
      self.application = application
    }
  }

  private struct Record: Codable {
    var version = 1
    let entry: Entry
  }

  private static let version = 1
  private static let pictureName = "picture.png"
  private static let recordName = "capture.json"
  private static let drawingName = "drawing.json"
  private static let ownerOnly = [FileAttributeKey.posixPermissions: 0o700]

  private let root: URL
  private var limit: Int
  private var known: [Entry]?

  package init(root: URL, limit: Int) {
    self.root = root
    self.limit = limit
  }

  /// Newest first.
  package var entries: [Entry] {
    if let known { return known }
    let folders =
      (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
      ?? []
    let found = folders.compactMap { folder -> Entry? in
      guard
        let data = try? Data(contentsOf: folder.appending(path: Self.recordName)),
        let record = try? JSONDecoder().decode(Record.self, from: data),
        record.version == Self.version, record.entry.id.uuidString == folder.lastPathComponent
      else { return nil }
      return record.entry
    }
    let sorted = found.sorted { $0.date > $1.date }
    known = sorted
    return sorted
  }

  package func add(_ capture: Capture) throws {
    guard limit > 0 else { return }
    let folder = folder(of: capture.id)
    let entry = Entry(id: capture.id, date: capture.date, application: capture.application)
    let before = entries
    try FileManager.default.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: Self.ownerOnly)
    do {
      try capture.picture.encoded(as: .png).write(to: folder.appending(path: Self.pictureName))
      try JSONEncoder().encode(Record(entry: entry)).write(
        to: folder.appending(path: Self.recordName), options: .atomic)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
    known = [entry] + before.filter { $0.id != entry.id }
    prune()
  }

  package func picture(of id: UUID) throws -> Bitmap {
    try Bitmap.decoded(Data(contentsOf: folder(of: id).appending(path: Self.pictureName)))
  }

  /// What was drawn on a capture. Nothing, when it was never edited.
  package func drawing(of id: UUID) throws -> Drawing {
    let file = folder(of: id).appending(path: Self.drawingName)
    guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else {
      return Drawing()
    }
    return try Drawing.decoded(Data(contentsOf: file))
  }

  /// Keeps `drawing` next to its picture, which stays as it was taken. Fails when the capture is not kept.
  package func set(_ drawing: Drawing, for id: UUID) throws {
    let file = folder(of: id).appending(path: Self.drawingName)
    if !drawing.isEmpty {
      try drawing.encoded().write(to: file, options: .atomic)
    } else if FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: file)
    }
  }

  package func remove(_ id: UUID) throws {
    let folder = folder(of: id)
    if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: folder)
    }
    known = entries.filter { $0.id != id }
  }

  package func keep(_ limit: Int) {
    self.limit = limit
    prune()
  }

  private func prune() {
    let all = entries
    var kept = Array(all.prefix(limit))
    for entry in all.dropFirst(limit)
    where (try? FileManager.default.removeItem(at: folder(of: entry.id))) == nil {
      kept.append(entry)
    }
    known = kept
  }

  private func folder(of id: UUID) -> URL {
    root.appending(path: id.uuidString, directoryHint: .isDirectory)
  }
}
