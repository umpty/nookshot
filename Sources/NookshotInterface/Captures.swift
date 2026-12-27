package import AppKit
package import NookshotCore

/// The captures that are on the screen as a preview or in an editor, and what is done with them.
@MainActor
package final class Captures {
  /// A capture with its marks, and the bytes that are made ahead of time.
  @MainActor
  private final class Job {
    let capture: Capture
    let drawing: Drawing
    let clipboard: Task<Data, any Error>
    let file: Task<URL, any Error>
    /// Ends when the capture is in the history, or could not be put there.
    let stored: Task<Void, Never>
    private(set) var readyFile: URL?

    init(
      capture: Capture, drawing: Drawing, clipboard: Task<Data, any Error>,
      file: Task<URL, any Error>,
      stored: Task<Void, Never>
    ) {
      self.capture = capture
      self.drawing = drawing
      self.clipboard = clipboard
      self.file = file
      self.stored = stored
      Task { readyFile = try? await file.value }
    }
  }

  private let clipboard: any Clipboard
  private let store: PreferencesStore
  private let history: History
  private let previews: Previews
  private let files: URL
  private let present: (NSWindow) -> Void
  private var jobs: [UUID: Job] = [:]
  private var sessions: [UUID: Session] = [:]
  private var notKept: Set<UUID> = []
  private var isWarm = false
  package private(set) var editors: [UUID: EditorWindow] = [:]

  package var historyChanged: () -> Void = {}
  package var editorsChanged: () -> Void = {}
  package var complain: () -> Void = { NSSound.beep() }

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
    previews.act = { [weak self] id, action in self?.act(action, on: id) }
    previews.file = { [weak self] in self?.jobs[$0]?.readyFile }
    previews.closed = { [weak self] in self?.jobs[$0] = nil }
  }

  /// Does with a new capture what the preferences say.
  package func receive(_ capture: Capture, on display: CGDirectDisplayID) async throws {
    let after = store.current.afterCapture
    let stored = Task { [weak self] in
      guard let self else { return }
      do {
        try await history.add(capture)
        historyChanged()
      } catch {
        notKept.insert(capture.id)
      }
    }
    try await hold(capture, Drawing(), stored: stored, on: after.contains(.preview) ? display : nil)
    Task {
      await stored.value
      if notKept.remove(capture.id) != nil {
        previews.say("Not kept in Recent", on: capture.id, isProblem: true)
      }
    }
    if after.contains(.copy) { await copy(capture.id, closes: false) }
    if after.contains(.save) { await save(capture.id, closes: false) }
    if !after.contains(.preview) { jobs[capture.id] = nil }
  }

  /// Prepares the bytes, and shows a preview when there is a `display` for it.
  private func hold(
    _ capture: Capture, _ drawing: Drawing, stored: Task<Void, Never>,
    on display: CGDirectDisplayID?
  ) async throws {
    let preferences = store.current
    let folder = files.appending(path: capture.id.uuidString)
    let name = NamePattern(preferences.namePattern).name(capture.facts)
    let job = Job(
      capture: capture, drawing: drawing,
      clipboard: Task { try await Self.encode(capture.picture, drawing, .png, 1) },
      file: Task {
        try await Self.write(
          capture.picture, drawing, preferences.format, preferences.quality, name: name,
          into: folder)
      },
      stored: stored)
    jobs[capture.id] = job
    guard let display else { return }
    let thumbnail = try await Self.thumbnail(
      capture.picture, drawing, fitting: preferences.previewSize.limits.largest)
    previews.show(id: capture.id, thumbnail: thumbnail, on: display)
    warmUp()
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
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return try FolderWriter(folder: folder).write(data, name: name, type: format.rawValue)
  }

  @concurrent
  private static func thumbnail(_ picture: Bitmap, _ drawing: Drawing, fitting size: CGSize)
    async throws -> Bitmap
  {
    try (drawing.isEmpty ? picture : picture.drawn(drawing)).thumbnail(fitting: size, scale: 2)
  }

  // MARK: Previews

  private func act(_ action: CardAction, on id: UUID) {
    switch action {
    case .copy: Task { await copy(id, closes: true) }
    case .edit: edit(id)
    case .save: Task { await save(id, closes: true) }
    case .close: previews.close(id)
    case .delete: delete(id)
    }
  }

  private func copy(_ id: UUID, closes: Bool) async {
    guard let job = jobs[id] else { return }
    guard let data = try? await job.clipboard.value, clipboard.write(png: data) else {
      return previews.say("Not copied", on: id, isProblem: true)
    }
    await confirm("Copied", on: id, closes: closes)
  }

  private func save(_ id: UUID, closes: Bool) async {
    guard let job = jobs[id] else { return }
    let folder = store.current.folder
    do {
      let file = try await job.file.value
      try await Self.save(file, in: folder)
      await confirm("Saved", on: id, closes: closes)
    } catch {
      previews.say(Self.label(of: error, folder), on: id, isProblem: true)
    }
  }

  private static func label(of error: any Error, _ folder: URL) -> String {
    (error as? SaveProblem ?? .failed(folder.lastPathComponent)).label
  }

  @concurrent
  private static func save(_ file: URL, in folder: URL) async throws {
    let name = file.deletingPathExtension().lastPathComponent
    try FolderWriter(folder: folder).write(
      Data(contentsOf: file), name: name, type: file.pathExtension)
  }

  private func confirm(_ text: String, on id: UUID, closes: Bool) async {
    previews.say(text, on: id)
    guard closes else { return }
    try? await Task.sleep(for: .seconds(Theme.Duration.confirm))
    previews.close(id)
  }

  private func delete(_ id: UUID) {
    let job = jobs[id]
    previews.close(id)
    Task {
      await job?.stored.value
      try? await history.remove(id)
      historyChanged()
      _ = try? await job?.file.value
      removeFiles(of: id)
    }
  }

  private func removeFiles(of id: UUID) {
    try? FileManager.default.removeItem(at: files.appending(path: id.uuidString))
  }

  // MARK: Editors

  /// Opens the editor of a preview, which comes back when the picture went nowhere.
  private func edit(_ id: UUID) {
    guard let job = jobs[id], let display = previews.entries.first(where: { $0.id == id })?.display
    else { return }
    previews.close(id)
    open(
      job.capture, job.drawing, stored: job.stored, oldFile: job.file, from: display, returns: true)
  }

  /// Opens a capture of the history with its marks.
  package func open(_ entry: History.Entry, on display: CGDirectDisplayID) async {
    if let editor = editors[entry.id] { return present(editor.window) }
    if previews.entries.contains(where: { $0.id == entry.id }) { return edit(entry.id) }
    guard let picture = try? await history.picture(of: entry.id) else { return complain() }
    var capture = Capture(
      id: entry.id, date: entry.date, application: entry.application, picture: picture)
    do {
      let drawing = try await history.drawing(of: entry.id)
      guard editors[entry.id] == nil else { return }
      open(capture, drawing, stored: Task {}, oldFile: nil, from: display, returns: false)
    } catch {
      // What cannot be read stays as it is. The picture opens as a capture of its own.
      capture = Capture(date: entry.date, application: entry.application, picture: picture)
      let copy = capture
      let stored = Task { [weak self] in
        try? await self?.history.add(copy)
        self?.historyChanged()
      }
      open(capture, Drawing(), stored: stored, oldFile: nil, from: display, returns: false)
      editors[capture.id]?.say("Marks could not be read", isProblem: true)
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
    _ capture: Capture, _ drawing: Drawing, stored: Task<Void, Never>,
    oldFile: Task<URL, any Error>?,
    from display: CGDirectDisplayID, returns: Bool
  ) {
    let session = Session(isKept: store.current.historyLimit > 0, keeping: stored)
    let area = previews.usableArea(display)
    let editor = EditorWindow(
      title: NamePattern(store.current.namePattern).name(capture.facts), picture: capture.picture,
      drawing: drawing,
      tool: store.current.tool, styles: store.current.styles,
      room: CGSize(width: area.width * 0.94, height: area.height * 0.94 - Theme.Size.titleBar),
      actions: actions(for: capture, session, oldFile: oldFile, on: returns ? display : nil))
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
        isKept: { true },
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
    for capture: Capture, _ session: Session, oldFile: Task<URL, any Error>?,
    on display: CGDirectDisplayID?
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
      closed: { [weak self] drawing, isDelivered in
        guard let self else { return }
        editors[capture.id] = nil
        editorsChanged()
        if let display, !isDelivered {
          let stored = session.keeping
          Task { try? await self.hold(capture, drawing, stored: stored, on: display) }
        } else if !drawing.isEmpty, !session.hasFile {
          // The file that was made for the preview still shows everything.
          Task {
            _ = try? await oldFile?.value
            self.removeFiles(of: capture.id)
          }
        }
      },
      remember: { [weak self] tool, styles in
        self?.store.update {
          $0.tool = tool
          $0.styles = styles
        }
      })
  }

  /// Writes the marks next to the picture in the history, one state after the other.
  private func keep(_ drawing: Drawing, of id: UUID, _ session: Session) {
    let before = session.keeping
    session.keeping = Task {
      await before.value
      guard store.current.historyLimit > 0 else {
        session.isKept = false
        return
      }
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

  /// Returns when every mark that was drawn is on disk.
  package func settle() async {
    for session in sessions.values { await session.keeping.value }
  }
}
