package import AppKit
package import NookshotCore

/// The captures that are on the screen as a preview or in an editor, and what is done with them.
@MainActor
package final class Captures: PreviewOwner {
  /// A capture with its marks. The picture is only held until it is on disk.
  @MainActor
  private final class Job {
    let entry: History.Entry
    let drawing: Drawing
    var picture: Bitmap?
    /// The size of the picture, once it is known.
    var pixels: CGSize?
    /// The bytes for the clipboard, as long as they are not on disk.
    var png: Task<Data, any Error>?
    var file: Task<URL, any Error>?
    var readyFile: URL?
    /// Whether another program may still read the file.
    var isTaken = false
    /// What went wrong last.
    var problem: String?
    /// Whether there are marks that cannot be read. They may hide something, so the picture does not leave without them.
    var lostMarks = false
    /// Ends when the capture is in the history, or could not be put there.
    var stored: Task<Bool, Never>

    init(
      _ entry: History.Entry, _ drawing: Drawing, picture: Bitmap?, stored: Task<Bool, Never>
    ) {
      self.entry = entry
      self.drawing = drawing
      self.picture = picture
      pixels = picture?.pixels
      self.stored = stored
    }
  }

  private let clipboard: any Clipboard
  private let store: PreferencesStore
  private let history: History
  private let previews: Previews
  private let files: URL
  private let present: (NSWindow) -> Void
  private let work = PendingWork()
  private var jobs: [UUID: Job] = [:]
  private var sessions: [UUID: Session] = [:]
  private var isWarm = false
  package private(set) var editors: [UUID: EditorWindow] = [:]
  private static let lostMarks = "Marks could not be read"

  package var historyChanged: () -> Void = {}
  package var editorsChanged: () -> Void = {}
  /// Asks what to do with a capture that cannot be read.
  package var askAboutDamage: () async -> Bool = { false }

  /// `files` holds what is dragged out. `present` puts a window on the screen.
  package init(
    clipboard: any Clipboard, store: PreferencesStore, history: History, previews: Previews,
    files: URL,
    present: @escaping (NSWindow) -> Void
  ) {
    self.clipboard = clipboard
    self.store = store
    self.history = history
    self.previews = previews
    self.files = files
    self.present = present
  }

  /// Does with a new capture what the preferences say. It is only let go when that worked.
  package func receive(_ capture: Capture, on display: CGDirectDisplayID) async throws {
    let after = store.current.afterCapture
    let id = capture.id
    let entry = History.Entry(
      id: id, date: capture.date, application: capture.application, isOpen: true)
    let png = Task { try await Self.encode(capture.picture, Drawing(), .png, 1) }
    let stored = Task { [history] in
      guard let data = try? await png.value else { return false }
      return (try? await history.add(entry, png: data)) != nil
    }
    let job = Job(entry, Drawing(), picture: capture.picture, stored: stored)
    job.png = png
    jobs[id] = job
    work.start { [weak self] in await self?.finishStoring(job) }
    if after.contains(.preview) { try await show(job, on: display) }
    var isDone = false
    if after.contains(.copy) { isDone = await copy(id, closes: false) }
    if after.contains(.save) {
      let isSaved = await save(id, closes: false)
      isDone = isSaved && (isDone || !after.contains(.copy))
    }
    guard !after.contains(.preview) else { return }
    let isKept = await stored.value && store.current.historyLimit > 0
    if isDone || (after.isEmpty && isKept) {
      release(id)
    } else {
      try await showProblem(job, display)
    }
  }

  /// Shows a capture that would be lost without it, with what went wrong.
  private func showProblem(_ job: Job, _ display: CGDirectDisplayID) async throws {
    let problem = job.problem
    try await show(job, on: display)
    if let problem { previews.say(problem, on: job.entry.id, isProblem: true) }
  }

  private func finishStoring(_ job: Job) async {
    if await job.stored.value {
      job.picture = nil
      job.png = nil
      historyChanged()
    } else {
      previews.say("Not kept in Recent", on: job.entry.id, isProblem: true)
    }
  }

  /// Shows a capture again that was in a preview when the application ended.
  package func restore(_ entry: History.Entry, on display: CGDirectDisplayID) async {
    guard jobs[entry.id] == nil, editors[entry.id] == nil else { return }
    let drawing = try? await history.drawing(of: entry.id)
    let job = Job(entry, drawing ?? Drawing(), picture: nil, stored: Task { true })
    job.lostMarks = drawing == nil
    do { try await show(job, on: display) } catch { return await history.markDamaged(entry.id) }
    if job.lostMarks { say(Self.lostMarks, on: job) }
  }

  private func show(_ job: Job, on display: CGDirectDisplayID) async throws {
    let id = job.entry.id
    jobs[id] = job
    let card = try await Self.card(
      picture(of: job), job.drawing, store.current.previewSize.card)
    previews.show(id: id, picture: card, on: display, owner: self)
    prepareFile(job)
    warmUp()
  }

  private func picture(of job: Job) async throws -> Bitmap {
    if let picture = job.picture { return picture }
    let picture = try await history.picture(of: job.entry.id)
    job.pixels = picture.pixels
    return picture
  }

  /// Makes the file ahead of time, so that a drag can start at once.
  private func prepareFile(_ job: Job) {
    guard job.file == nil, !job.lostMarks else { return }
    let preferences = store.current
    let folder = files.appending(path: job.entry.id.uuidString)
    let source = history.pictureFile(of: job.entry.id)
    let task = Task {
      func name(_ pixels: CGSize) -> String {
        NamePattern(preferences.namePattern).name(
          .init(date: job.entry.date, application: job.entry.application, pixels: pixels))
      }
      if await job.stored.value, job.drawing.isEmpty, preferences.format == .png,
        let pixels = job.pixels
      {
        return try await Self.share(source, name: name(pixels), into: folder)
      }
      let picture = try await picture(of: job)
      return try await Self.write(
        picture, job.drawing, preferences.format, preferences.quality, name: name(picture.pixels),
        into: folder)
    }
    job.file = task
    Task { job.readyFile = try? await task.value }
  }

  // MARK: Pictures

  @concurrent
  private static func encode(
    _ picture: Bitmap, _ drawing: Drawing, _ format: BitmapFormat, _ quality: Double
  ) async throws -> Data {
    try (drawing.isEmpty ? picture : picture.drawn(drawing)).encoded(as: format, quality: quality)
  }

  /// The only file in `folder` afterwards, so that no earlier state stays behind.
  @concurrent
  private static func write(
    _ picture: Bitmap, _ drawing: Drawing, _ format: BitmapFormat, _ quality: Double, name: String,
    into folder: URL
  ) async throws -> URL {
    let data = try await encode(picture, drawing, format, quality)
    try clear(folder)
    return try FolderWriter(folder: folder).write(data, name: name, type: format.rawValue)
  }

  /// The same with a file that is there already. The file system shares its bytes.
  @concurrent
  private static func share(_ source: URL, name: String, into folder: URL) async throws -> URL {
    try clear(folder)
    return try FolderWriter(folder: folder).copy(source, name: name)
  }

  nonisolated private static func clear(_ folder: URL) throws {
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  @concurrent
  private static func card(_ picture: Bitmap, _ drawing: Drawing, _ size: CGSize) async throws
    -> Bitmap
  { try (drawing.isEmpty ? picture : picture.drawn(drawing)).asCard(size) }

  // MARK: Previews

  package func file(of id: UUID) -> URL? { jobs[id]?.readyFile }

  package func fileWasTaken(of id: UUID) { jobs[id]?.isTaken = true }

  package func previewClosed(_ id: UUID) { release(id) }

  /// Somebody took care of the capture.
  private func release(_ id: UUID) {
    guard let job = jobs.removeValue(forKey: id) else { return }
    work.start { [weak self] in
      _ = await job.stored.value
      await self?.history.close(id)
      self?.historyChanged()
      _ = try? await job.file?.value
      if !job.isTaken { self?.removeFiles(of: id) }
    }
  }

  package func act(_ action: CardAction, on id: UUID) {
    switch action {
    case .copy: Task { await copy(id, closes: true) }
    case .edit: Task { await edit(id) }
    case .save: Task { await save(id, closes: true) }
    case .close: previews.close(id)
    case .delete: delete(id)
    }
  }

  private func pngData(of job: Job) async throws -> Data {
    guard job.drawing.isEmpty else {
      return try await Self.encode(picture(of: job), job.drawing, .png, 1)
    }
    if let png = job.png { return try await png.value }
    if let picture = job.picture { return try await Self.encode(picture, Drawing(), .png, 1) }
    return try await Self.read(history.pictureFile(of: job.entry.id))
  }

  @concurrent
  private static func read(_ file: URL) async throws -> Data { try Data(contentsOf: file) }

  @discardableResult
  private func copy(_ id: UUID, closes: Bool) async -> Bool {
    guard let job = jobs[id] else { return false }
    guard !job.lostMarks else {
      say(Self.lostMarks, on: job)
      return false
    }
    guard let data = try? await pngData(of: job), clipboard.write(png: data) else {
      say("Not copied", on: job)
      return false
    }
    await confirm("Copied", on: id, closes: closes)
    return true
  }

  @discardableResult
  private func save(_ id: UUID, closes: Bool) async -> Bool {
    guard let job = jobs[id] else { return false }
    guard !job.lostMarks else {
      say(Self.lostMarks, on: job)
      return false
    }
    let folder = store.current.folder
    prepareFile(job)
    do {
      guard let file = try await job.file?.value else { return false }
      try await Self.save(file, in: folder)
      await confirm("Saved", on: id, closes: closes)
      return true
    } catch {
      // The next attempt starts from the beginning, because the disk may have room by then.
      if job.readyFile == nil { job.file = nil }
      say(Self.label(of: error, folder), on: job)
      return false
    }
  }

  private func say(_ problem: String, on job: Job) {
    job.problem = problem
    previews.say(problem, on: job.entry.id, isProblem: true)
  }

  private static func label(of error: any Error, _ folder: URL) -> String {
    (error as? SaveProblem ?? .failed(folder.lastPathComponent)).label
  }

  @concurrent
  private static func save(_ file: URL, in folder: URL) async throws {
    try FolderWriter(folder: folder).copy(
      file, name: file.deletingPathExtension().lastPathComponent)
  }

  private func confirm(_ text: String, on id: UUID, closes: Bool) async {
    previews.say(text, on: id)
    guard closes else { return }
    try? await Task.sleep(for: .seconds(Theme.Duration.confirm))
    previews.close(id)
  }

  /// Removes a capture for good, wherever it is on the screen.
  package func delete(_ id: UUID) {
    let job = jobs.removeValue(forKey: id)
    let session = sessions.removeValue(forKey: id)
    previews.close(id, tellsOwner: false)
    editors[id]?.discard()
    work.start { [weak self] in
      _ = await job?.stored.value
      await session?.keeping.value
      try? await self?.history.remove(id)
      self?.historyChanged()
      _ = try? await job?.file?.value
      self?.removeFiles(of: id)
    }
  }

  private func removeFiles(of id: UUID) {
    try? FileManager.default.removeItem(at: files.appending(path: id.uuidString))
  }

  // MARK: Editors

  /// Opens the editor of a preview, which comes back when the picture went nowhere.
  private func edit(_ id: UUID) async {
    guard let job = jobs[id], let display = previews.entries.first(where: { $0.id == id })?.display,
      let picture = try? await picture(of: job), jobs[id] === job
    else { return }
    jobs[id] = nil
    previews.close(id, tellsOwner: false)
    // The marks stay as they are. The picture opens as a capture of its own, which says so.
    if job.lostMarks {
      await history.close(id)
      return await open(job.entry, on: display)
    }
    open(job.entry, picture, job.drawing, job: job, from: display, returns: true)
  }

  /// Opens a capture of the history with its marks.
  package func open(_ entry: History.Entry, on display: CGDirectDisplayID) async {
    if let editor = editors[entry.id] { return present(editor.window) }
    if jobs[entry.id] != nil { return await edit(entry.id) }
    await work.settle()
    await history.hold(entry.id)
    guard let picture = try? await history.picture(of: entry.id) else {
      await history.release(entry.id)
      await history.markDamaged(entry.id)
      historyChanged()
      if await askAboutDamage() { delete(entry.id) }
      return
    }
    guard editors[entry.id] == nil else { return }
    do {
      let drawing = try await history.drawing(of: entry.id)
      open(entry, picture, drawing, job: nil, from: display, returns: false)
    } catch {
      // What cannot be read stays as it is. The picture opens as a capture of its own.
      await history.release(entry.id)
      let copy = History.Entry(
        id: UUID(), date: entry.date, application: entry.application, isOpen: true)
      let png = Task { try await Self.encode(picture, Drawing(), .png, 1) }
      let stored = Task { [history] in
        guard let data = try? await png.value else { return false }
        return (try? await history.add(copy, png: data)) != nil
      }
      let job = Job(copy, Drawing(), picture: picture, stored: stored)
      work.start { [weak self] in await self?.finishStoring(job) }
      open(copy, picture, Drawing(), job: job, from: display, returns: false)
      editors[copy.id]?.say(Self.lostMarks, isProblem: true)
    }
  }

  /// What an editor needs to remember between its actions.
  @MainActor
  private final class Session {
    var isKept: Bool
    var keeping: Task<Void, Never>
    var hasFile = false

    init(isKept: Bool, keeping: Task<Void, Never>) {
      self.isKept = isKept
      self.keeping = keeping
    }
  }

  private func open(
    _ entry: History.Entry, _ picture: Bitmap, _ drawing: Drawing, job: Job?,
    from display: CGDirectDisplayID, returns: Bool
  ) {
    let capture = Capture(
      id: entry.id, date: entry.date, application: entry.application, picture: picture)
    let session = Session(
      isKept: store.current.historyLimit > 0 || returns,
      keeping: Task { _ = await job?.stored.value })
    let area = previews.usableArea(display)
    let editor = EditorWindow(
      title: NamePattern(store.current.namePattern).name(capture.facts), picture: capture.picture,
      drawing: drawing,
      tool: store.current.tool, styles: store.current.styles,
      room: CGSize(width: area.width * 0.94, height: area.height * 0.94 - Theme.Size.titleBar),
      actions: actions(for: capture, session, job: job, on: returns ? display : nil))
    editor.window.setFrameOrigin(origin(of: editor.window.frame.size, in: area))
    editors[capture.id] = editor
    sessions[capture.id] = session
    present(editor.window)
    editorsChanged()
  }

  /// Loads what every editor needs, so that the first one opens as fast as the next.
  private func warmUp() {
    guard !isWarm else { return }
    isWarm = true
    Task(priority: .utility) {
      try? await Task.sleep(for: .seconds(Theme.Duration.confirm))
      guard editors.isEmpty, let picture = try? Bitmap.blank(size: CGSize(width: 8, height: 8))
      else { return }
      let nothing = EditorWindow.Actions(
        copy: { _ in false }, save: { _ in nil }, file: { _ in nil }, keep: { _ in },
        isKept: { true }, delete: {},
        closed: { _, _ in }, remember: { _, _ in })
      let editor = EditorWindow(
        title: "", picture: picture, drawing: Drawing(), tool: .select, styles: [:], room: .zero,
        actions: nothing)
      editor.window.layoutIfNeeded()
    }
  }

  /// The middle of `area`, a little further for each editor that is open.
  private func origin(of size: CGSize, in area: CGRect) -> CGPoint {
    let step = CGFloat(editors.count % 8) * Theme.Space.wide
    return CGPoint(
      x: (area.midX - size.width / 2 + step).rounded(),
      y: (area.midY - size.height / 2 - step).rounded())
  }

  private func actions(
    for capture: Capture, _ session: Session, job: Job?, on display: CGDirectDisplayID?
  ) -> EditorWindow.Actions {
    EditorWindow.Actions(
      copy: { [weak self] drawing in
        guard let data = try? await Self.encode(capture.picture, drawing, .png, 1) else {
          return false
        }
        return self?.clipboard.write(png: data) ?? false
      },
      save: { [weak self] drawing in
        guard let self else { return "Not saved" }
        return await save(capture, drawing)
      },
      file: { [weak self] drawing in
        session.hasFile = true
        return await self?.file(capture, drawing)
      },
      keep: { [weak self] in self?.keep($0, of: capture.id, session) },
      isKept: { session.isKept },
      delete: { [weak self] in self?.delete(capture.id) },
      closed: { [weak self] drawing, isDelivered in
        self?.closed(capture, drawing, session, job, on: isDelivered ? nil : display)
      },
      remember: { [weak self] tool, styles in
        self?.store.update {
          $0.tool = tool
          $0.styles = styles
        }
      })
  }

  /// Without a `display` the capture is done with. Otherwise its preview comes back.
  private func closed(
    _ capture: Capture, _ drawing: Drawing, _ session: Session, _ old: Job?,
    on display: CGDirectDisplayID?
  ) {
    let id = capture.id
    editors[id] = nil
    editorsChanged()
    guard sessions[id] === session else { return }
    let entry = History.Entry(
      id: id, date: capture.date, application: capture.application, isOpen: true)
    work.start { [weak self] in
      guard let self else { return }
      await session.keeping.value
      // The file that was made before the editing still shows everything.
      _ = try? await old?.file?.value
      let isTaken = session.hasFile || old?.isTaken == true
      let isStored = await old?.stored.value ?? true
      if let display {
        if !isTaken { removeFiles(of: id) }
        let job = Job(entry, drawing, picture: capture.picture, stored: Task { isStored })
        if isStored { job.picture = nil }
        job.isTaken = isTaken
        try? await show(job, on: display)
      } else {
        await history.close(id)
        await history.release(id)
        if !isTaken { removeFiles(of: id) }
        historyChanged()
      }
      if sessions[id] === session { sessions[id] = nil }
    }
  }

  /// Writes the marks next to the picture in the history, one state after the other.
  private func keep(_ drawing: Drawing, of id: UUID, _ session: Session) {
    let before = session.keeping
    session.keeping = Task {
      await before.value
      do {
        try await history.set(drawing, for: id)
        session.isKept = true
      } catch {
        session.isKept = false
        editors[id]?.say("Not kept in Recent", isProblem: true)
      }
    }
  }

  private func save(_ capture: Capture, _ drawing: Drawing) async -> String? {
    let preferences = store.current
    do {
      let data = try await Self.encode(
        capture.picture, drawing, preferences.format, preferences.quality)
      let name = NamePattern(preferences.namePattern).name(capture.facts)
      try await Self.save(
        data, name: name, type: preferences.format.rawValue, in: preferences.folder)
      return nil
    } catch {
      return Self.label(of: error, preferences.folder)
    }
  }

  @concurrent
  private static func save(_ data: Data, name: String, type: String, in folder: URL) async throws {
    try FolderWriter(folder: folder).write(data, name: name, type: type)
  }

  private func file(_ capture: Capture, _ drawing: Drawing) async -> URL? {
    let preferences = store.current
    return try? await Self.write(
      capture.picture, drawing, preferences.format, preferences.quality,
      name: NamePattern(preferences.namePattern).name(capture.facts),
      into: files.appending(path: capture.id.uuidString))
  }

  /// Whether the application may end. Otherwise the editor that would lose something asks.
  package func mayEnd() -> Bool {
    for editor in editors.values where !editor.windowShouldClose(editor.window) {
      present(editor.window)
      return false
    }
    return true
  }

  /// Returns when every capture and every mark is on disk.
  package func settle() async {
    for session in sessions.values { await session.keeping.value }
    for job in jobs.values { _ = await job.stored.value }
    await work.settle()
  }
}
