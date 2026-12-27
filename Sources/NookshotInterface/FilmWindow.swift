package import AVFoundation
package import AppKit
package import NookshotCore
import NookshotFilm

/// A recording with the choice of what is kept of it, in a window of its own.
@MainActor
package final class FilmWindow: NSObject, NSWindowDelegate {
  /// What happens with the recording outside the window.
  struct Actions {
    var copy: () async -> Bool
    /// Says what went wrong, if anything.
    var save: () async -> String?
    var file: () async -> URL?
    /// Called after every change, so that nothing is lost.
    var keep: (FilmChoice) -> Void
    var delete: () -> Void
    /// Called with whether the recording was copied, saved or dragged out.
    var closed: (Bool) -> Void
  }

  private static let stripCount = 16
  private static let ticksPerSecond: CMTimeScale = 30
  private static let frame = 1.0 / 30

  package let window: NSWindow
  package let player: AVPlayer
  /// Asks whether the recording may be deleted.
  package var confirmDelete: (NSWindow) async -> Bool = NSAlert.confirmDelete
  private let reel: Reel
  private let actions: Actions
  private let screen: FilmScreen
  private let bar: TrimBar
  private let controls: FilmControls
  private let tools = ToolBar("film", tools: [])
  private var position: Double
  private var observer: Any?
  private var isDelivered = false
  private var isBusy = false
  private var noticeTask: Task<Void, Never>?

  init(title: String, reel: Reel, room: CGSize, actions: Actions) {
    self.reel = reel
    self.actions = actions
    position = reel.choice.range.start
    player = AVPlayer(playerItem: AVPlayerItem(asset: reel.film.asset))
    player.actionAtItemEnd = .pause
    screen = FilmScreen(player: player)
    bar = TrimBar(range: reel.choice.range)
    controls = FilmControls(bar: bar, choice: reel.choice)
    let first = Self.size(for: reel.film.size, room: room, margin: Theme.Space.large)
    window = FreeWindow(
      contentRect: CGRect(origin: .zero, size: first),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    super.init()
    build(title, room: room)
    connect()
    refresh()
    load()
  }

  private static func size(for film: CGSize, room: CGSize, margin side: CGFloat) -> CGSize {
    let least = Theme.Size.film
    let margin = CGSize(
      width: 2 * side, height: 2 * side + FilmControls.height)
    // A pixel of the recording is one of the screen when there is room for it.
    let ratio = min(
      0.5, (room.width - margin.width) / film.width, (room.height - margin.height) / film.height)
    return CGSize(
      width: max(least.width, film.width * ratio + margin.width).rounded(),
      height: max(least.height, film.height * ratio + margin.height).rounded())
  }

  private func build(_ title: String, room: CGSize) {
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentMinSize = Theme.Size.film
    window.tabbingMode = .disallowed
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
    window.delegate = self
    window.toolbar = tools.toolbar
    window.toolbarStyle = .unified
    let margin = window.buttonMargin
    let size = Self.size(for: reel.film.size, room: room, margin: margin)
    var frame = window.frame
    frame.size.width = size.width
    frame.size.height += size.height - window.contentLayoutRect.height
    window.setFrame(frame, display: false)
    let content = NSView(frame: CGRect(origin: .zero, size: window.contentLayoutRect.size))
    window.contentView = content
    for view in [screen, controls] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(view)
      view.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
      view.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      screen.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
      screen.bottomAnchor.constraint(equalTo: controls.topAnchor),
      controls.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    window.initialFirstResponder = screen
    screen.margin = margin
    controls.margin = margin
    tools.align(to: margin, in: window)
  }

  private func connect() {
    screen.press = { [weak self] in self?.press($0) }
    controls.play = { [weak self] in self?.press(.play) }
    controls.choose = { [weak self] choice in
      self?.choose(choice.format, width: choice.gifWidth)
    }
    bar.moved = { [weak self] in self?.move($0, to: $1) }
    bar.ended = { [weak self] in self?.keep() }
    tools.perform = { [weak self] in self?.perform($0) }
    tools.file = { [weak self] in
      guard let self else { return nil }
      return await prepare { await self.actions.file() }
    }
    tools.dropped = { [weak self] in self?.isDelivered = true }
    observer = player.addPeriodicTimeObserver(
      forInterval: CMTime(value: 1, timescale: Self.ticksPerSecond), queue: .main
    ) { [weak self] time in
      MainActor.assumeIsolated { self?.played(to: time.seconds) }
    }
  }

  private func load() {
    seek(to: position)
    Task {
      screen.poster = try? await reel.film.picture(at: reel.choice.range.start)
      let size = CGSize(width: 0, height: Theme.Size.strip * 2)
      bar.show(await reel.film.strip(Self.stripCount, fitting: size))
      isDrawn = true
    }
  }

  /// Whether the pictures of the strip are there.
  package private(set) var isDrawn = false

  private func refresh() {
    bar.show(reel.choice.range, position: position)
    controls.show(reel.choice, film: reel.film, isPlaying: isPlaying)
  }

  // MARK: Playing

  package private(set) var isPlaying = false

  /// Where the recording stands, in seconds.
  package var time: Double { position }

  private func played(to time: Double) {
    guard isPlaying else { return }
    if time >= reel.choice.range.end {
      isPlaying = false
      player.pause()
      seek(to: reel.choice.range.end)
    } else {
      position = max(reel.choice.range.start, time)
    }
    refresh()
  }

  private func seek(to time: Double) {
    position = time
    // The last moment of the film has no picture any more.
    let shown = min(time, max(0, reel.film.duration - Self.frame))
    player.seek(
      to: CMTime(seconds: shown, preferredTimescale: 600), toleranceBefore: .zero,
      toleranceAfter: .zero)
  }

  private func pause() {
    isPlaying = false
    player.pause()
  }

  private func togglePlaying() {
    if isPlaying { return pause() }
    if position < reel.choice.range.start || position >= reel.choice.range.end - Self.frame {
      seek(to: reel.choice.range.start)
    }
    isPlaying = true
    player.play()
  }

  // MARK: Range

  private func move(_ part: TrimBar.Part, to time: Double) {
    pause()
    switch part {
    case .start:
      reel.choice.range.setStart(time)
      seek(to: reel.choice.range.start)
    case .end:
      reel.choice.range.setEnd(time)
      seek(to: reel.choice.range.end)
    case .position:
      seek(to: min(max(time, reel.choice.range.start), reel.choice.range.end))
    }
    refresh()
  }

  /// What the file becomes.
  package func choose(_ format: FilmFormat, width: Int) {
    reel.choice.format = format
    reel.choice.gifWidth = width
    keep()
    refresh()
  }

  private func keep() {
    actions.keep(reel.choice)
    isDelivered = false
  }

  package func press(_ key: FilmScreen.Key) {
    switch key {
    case .play: togglePlaying()
    case .start:
      move(.start, to: position)
      keep()
    case .end:
      move(.end, to: position)
      keep()
    case .whole:
      reel.choice.range = FilmRange(duration: reel.choice.range.duration)
      keep()
    case .step(let seconds): move(.position, to: position + seconds)
    case .first: move(.position, to: reel.choice.range.start)
    case .last: move(.position, to: reel.choice.range.end)
    case .copy: perform(.copy)
    case .save: perform(.save)
    case .delete: perform(.delete)
    case .close: window.performClose(nil)
    }
    refresh()
  }

  // MARK: Actions

  /// What the window says at the moment.
  package var notice: String { controls.noticeText }

  private func say(_ text: String, isProblem: Bool) {
    noticeTask?.cancel()
    controls.say(text, isProblem: isProblem)
    guard !isProblem, !text.isEmpty else { return }
    noticeTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Theme.Duration.notice))
      if !Task.isCancelled { self?.controls.say("", isProblem: false) }
    }
  }

  private func prepare<Value>(_ work: () async -> Value) async -> Value {
    noticeTask?.cancel()
    reel.progress = { [weak self] in
      self?.controls.say("Preparing \(Int($0 * 100)) %", isProblem: false)
    }
    defer {
      reel.progress = { _ in }
      controls.say("", isProblem: false)
    }
    return await work()
  }

  package func perform(_ command: Canvas.Command) {
    guard !isBusy else { return }
    isBusy = true
    pause()
    refresh()
    Task {
      defer { isBusy = false }
      switch command {
      case .copy:
        guard await prepare(actions.copy) else { return say("Not copied", isProblem: true) }
        isDelivered = true
        window.close()
      case .save:
        if let problem = await prepare(actions.save) { return say(problem, isProblem: true) }
        isDelivered = true
        let size = await actions.file().flatMap {
          try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize
        }
        let label = size.map { Int64($0).formatted(.byteCount(style: .file)) }
        say(["Saved", label].compactMap(\.self).joined(separator: "  "), isProblem: false)
      case .delete: if await confirmDelete(window) { actions.delete() }
      }
    }
  }

  /// Lets go of the recording.
  func end() {
    noticeTask?.cancel()
    pause()
    if let observer { player.removeTimeObserver(observer) }
    observer = nil
    player.replaceCurrentItem(with: nil)
  }

  package func windowWillClose(_ notification: Notification) {
    end()
    actions.closed(isDelivered)
  }
}

