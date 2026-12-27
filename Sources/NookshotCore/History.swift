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

/// The captures on disk, readable by this user only.
///
/// A capture is open until somebody copied, saved, dragged, closed or deleted it. An open one is never removed, also
/// when the history is off, so that it is there again after a crash or a restart.
package actor History {
  package struct Entry: Sendable, Codable, Identifiable, Equatable {
    package let id: UUID
    package let date: Date
    package let application: String?
    /// What is known about a recording. Nothing for a picture.
    package let film: FilmFacts?
    package var isOpen = false
    /// Whether its record or its file cannot be read.
    package var isDamaged = false

    package init(
      id: UUID, date: Date, application: String?, film: FilmFacts? = nil, isOpen: Bool = false
    ) {
      self.id = id
      self.date = date
      self.application = application
      self.film = film
      self.isOpen = isOpen
    }

    private enum CodingKeys: String, CodingKey { case id, date, application, film, isOpen }

    package init(from decoder: any Decoder) throws {
      let values = try decoder.container(keyedBy: CodingKeys.self)
      id = try values.decode(UUID.self, forKey: .id)
      date = try values.decode(Date.self, forKey: .date)
      application = try values.decodeIfPresent(String.self, forKey: .application)
      film = try values.decodeIfPresent(FilmFacts.self, forKey: .film)
      isOpen = try values.decodeIfPresent(Bool.self, forKey: .isOpen) ?? false
    }

    /// Whether a recording goes on, or was cut off.
    package var isUnfinished: Bool { film != nil && film?.duration == nil }
  }

  package struct Limit: Sendable, Equatable {
    package let count: Int
    /// Zero is no limit.
    package let bytes: Int64

    package init(count: Int, bytes: Int64 = 0) {
      self.count = count
      self.bytes = bytes
    }
  }

  struct Record: Codable {
    var version = 1
    let entry: Entry
  }

  static let version = 1
  private static let pictureName = "picture.png"
  private static let recordName = "capture.json"
  private static let drawingName = "drawing.json"
  /// What the name of a file ends with that is only useful when it is complete.
  package static let partSuffix = ".part"
  private static let ownerOnly = [FileAttributeKey.posixPermissions: 0o700]

  package nonisolated let root: URL
  private var limit: Limit
  private var known: [Entry]?
  private var held: Set<UUID> = []
  private var sizes: [UUID: Int64] = [:]
  private var isReady: Bool

  /// With `waits` nothing is removed until `begin` is called, because another copy of the application may still write.
  package init(root: URL, limit: Limit, waits: Bool = false) {
    self.root = root
    self.limit = limit
    isReady = !waits
  }

  /// Reads the folder again, now that nobody else writes to it.
  package func begin() {
    known = nil
    sizes = [:]
    isReady = true
    for entry in entries where entry.film != nil {
      let folder = folder(of: entry.id)
      let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
      for file in files where file.hasSuffix(Self.partSuffix) {
        try? FileManager.default.removeItem(at: folder.appending(path: file))
      }
    }
  }

  /// Newest first.
  package var entries: [Entry] {
    if let known { return known }
    let folders =
      (try? FileManager.default.contentsOfDirectory(
        at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
    let sorted = folders.compactMap(Self.entry).sorted { $0.date > $1.date }
    known = sorted
    return sorted
  }

  /// What is in `folder`. One that is ours but cannot be read is damaged, and all others are none of our business.
  private static func entry(in folder: URL) -> Entry? {
    guard let id = UUID(uuidString: folder.lastPathComponent) else { return nil }
    if let data = try? Data(contentsOf: folder.appending(path: recordName)),
      let record = try? JSONDecoder().decode(Record.self, from: data),
      record.version == version, record.entry.id == id
    {
      return record.entry
    }
    let changed = try? folder.resourceValues(forKeys: [.contentModificationDateKey])
    var entry = Entry(
      id: id, date: changed?.contentModificationDate ?? .distantPast, application: nil)
    entry.isDamaged = true
    return entry
  }

  package nonisolated func folder(of id: UUID) -> URL {
    root.appending(path: id.uuidString, directoryHint: .isDirectory)
  }

  func prepareFolder(of id: UUID) throws {
    try FileManager.default.createDirectory(
      at: folder(of: id), withIntermediateDirectories: true, attributes: Self.ownerOnly)
    // A copy of what was on the screen does not belong into a backup that is kept for years.
    var root = root
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? root.setResourceValues(values)
  }

  func write(_ entry: Entry) throws {
    try JSONEncoder().encode(Record(entry: entry)).write(
      to: folder(of: entry.id).appending(path: Self.recordName), options: .atomic)
  }

  /// Puts `entry` in the place of the one with the same number, or at the start.
  func know(_ entry: Entry) {
    let all = entries
    known =
      all.contains { $0.id == entry.id }
      ? all.map { $0.id == entry.id ? entry : $0 } : [entry] + all
    sizes[entry.id] = nil
  }

  // MARK: Pictures

  /// Keeps an open capture. `png` is its picture.
  package func add(_ entry: Entry, png: Data) throws {
    // The list has to be read before the folder is there, or it would be in it twice.
    _ = entries
    do {
      try prepareFolder(of: entry.id)
      try png.write(to: pictureFile(of: entry.id))
      try write(entry)
    } catch {
      try? FileManager.default.removeItem(at: folder(of: entry.id))
      throw error
    }
    know(entry)
    prune()
  }

  package nonisolated func pictureFile(of id: UUID) -> URL {
    folder(of: id).appending(path: Self.pictureName)
  }

  package func picture(of id: UUID) throws -> Bitmap {
    try Bitmap.decoded(Data(contentsOf: pictureFile(of: id)))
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

  // MARK: What stays

  /// Somebody took care of the capture. From now on it is only there as long as the history has room for it.
  package func close(_ id: UUID) {
    guard var entry = entries.first(where: { $0.id == id }), entry.isOpen else { return }
    entry.isOpen = false
    know(entry)
    try? write(entry)
    prune()
  }

  /// Keeps an entry over the limit, because it is in a window.
  package func hold(_ id: UUID) { held.insert(id) }

  package func release(_ id: UUID) {
    held.remove(id)
    prune()
  }

  /// Notes that an entry cannot be read, which was only seen when somebody opened it.
  package func markDamaged(_ id: UUID) {
    guard var entry = entries.first(where: { $0.id == id }) else { return }
    entry.isDamaged = true
    know(entry)
  }

  package func remove(_ id: UUID) throws {
    let folder = folder(of: id)
    if FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: folder)
    }
    held.remove(id)
    sizes[id] = nil
    known = entries.filter { $0.id != id }
  }

  package func keep(_ limit: Limit) {
    self.limit = limit
    prune()
  }

  /// How many bytes an entry takes.
  package func size(of id: UUID) -> Int64 {
    if let size = sizes[id] { return size }
    let key = URLResourceKey.totalFileAllocatedSizeKey
    let files =
      (try? FileManager.default.contentsOfDirectory(
        at: folder(of: id), includingPropertiesForKeys: [key])) ?? []
    let size = files.reduce(Int64(0)) { sum, file in
      sum + Int64((try? file.resourceValues(forKeys: [key]))?.totalFileAllocatedSize ?? 0)
    }
    sizes[id] = size
    return size
  }

  /// Removes the oldest entries that are over the limit. What is open, in use, unfinished or damaged stays.
  func prune() {
    guard isReady else { return }
    var count = 0
    var bytes: Int64 = 0
    var kept: [Entry] = []
    for entry in entries {
      count += 1
      if limit.bytes > 0 { bytes += size(of: entry.id) }
      let isOver = count > limit.count || (limit.bytes > 0 && bytes > limit.bytes)
      let isNeeded =
        entry.isOpen || entry.isUnfinished || entry.isDamaged || held.contains(entry.id)
      if isOver, !isNeeded,
        (try? FileManager.default.removeItem(at: folder(of: entry.id))) != nil
      {
        bytes -= sizes.removeValue(forKey: entry.id) ?? 0
        count -= 1
      } else {
        kept.append(entry)
      }
    }
    known = kept
  }
}
