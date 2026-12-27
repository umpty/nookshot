import AppKit
import NookshotCore

/// The recording as a strip, with a grip at the start and at the end of what is kept.
final class TrimBar: NSView {
  enum Part: CaseIterable {
    case start
    case end
    case position

    var label: String {
      switch self {
      case .start: "Start"
      case .end: "End"
      case .position: "Position"
      }
    }
  }

  private var range: FilmRange
  private var position = 0.0
  private var strip: [CGImage] = []
  private var held: Part?
  private var elements: [TrimElement] = []

  /// Called while a part is moved to a time.
  var moved: (Part, Double) -> Void = { _, _ in }
  var ended: () -> Void = {}

  init(range: FilmRange) {
    self.range = range
    super.init(frame: .zero)
    wantsLayer = true
    elements = Part.allCases.map { part in
      let element = TrimElement(part.label) { [weak self] direction in
        guard let self else { return }
        moved(part, time(of: part) + direction)
        ended()
      }
      element.setAccessibilityParent(self)
      return element
    }
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Recording")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: NSSize {
    NSSize(width: NSView.noIntrinsicMetric, height: Theme.Size.strip)
  }
  override var mouseDownCanMoveWindow: Bool { false }
  override func accessibilityChildren() -> [Any]? { elements }

  func show(_ range: FilmRange, position: Double) {
    self.range = range
    self.position = position
    for (part, element) in zip(Part.allCases, elements) {
      element.setAccessibilityValue(time(of: part).preciseClock)
      element.setAccessibilityFrameInParentSpace(frame(of: part))
    }
    needsDisplay = true
  }

  func show(_ strip: [CGImage]) {
    self.strip = strip
    needsDisplay = true
  }

  private func time(of part: Part) -> Double {
    switch part {
    case .start: range.start
    case .end: range.end
    case .position: position
    }
  }

  // MARK: Places

  /// Where the pictures are. The grips lie outside of what they hold.
  private var film: CGRect { bounds.insetBy(dx: Theme.Size.grip, dy: 0) }

  private func place(of time: Double) -> CGFloat {
    film.minX + film.width * CGFloat(range.duration > 0 ? time / range.duration : 0)
  }

  private func time(at place: CGFloat) -> Double {
    Double((place - film.minX) / max(1, film.width)) * range.duration
  }

  private func frame(of part: Part) -> CGRect {
    let place = place(of: time(of: part))
    let grip = Theme.Size.grip
    return switch part {
    case .start: CGRect(x: place - grip, y: 0, width: grip, height: bounds.height)
    case .end: CGRect(x: place, y: 0, width: grip, height: bounds.height)
    case .position: CGRect(x: place - grip / 2, y: 0, width: grip, height: bounds.height)
    }
  }

  // MARK: Drawing

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.saveGState()
    NSBezierPath(roundedRect: film, xRadius: Theme.Radius.small, yRadius: Theme.Radius.small)
      .addClip()
    Theme.Canvas.background.setFill()
    film.fill()
    drawStrip(context)
    Theme.Canvas.shade.setFill()
    let (start, end) = (place(of: range.start), place(of: range.end))
    CGRect(x: film.minX, y: 0, width: start - film.minX, height: bounds.height).fill(
      using: .sourceOver)
    CGRect(x: end, y: 0, width: film.maxX - end, height: bounds.height).fill(using: .sourceOver)
    context.restoreGState()
    drawFrame(from: start, to: end)
    drawPosition()
  }

  private func drawStrip(_ context: CGContext) {
    guard !strip.isEmpty else { return }
    let width = film.width / CGFloat(strip.count)
    context.interpolationQuality = .high
    for (index, picture) in strip.enumerated() {
      let area = CGRect(
        x: film.minX + CGFloat(index) * width, y: 0, width: width, height: bounds.height)
      let scale = max(
        area.width / CGFloat(picture.width), area.height / CGFloat(picture.height))
      let size = CGSize(
        width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
      context.saveGState()
      context.clip(to: area)
      context.draw(
        picture,
        in: CGRect(
          x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width,
          height: size.height))
      context.restoreGState()
    }
  }

  private func drawFrame(from start: CGFloat, to end: CGFloat) {
    let grip = Theme.Size.grip
    let outside = CGRect(
      x: start - grip, y: 0, width: end - start + 2 * grip, height: bounds.height)
    let frame = NSBezierPath(
      roundedRect: outside, xRadius: Theme.Radius.small, yRadius: Theme.Radius.small)
    frame.append(
      NSBezierPath(
        rect: CGRect(x: start, y: 0, width: end - start, height: bounds.height).insetBy(
          dx: 0, dy: Theme.Size.focus)))
    frame.windingRule = .evenOdd
    Theme.Canvas.selection.setFill()
    frame.fill()
    Theme.Canvas.handle.setFill()
    for middle in [start - grip / 2, end + grip / 2] {
      let mark = CGRect(
        x: middle - Theme.Size.line, y: bounds.midY - Theme.Space.small, width: 2 * Theme.Size.line,
        height: 2 * Theme.Space.small)
      NSBezierPath(roundedRect: mark, xRadius: Theme.Size.line, yRadius: Theme.Size.line).fill()
    }
  }

  private func drawPosition() {
    let line = CGRect(
      x: place(of: position) - Theme.Size.line, y: 0, width: 2 * Theme.Size.line,
      height: bounds.height)
    Theme.OnPicture.edge.setFill()
    line.insetBy(dx: -Theme.Size.line, dy: 0).fill(using: .sourceOver)
    Theme.Canvas.handle.setFill()
    line.fill()
  }

  // MARK: Mouse

  override func resetCursorRects() {
    addCursorRect(frame(of: .start), cursor: .resizeLeftRight)
    addCursorRect(frame(of: .end), cursor: .resizeLeftRight)
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func mouseDown(with event: NSEvent) {
    let point = convert(event.locationInWindow, from: nil)
    let reach = -Theme.Space.tiny
    held =
      [Part.start, .end].first { frame(of: $0).insetBy(dx: reach, dy: 0).contains(point) }
      ?? .position
    if held == .position { moved(.position, time(at: point.x)) }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let held else { return }
    let half = Theme.Size.grip / 2
    let place = convert(event.locationInWindow, from: nil).x
    moved(held, time(at: held == .start ? place + half : held == .end ? place - half : place))
  }

  override func mouseUp(with event: NSEvent) {
    held = nil
    host?.invalidateCursorRects(for: self)
    ended()
  }
}

/// A part of the strip for everybody who does not see it.
private final class TrimElement: NSAccessibilityElement {
  private static let step = 0.1
  private let move: @MainActor (Double) -> Void

  init(_ label: String, move: @escaping @MainActor (Double) -> Void) {
    self.move = move
    super.init()
    setAccessibilityRole(.slider)
    setAccessibilityLabel(label)
  }

  override func accessibilityPerformIncrement() -> Bool {
    let move = move
    MainActor.assumeIsolated { move(Self.step) }
    return true
  }

  override func accessibilityPerformDecrement() -> Bool {
    let move = move
    MainActor.assumeIsolated { move(-Self.step) }
    return true
  }
}