/// Shows the moving picture and hears the keys.
package final class FilmScreen: NSView {
  package enum Key {
    case play
    case start
    case end
    case whole
    case step(Double)
    case first
    case last
    case copy
    case save
    case delete
    case close
  }

  private static let step = 1.0 / 30

  private let layerOfPlayer: AVPlayerLayer
  private let picture = CALayer()
  var press: (Key) -> Void = { _ in }
  /// The distance of the picture to all sides.
  var margin: CGFloat = Theme.Space.large { didSet { needsLayout = true } }
  /// What is shown until the player is ready.
  var poster: CGImage? { didSet { picture.contents = poster } }

  init(player: AVPlayer) {
    layerOfPlayer = AVPlayerLayer(player: player)
    super.init(frame: .zero)
    wantsLayer = true
    picture.contentsGravity = .resizeAspect
    layerOfPlayer.videoGravity = .resizeAspect
    for sublayer in [picture, layerOfPlayer] { layer?.addSublayer(sublayer) }
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel("Recording")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var acceptsFirstResponder: Bool { true }
  package override var wantsUpdateLayer: Bool { true }
  package override func updateLayer() {
    layer?.backgroundColor = Theme.Window.background.cgColor
  }

  package override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    let area = bounds.insetBy(dx: margin, dy: margin)
    picture.frame = area
    layerOfPlayer.frame = area
    CATransaction.commit()
  }

  package override func mouseDown(with event: NSEvent) { press(.play) }

  package override func keyDown(with event: NSEvent) {
    let isFar = event.modifierFlags.contains(.shift)
    switch (event.keyCode, event.charactersIgnoringModifiers?.lowercased()) {
    case (49, _): if !event.isARepeat { press(.play) }
    case (123, _): press(.step(isFar ? -1 : -Self.step))
    case (124, _): press(.step(isFar ? 1 : Self.step))
    case (115, _), (126, _): press(.first)
    case (119, _), (125, _): press(.last)
    case (53, _): press(.close)
    case (_, "i"): press(.start)
    case (_, "o"): press(.end)
    default: super.keyDown(with: event)
    }
  }

  package override func performKeyEquivalent(with event: NSEvent) -> Bool {
    guard
      event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command
    else { return false }
    if event.keyCode == 51 || event.keyCode == 117 {
      press(.delete)
      return true
    }
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "c": press(.copy)
    case "s": press(.save)
    case "z": press(.whole)
    default: return false
    }
    return true
  }
}
