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
  private var reels: [UUID: Reel] = [:]
  private var keeping: Task<Void, Never>?
  private var releasing: Task<Void, Never>?
  private var isWarm = false
  package private(set) var windows: [UUID: FilmWindow] = [:]

  package var historyChanged: () -> Void = {}
  package var windowsChanged: () -> Void = {}
  package var complain: () -> Void = { NSSound.beep() }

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

  /// Does with a new recording what the preferences say. One that has something to say is always shown.
  package func receive(
    _ entry: History.Entry, _ film: Film, on display: CGDirectDisplayID, saying message: Message?
  ) async {
    let after = store.current.afterCapture
    let id = entry.id
    let range = await history.range(of: id, duration: film.duration)
    let reel = Reel(entry, film, range: range, folder: files)
    reels[id] = reel
    historyChanged()
    let isShown = after.contains(.preview) || message != nil
    if isShown { await show(reel, on: display) }
    if let message { previews.say(message.text, on: id, isProblem: message.isProblem) }
    if after.contains(.copy) { await copy(id, closes: false) }
    if after.contains(.save) { await save(id, closes: false) }
    if !isShown { release(id) }
  }

  private func show(_ reel: Reel, on display: CGDirectDisplayID) async {
    let limit = store.current.previewSize.limits.largest
    let size = CGSize(width: limit.width * 2, height: limit.height * 2)
    guard let picture = try? await reel.film.picture(at: reel.range.start, fitting: size) else {
      return complain()
    }
    previews.show(
      id: reel.entry.id, thumbnail: Bitmap(image: picture, scale: 2),
      duration: reel.range.length, on: display, owner: self)
    let film = store.current.film
    if film.format == .mp4 || reel.range.length <= Self.longestEarlyGif {
      Task { _ = try? await reel.file(store.current) }
    }
    warmUp(reel)
  }

  /// Loads what every window needs, so that the first one opens as fast as the next.
  private func warmUp(_ reel: Reel) {
    guard !isWarm else { return }
    isWarm = true
    Task(priority: .utility) {
      try? await Task.sleep(for: .seconds(Theme.Duration.confirm))
      guard windows.isEmpty else { return }
      let nothing = FilmWindow.Actions(
        copy: { false }, save: { nil }, file: { nil }, keep: { _ in }, choose: { _ in },
        closed: { _ in })
      let window = FilmWindow(
        title: "", reel: reel, options: store.current.film, room: .zero, actions: nothing)
      window.window.layoutIfNeeded()
      window.end()
    }
  }

  private func release(_ id: UUID) {
    reels[id]?.stop()
    reels[id] = nil
    let before = releasing
    releasing = Task {
      await before?.value
      await history.release(id)
      historyChanged()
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

  package func previewClosed(_ id: UUID) {
    if windows[id] == nil { release(id) }
  }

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

  private func copy(_ id: UUID, closes: Bool) async {
    guard let reel = reels[id] else { return }
    do {
      let file = try await prepare(reel)
      guard clipboard.write(file: file) else { throw FilmProblem.failed }
      await confirm("Copied", on: id, closes: closes)
    } catch {
      previews.say(Self.label(of: error) ?? "Not copied", on: id, isProblem: true)
    }
  }

  private func save(_ id: UUID, closes: Bool) async {
    guard let reel = reels[id] else { return }
    let folder = store.current.folder
    do {
      try await Self.save(try await prepare(reel), in: folder)
      await confirm("Saved", on: id, closes: closes)
    } catch {
      previews.say(Self.label(of: error, folder), on: id, isProblem: true)
    }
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

  private func delete(_ id: UUID) {
    reels[id]?.stop()
    previews.close(id)
    Task {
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
    previews.close(id)
  }

  /// Opens a recording of the history.
  package func open(_ entry: History.Entry, on display: CGDirectDisplayID) async {
    if let window = windows[entry.id] { return present(window.window) }
    if reels[entry.id] != nil { return edit(entry.id) }
    await releasing?.value
    await history.hold(entry.id)
    guard let film = try? await Film(history.filmFile(of: entry.id)) else {
      await history.release(entry.id)
      return complain()
    }
    let range = await history.range(of: entry.id, duration: film.duration)
    guard windows[entry.id] == nil else { return }
    let reel = Reel(entry, film, range: range, folder: files)
    reels[entry.id] = reel
    open(reel, from: display, returns: false)
  }

  private func open(_ reel: Reel, from display: CGDirectDisplayID, returns: Bool) {
    let id = reel.entry.id
    let area = previews.usableArea(display)
    let window = FilmWindow(
      title: reel.name(store.current), reel: reel, options: store.current.film,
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
        guard let self, let file = try? await reel.file(store.current) else { return false }
        return clipboard.write(file: file)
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
        return try? await reel.file(store.current)
      },
      keep: { [weak self] range in
        guard let self else { return }
        let before = keeping
        keeping = Task { [history] in
          await before?.value
          try? await history.set(range, for: id)
        }
      },
      choose: { [weak self] options in self?.store.update { $0.film = options } },
      closed: { [weak self] isDelivered in
        guard let self else { return }
        windows[id] = nil
        windowsChanged()
        if let display, !isDelivered {
          Task { await self.show(reel, on: display) }
        } else {
          release(id)
        }
      })
  }

  /// Returns when everything that was chosen is on disk.
  package func settle() async {
    await keeping?.value
    await releasing?.value
  }
}
