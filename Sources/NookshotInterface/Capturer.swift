package import AppKit
package import NookshotCore

/// Takes pictures and carries out what has to happen with them.
@MainActor
package final class Capturer {
  /// A picture on its way, with the bytes that are made ahead of time.
  @MainActor
  private final class Job {
    let clipboard: Task<Data, any Error>
    let file: Task<URL, any Error>
    let stored: Task<Void, Never>
    private(set) var readyFile: URL?

    init(clipboard: Task<Data, any Error>, file: Task<URL, any Error>, stored: Task<Void, Never>) {
      self.clipboard = clipboard
      self.file = file
      self.stored = stored
      Task { readyFile = try? await file.value }
    }
  }

  private let screen: any ScreenSource
  private let clipboard: any Clipboard
  private let store: PreferencesStore
  private let history: History
  private let overlay: Overlay
  private let previews: Previews
  private let dragFolder: URL
  private var jobs: [UUID: Job] = [:]
  private var isBusy = false

  package var needsPermission: () -> Void = {}
  package var playSound: () -> Void = {}
  package var historyChanged: () -> Void = {}
  package var complain: () -> Void = { NSSound.beep() }
  package var now: () -> Date = { Date() }
  package var frontApplication: () -> String? = {
    NSWorkspace.shared.frontmostApplication?.localizedName
  }

  package init(
    screen: any ScreenSource,
    clipboard: any Clipboard,
    store: PreferencesStore,
    history: History,
    overlay: Overlay,
    previews: Previews,
    dragFolder: URL
  ) {
    self.screen = screen
    self.clipboard = clipboard
    self.store = store
    self.history = history
    self.overlay = overlay
    self.previews = previews
    self.dragFolder = dragFolder
    previews.act = { [weak self] id, action in self?.act(action, on: id) }
    previews.file = { [weak self] in self?.jobs[$0]?.readyFile }
    previews.closed = { [weak self] in self?.jobs[$0] = nil }
    previews.changed = { [weak screen] in screen?.ownWindowsChanged() }
  }

  package func take(_ action: Action) async {
    guard !isBusy else { return }
    guard screen.isAllowed else { return needsPermission() }
    store.hadPermission = true
    isBusy = true
    let shot: Shot?
    do {
      shot = try await shoot(action, application: frontApplication())
      isBusy = false
    } catch {
      isBusy = false
      return screen.isAllowed ? complain() : needsPermission()
    }
    guard let shot else { return }
    do { try await finish(shot) } catch { complain() }
  }

  /// A picture of the screen and the part of it to keep.
  private struct Shot {
    let source: Bitmap
    let crop: CGRect?
    let application: String?
    let display: CGDirectDisplayID
  }

  private func shoot(_ action: Action, application: String?) async throws -> Shot? {
    switch action {
    case .area: try await choose(.area, application: application)
    case .window: try await choose(.window, application: application)
    case .screen: try await shootScreen(application: application)
    case .repeatArea: try await repeatArea(application: application)
    }
  }

  private func choose(_ mode: TargetSelector.Mode, application: String?) async throws -> Shot? {
    let windows = screen.windows()
    let pictures = try await screen.pictures(of: screen.displays.map(\.id))
    switch await overlay.choose(mode, on: pictures, windows: windows, pointer: screen.pointer) {
    case .cancelled: return nil
    case .area(let area):
      guard let source = pictures.first(where: { $0.display.id == area.display }) else {
        return nil
      }
      store.lastArea = area
      return Shot(
        source: source.picture, crop: source.display.pixels(of: area.frame),
        application: application,
        display: area.display)
    case .window(let window):
      let source = pictures.first { $0.display.frame.intersects(window.frame) } ?? pictures.first
      guard let source else { return nil }
      do {
        let picture = try await screen.picture(of: window, shadow: store.current.windowShadow)
        return Shot(
          source: picture, crop: nil, application: window.application, display: source.display.id)
      } catch {
        // The window can be gone by now. The frozen picture still has it.
        let crop = source.display.pixels(of: window.frame.intersection(source.display.frame))
        return Shot(
          source: source.picture, crop: crop, application: window.application,
          display: source.display.id)
      }
    }
  }

  private func shootScreen(application: String?) async throws -> Shot? {
    let pointer = screen.pointer
    guard
      let display = screen.displays.first(where: { $0.frame.contains(pointer) })
        ?? screen.displays.first,
      let picture = try await screen.pictures(of: [display.id]).first
    else { return nil }
    return Shot(source: picture.picture, crop: nil, application: application, display: display.id)
  }

  private func repeatArea(application: String?) async throws -> Shot? {
    guard let area = store.lastArea,
      let display = screen.displays.first(where: { $0.id == area.display }),
      display.frame.contains(area.frame)
    else { return try await choose(.area, application: application) }
    guard let picture = try await screen.pictures(of: [display.id]).first else { return nil }
    return Shot(
      source: picture.picture, crop: display.pixels(of: area.frame), application: application,
      display: display.id)
  }

  private func finish(_ shot: Shot) async throws {
    let preferences = store.current
    let (picture, thumbnail) = try await Self.prepare(
      shot.source, crop: shot.crop, preferences: preferences)
    let capture = Capture(date: now(), application: shot.application, picture: picture)
    if preferences.sound { playSound() }
    jobs[capture.id] = start(capture, preferences: preferences, isNew: true)
    if preferences.afterCapture.contains(.preview) {
      previews.show(id: capture.id, thumbnail: thumbnail, on: shot.display)
    }
    if preferences.afterCapture.contains(.copy) { await copy(capture.id, closes: false) }
    if preferences.afterCapture.contains(.save) { await save(capture.id, closes: false) }
    if !preferences.afterCapture.contains(.preview) { jobs[capture.id] = nil }
  }

  @concurrent
  private static func prepare(_ source: Bitmap, crop: CGRect?, preferences: Preferences)
    async throws -> (Bitmap, Bitmap)
  {
    let part = try crop.map(source.cropped) ?? source
    let picture = try part.standard(density: preferences.density)
    return (
      picture, try picture.thumbnail(fitting: preferences.previewSize.limits.largest, scale: 2)
    )
  }

  private func start(_ capture: Capture, preferences: Preferences, isNew: Bool) -> Job {
    let folder = dragFolder.appending(path: capture.id.uuidString)
    let name = NamePattern(preferences.namePattern).name(capture.facts)
    let history = history
    return Job(
      clipboard: Task { try await Self.encode(capture.picture, .png, 1) },
      file: Task {
        let data = try await Self.encode(capture.picture, preferences.format, preferences.quality)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return try FolderWriter(folder: folder).write(
          data, name: name, type: preferences.format.rawValue)
      },
      stored: Task { [weak self] in
        guard isNew else { return }
        do {
          try await history.add(capture)
          self?.historyChanged()
        } catch {
          self?.previews.say("Not kept in Recent", on: capture.id, isProblem: true)
        }
      }
    )
  }

  @concurrent
  private static func encode(_ picture: Bitmap, _ format: BitmapFormat, _ quality: Double)
    async throws -> Data
  {
    try picture.encoded(as: format, quality: quality)
  }

  // MARK: Previews

  private func act(_ action: CardAction, on id: UUID) {
    switch action {
    case .copy: Task { await copy(id, closes: true) }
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
      previews.say(
        (error as? SaveProblem ?? .failed(folder.lastPathComponent)).label, on: id, isProblem: true)
    }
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
    let history = history
    previews.close(id)
    Task {
      await job?.stored.value
      try? await history.remove(id)
      historyChanged()
      if let file = try? await job?.file.value {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
      }
    }
  }

  // MARK: History

  /// Shows a picture from the history as if it was just taken.
  package func reopen(_ entry: History.Entry) async {
    if previews.entries.contains(where: { $0.id == entry.id }) { return }
    guard let picture = try? await history.picture(of: entry.id),
      let display = screen.displays.first(where: { $0.frame.contains(screen.pointer) })
        ?? screen.displays.first,
      let thumbnail = try? picture.thumbnail(
        fitting: store.current.previewSize.limits.largest, scale: 2)
    else { return complain() }
    let capture = Capture(
      id: entry.id, date: entry.date, application: entry.application, picture: picture)
    jobs[capture.id] = start(capture, preferences: store.current, isNew: false)
    previews.show(id: capture.id, thumbnail: thumbnail, on: display.id)
  }
}
