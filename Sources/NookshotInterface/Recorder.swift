package import AppKit
package import NookshotCore
package import NookshotFilm

/// Records the screen from the moment something is chosen until it is stopped.
@MainActor
package final class Recorder {
  package enum MicrophoneChoice: Sendable {
    case settings
    case without
    case cancel
  }

  /// One recording while it is made.
  private struct Run {
    let id: UUID
    let writer: FilmWriter
    let display: CGDirectDisplayID
    let file: URL
    let hasMicrophone: Bool
  }

  private struct Target {
    let source: FilmOrder.Source
    /// In pixels.
    let size: CGSize
    let display: CGDirectDisplayID
    let application: String?
    /// In points from the upper left of the main display, when it is not the whole display.
    var outline: CGRect?
  }

  private static let failure = "Recording did not start"
  private static let interval = Duration.milliseconds(250)
  /// The recording ends before the disk of the user is full.
  package static let leastSpace: Int64 = 500_000_000

  private let screen: any ScreenSource
  private let camera: any FilmCamera
  private let store: PreferencesStore
  private let overlay: Overlay
  private let history: History
  private let films: Films
  private let place: (NSPanel) -> Void
  private var isBusy = false
  private var run: Run?
  private var watching: Task<Void, Never>?
  private var outline: NSPanel?

  /// How it is recorded this time. The preferences only say how it starts.
  private var film = FilmOptions()

  /// Whether the microphone is on.
  package var hasMicrophone: Bool { run?.hasMicrophone ?? false }

  /// Seconds since the recording began. Nothing when there is none.
  package private(set) var elapsed: Double?

  package var changed: () -> Void = {}
  package var needsPermission: () -> Void = {}
  /// Says why there is no recording.
  package var tell: (String, String) -> Void = { _, _ in }
  package var now: () -> Date = { Date() }
  package var frontApplication: () -> String? = {
    NSWorkspace.shared.frontmostApplication?.localizedName
  }
  /// Asks what to do when the microphone may not be used.
  package var askAboutMicrophone: () async -> MicrophoneChoice = { .cancel }

  package init(
    screen: any ScreenSource, camera: any FilmCamera, store: PreferencesStore, overlay: Overlay,
    history: History, films: Films, place: @escaping (NSPanel) -> Void
  ) {
    self.screen = screen
    self.camera = camera
    self.store = store
    self.overlay = overlay
    self.history = history
    self.films = films
    self.place = place
  }

  package var isRecording: Bool { run != nil }

  /// Starts what `action` says, or stops the recording that is going on.
  package func toggle(_ action: Action) async {
    if run != nil { return await stop() }
    guard !isBusy else { return }
    guard screen.isAllowed else { return needsPermission() }
    store.permittedBuild = screen.build
    film = store.current.film
    isBusy = true
    defer { isBusy = false }
    do {
      let application = frontApplication()
      let target =
        action == .record
        ? try await choose(application) : displayUnderPointer.map { whole($0, application) }
      guard let target, let options = await optionsWithMicrophone() else { return }
      guard hasSpace() else { return tell(Self.failure, "Disk full") }
      try await start(target, options)
    } catch {
      let problem = ScreenProblem(error)
      if problem == .notAllowed || !screen.isAllowed { return needsPermission() }
      tell(Self.failure, problem.label)
    }
  }

  private func hasSpace() -> Bool {
    camera.freeSpace(at: history.root) >= Self.leastSpace
  }

  // MARK: Target

  private var displayUnderPointer: Display? {
    let pointer = screen.pointer
    return screen.displays.first { $0.frame.contains(pointer) } ?? screen.displays.first
  }

  private func whole(_ display: Display, _ application: String?) -> Target {
    Target(
      source: .display(display.id, part: CGRect(origin: .zero, size: display.frame.size)),
      size: film.size(for: display.pixels(of: display.frame).size),
      display: display.id, application: application)
  }

  private func choose(_ application: String?) async throws -> Target? {
    let windows = screen.windows()
    let pictures = try await screen.pictures(of: screen.displays.map(\.id))
    let outcome = await overlay.choose(
      .area, on: pictures, windows: windows, pointer: screen.pointer, film: film
    ) { [weak self] in self?.film = $0 }
    switch outcome {
    case .cancelled: return nil
    case .display(let id):
      return pictures.first { $0.display.id == id }.map { whole($0.display, application) }
    case .area(let area):
      return pictures.first { $0.display.id == area.display }.map {
        part(area, of: $0.display, application)
      }
    case .window(let window):
      guard
        let display = pictures.map(\.display).first(where: { $0.frame.intersects(window.frame) })
      else { return nil }
      return Target(
        source: .window(window.id),
        size: film.size(for: display.pixels(of: window.frame).size),
        display: display.id, application: window.application)
    }
  }

  private func part(_ area: Area, of display: Display, _ application: String?) -> Target {
    let pixels = display.pixels(of: area.frame)
    let size = film.size(for: pixels.size)
    // A film has an even number of pixels. One that is left over is cut off, because scaling would blur everything.
    let isWhole = pixels.width - size.width < 2 && pixels.height - size.height < 2
    let shown = isWhole ? size : pixels.size
    let part = CGRect(
      x: pixels.minX / display.scale, y: pixels.minY / display.scale,
      width: shown.width / display.scale, height: shown.height / display.scale)
    return Target(
      source: .display(display.id, part: part), size: size, display: display.id,
      application: application,
      outline: part.offsetBy(dx: display.frame.minX, dy: display.frame.minY))
  }

  /// How to record, or nothing when it should not begin.
  private func optionsWithMicrophone() async -> FilmOptions? {
    var options = film
    guard options.hasMicrophone else { return options }
    var isAllowed = camera.isMicrophoneAllowed
    if isAllowed == nil { isAllowed = await camera.askForMicrophone() }
    if isAllowed == true { return options }
    guard await askAboutMicrophone() == .without else { return nil }
    options.microphone = false
    return options
  }

  // MARK: Recording

  private func start(_ target: Target, _ options: FilmOptions) async throws {
    let id = UUID()
    let file = try await history.beginFilm(
      id, date: now(), application: target.application, options: options)
    do {
      var sounds: [FilmWriter.Sound] = []
      if options.hasSystemSound { sounds.append(.system) }
      if options.hasMicrophone { sounds.append(.microphone) }
      let writer = try FilmWriter(to: file, size: target.size, options: options, sounds: sounds)
      show(outline: target.outline)
      run = Run(
        id: id, writer: writer, display: target.display, file: file,
        hasMicrophone: options.hasMicrophone)
      let order = FilmOrder(source: target.source, size: target.size, options: options)
      try await camera.start(order, into: writer) { [weak self] problem in
        Task { @MainActor in await self?.end(id, problem) }
      }
      // Somebody was faster than the system.
      guard run?.id == id else { return await camera.stop() }
      elapsed = 0
      changed()
      watch()
    } catch {
      run = nil
      hideOutline()
      try? await history.remove(id)
      throw error
    }
  }

  private func watch() {
    watching = Task { [weak self] in
      while !Task.isCancelled {
        self?.tick()
        try? await Task.sleep(for: Self.interval)
      }
    }
  }

  private func tick() {
    guard let run else { return }
    let time = camera.now
    var problem = run.writer.rest(until: time)
    if problem == nil, camera.freeSpace(at: run.file) < Self.leastSpace { problem = .diskFull }
    if let problem {
      Task { await end(run.id, problem) }
      return
    }
    let seconds = run.writer.duration(at: time)
    let isNewSecond = Int(seconds) != Int(elapsed ?? -1)
    elapsed = seconds
    if isNewSecond { changed() }
  }

  package func stop() async {
    if let run { await end(run.id, nil) }
  }

  private func end(_ id: UUID, _ problem: FilmProblem?) async {
    guard let run, run.id == id else { return }
    let time = camera.now
    self.run = nil
    elapsed = nil
    watching?.cancel()
    hideOutline()
    changed()
    await camera.stop()
    var problem = problem
    do { try await run.writer.finish(at: time) } catch { problem = problem ?? error }
    let message = problem.map {
      Films.Message($0 == .diskFull ? "Disk full" : "Stopped early", isProblem: true)
    }
    guard problem != .noFrame else {
      try? await history.remove(id)
      return tell("Nothing was recorded", "macOS sent no picture")
    }
    if !(await handOn(id, on: run.display, saying: message)) {
      tell("Recording cannot be read", "It is still in the history")
    }
  }

  /// Returns whether there is a film. What cannot be read stays where it is, because it may be read by something else.
  private func handOn(_ id: UUID, on display: CGDirectDisplayID, saying message: Films.Message?)
    async -> Bool
  {
    guard let film = try? await Film(history.filmFile(of: id)),
      let entry = await history.completeFilm(id, duration: film.duration)
    else {
      return false
    }
    await films.receive(entry, film, on: display, saying: message)
    return true
  }

  /// Brings back recordings that were cut off, by a crash for example.
  package func recover() async {
    guard run == nil, let display = displayUnderPointer else { return }
    for entry in await history.unfinishedFilms {
      _ = await handOn(
        entry.id, on: display.id, saying: Films.Message("Recovered", isProblem: false))
    }
  }

  // MARK: Outline

  private func show(outline area: CGRect?) {
    guard let area else { return }
    let line = Theme.Size.recordLine
    let panel = QuietPanel(
      frame: ScreenSpace.appKit(area.insetBy(dx: -line, dy: -line)), level: Theme.Layer.preview,
      takesKeys: false)
    panel.ignoresMouseEvents = true
    panel.hasShadow = false
    let view = NSView()
    view.wantsLayer = true
    view.layer?.borderWidth = line
    view.layer?.borderColor = Theme.OnPicture.record.cgColor
    panel.contentView = view
    outline = panel
    place(panel)
    screen.ownWindowsChanged()
  }

  private func hideOutline() {
    outline?.close()
    outline = nil
    screen.ownWindowsChanged()
  }

  /// The panel around the area that is recorded.
  package var outlinePanel: NSPanel? { outline }
}
