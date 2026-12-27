package import AppKit
package import NookshotCore
package import NookshotFilm

/// The recordings that are on the screen as a preview or in a window, and what is done with them.
@MainActor
package final class Films: PreviewOwner {
  /// A longer GIF is only made when somebody wants it.
  private static let longestEarlyGif = 30.0

  private let clipboard: any Clipboard
  private let store: PreferencesStore
  private let history: History
  private let previews: Previews
  private let files: URL
  private let present: (NSWindow) -> Void
  private let work = PendingWork()
  private var reels: [UUID: Reel] = [:]
  private var problems: [UUID: String] = [:]
  private var keeping: Task<Void, Never>?
  private var isWarm = false
  package private(set) var windows: [UUID: FilmWindow] = [:]

  package var historyChanged: () -> Void = {}
  package var windowsChanged: () -> Void = {}
  /// Asks what to do with a recording that cannot be read.
  package var askAboutDamage: () async -> Bool = { false }

  /// `files` holds what is copied and dragged out. `present` puts a window on the screen.
  package init(
    clipboard: any Clipboard, store: PreferencesStore, history: History, previews: Previews,
    files: URL, present: @escaping (NSWindow) -> Void
  ) {
    self.clipboard = clipboard
    self.store = store
    self.history = history
    self.previews = previews
    self.files = files
    self.present = present
  }

  /// What a preview says from the start.
  package struct Message: Sendable {
    let text: String
    let isProblem: Bool

    package init(_ text: String, isProblem: Bool) {
      self.text = text
      self.isProblem = isProblem
    }
  }

  /// Does with a new recording what the preferences say. It is only let go when that worked.
  package func receive(
    _ entry: History.Entry, _ film: Film, on display: CGDirectDisplayID, saying message: Message?
  ) async {
    let after = store.current.afterCapture
    let id = entry.id
    let reel = await reel(entry, film)
    historyChanged()
    let isShown = after.contains(.preview) || message != nil
    if isShown { await show(reel, on: display) }
    if let message { previews.say(message.text, on: id, isProblem: message.isProblem) }
    var isDone = true
    if after.contains(.copy) { isDone = await copy(id, closes: false) }
    if after.contains(.save) { isDone = await save(id, closes: false) && isDone }
    guard !isShown else { return }
    let isKept = store.current.historyLimit > 0
    if isDone, !after.isEmpty || isKept { return release(id) }
    let problem = problems[id]
    await show(reel, on: display)
    if let problem { previews.say(problem, on: id, isProblem: true) }
  }

  /// Shows a recording again that was in a preview when the application ended.
  package func restore(_ entry: History.Entry, on display: CGDirectDisplayID) async {
    guard reels[entry.id] == nil else { return }
    guard let film = try? await Film(history.filmFile(of: entry.id)) else {
      return await history.markDamaged(entry.id)
    }
    await show(reel(entry, film), on: display)
  }

  private func reel(_ entry: History.Entry, _ film: Film) async -> Reel {
    let choice = await history.choice(
      for: entry, duration: film.duration, usual: store.current.film)
    let reel = Reel(entry, film, choice: choice, history: history, files: files)
    reels[entry.id] = reel
    return reel
  }

  private func show(_ reel: Reel, on display: CGDirectDisplayID) async {
    let size = store.current.previewSize.card
    let id = reel.entry.id
    // Without a picture there is still a preview, because the recording would be out of sight.
    guard
      let card = await Self.card(reel.film, at: reel.choice.range.start, size)
        ?? (try? Bitmap.blank(size: size).asCard(size))
    else { return }
    previews.show(
      id: id, picture: card, duration: reel.choice.range.length, on: display, owner: self)
    if reel.choice.format == .mp4 || reel.choice.range.length <= Self.longestEarlyGif {
      work.start { [weak self] in
        guard let self else { return }
        _ = try? await reel.file(store.current)
        if windows[id] == nil { await reel.settle() }
      }
    }
    warmUp(reel)
  }

  @concurrent
  private static func card(_ film: Film, at time: Double, _ size: CGSize) async -> Bitmap? {
    guard let picture = try? await film.picture(at: time) else { return nil }
    return try? Bitmap(image: picture, scale: 2).asCard(size)
  }

  /// Loads what every window needs, so that the first one opens as fast as the next.
  private func warmUp(_ reel: Reel) {
    guard !isWarm else { return }
    isWarm = true
    Task(priority: .utility) {
      try? await Task.sleep(for: .seconds(Theme.Duration.confirm))
      guard windows.isEmpty else { return }
      let nothing = FilmWindow.Actions(
        copy: { false }, save: { nil }, file: { nil }, keep: { _ in }, delete: {},
        closed: { _ in })
      let window = FilmWindow(title: "", reel: reel, room: .zero, actions: nothing)
      window.window.layoutIfNeeded()
      window.end()
    }
  }

  /// Somebody took care of the recording.
  private func release(_ id: UUID) {
    problems[id] = nil
    guard let reel = reels.removeValue(forKey: id) else { return }
    reel.stop()
    work.start { [weak self] in
      await reel.stopped()
      await reel.settle()
      await self?.history.close(id)
      await self?.history.release(id)
      reel.removeFiles()
      self?.historyChanged()
    }
  }

  // MARK: Previews

  package func act(_ action: CardAction, on id: UUID) {
    switch action {
    case .copy: Task { await copy(id, closes: true) }
    case .edit: edit(id)
    case .save: Task { await save(id, closes: true) }
    case .close: previews.close(id)
    case .delete: delete(id)
    }
  }

  package func file(of id: UUID) -> URL? {
    guard let reel = reels[id] else { return nil }
    if let file = reel.readyFile(store.current) { return file }
    Task { _ = try? await prepare(reel) }
    return nil
  }

  package func fileWasTaken(of id: UUID) { reels[id]?.isTaken = true }

  package func previewClosed(_ id: UUID) { release(id) }

  /// Makes the file, and shows how far it is.
  private func prepare(_ reel: Reel) async throws -> URL {
    let id = reel.entry.id
    reel.progress = { [weak self] in
      self?.previews.say("Preparing \(Int($0 * 100)) %", on: id)
    }
    defer { reel.progress = { _ in } }
    let file = try await reel.file(store.current)
    previews.clearMessage(on: id)
    return file
  }

  @discardableResult
  private func copy(_ id: UUID, closes: Bool) async -> Bool {
    guard let reel = reels[id] else { return false }
    do {
      let file = try await prepare(reel)
      guard clipboard.write(file: file) else { throw FilmProblem.failed }
      reel.isTaken = true
      await confirm("Copied", on: id, closes: closes)
      return true
    } catch {
      say(Self.label(of: error) ?? "Not copied", on: id)
      return false
    }
  }

  @discardableResult
  private func save(_ id: UUID, closes: Bool) async -> Bool {
    guard let reel = reels[id] else { return false }
    let folder = store.current.folder
    do {
      try await Self.save(try await prepare(reel), in: folder)
      await confirm("Saved", on: id, closes: closes)
      return true
    } catch {
      say(Self.label(of: error, folder), on: id)
      return false
    }
  }

  private func say(_ problem: String, on id: UUID) {
    problems[id] = problem
    previews.say(problem, on: id, isProblem: true)
  }

  private static func label(of error: any Error) -> String? {
    switch error {
    case FilmProblem.diskFull, CocoaError.fileWriteOutOfSpace: SaveProblem.diskFull.label
    case let problem as SaveProblem: problem.label
    default: nil
    }
  }

  private static func label(of error: any Error, _ folder: URL) -> String {
    label(of: error) ?? SaveProblem.failed(folder.lastPathComponent).label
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

  /// Removes a recording for good, wherever it is on the screen.
  package func delete(_ id: UUID) {
    let reel = reels.removeValue(forKey: id)
    reel?.stop()
    previews.close(id, tellsOwner: false)
    windows[id]?.window.close()
    let before = keeping
    work.start { [weak self] in
      guard let self else { return }
      await reel?.stopped()
      await before?.value
      try? await history.remove(id)
      try? FileManager.default.removeItem(at: files.appending(path: id.uuidString))
      historyChanged()
    }
  }

  // MARK: Windows

  /// Opens the window of a preview, which comes back when the recording went nowhere.
  private func edit(_ id: UUID) {
    guard let reel = reels[id],
      let display = previews.entries.first(where: { $0.id == id })?.display
    else { return }
    open(reel, from: display, returns: true)
    previews.close(id, tellsOwner: false)
  }

  /// Opens a recording of the history.
  package func open(_ entry: History.Entry, on display: CGDirectDisplayID) async {
    if let window = windows[entry.id] { return present(window.window) }
    if reels[entry.id] != nil { return edit(entry.id) }
    await work.settle()
    await history.hold(entry.id)
    guard let film = try? await Film(history.filmFile(of: entry.id)) else {
      await history.release(entry.id)
      await history.markDamaged(entry.id)
      historyChanged()
      if await askAboutDamage() { delete(entry.id) }
      return
    }
    guard reels[entry.id] == nil else { return }
    await open(reel(entry, film), from: display, returns: false)
  }

  private func open(_ reel: Reel, from display: CGDirectDisplayID, returns: Bool) {
    let id = reel.entry.id
    let area = previews.usableArea(display)
    let window = FilmWindow(
      title: reel.name(store.current), reel: reel,
      room: CGSize(width: area.width * 0.94, height: area.height * 0.94 - Theme.Size.titleBar),
      actions: actions(for: reel, on: returns ? display : nil))
    window.window.setFrameOrigin(
      CGPoint(
        x: (area.midX - window.window.frame.width / 2).rounded(),
        y: (area.midY - window.window.frame.height / 2).rounded()))
    windows[id] = window
    present(window.window)
    windowsChanged()
  }

  private func actions(for reel: Reel, on display: CGDirectDisplayID?) -> FilmWindow.Actions {
    let id = reel.entry.id
    return FilmWindow.Actions(
      copy: { [weak self] in
        guard let self, let file = try? await reel.file(store.current),
          clipboard.write(file: file)
        else { return false }
        reel.isTaken = true
        return true
      },
      save: { [weak self] in
        guard let self else { return "Not saved" }
        let folder = store.current.folder
        do {
          try await Self.save(try await reel.file(store.current), in: folder)
          return nil
        } catch {
          return Self.label(of: error, folder)
        }
      },
      file: { [weak self] in
        guard let self else { return nil }
        reel.isTaken = true
        return try? await reel.file(store.current)
      },
      keep: { [weak self] choice in
        guard let self else { return }
        let before = keeping
        keeping = Task { [history] in
          await before?.value
          try? await history.set(choice, for: id)
        }
      },
      delete: { [weak self] in self?.delete(id) },
      closed: { [weak self] isDelivered in
        guard let self else { return }
        windows[id] = nil
        windowsChanged()
        guard reels[id] === reel else { return }
        if let display, !isDelivered {
          work.start { [weak self] in await self?.show(reel, on: display) }
        } else {
          release(id)
        }
      })
  }

  /// Returns when everything that was chosen is on disk.
  package func settle() async {
    // What was only made ahead of time is made again when it is wanted.
    for reel in reels.values { reel.stop() }
    await keeping?.value
    await work.settle()
  }
}
