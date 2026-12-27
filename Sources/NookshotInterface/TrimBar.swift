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

  /// Where the times are. The strip is as wide as the picture above it, and at both ends a grip lies on it.
  private var track: CGRect { bounds.insetBy(dx: Theme.Size.grip, dy: 0) }

  private func place(of time: Double) -> CGFloat {
    track.minX + track.width * CGFloat(range.duration > 0 ? time / range.duration : 0)
  }

  private func time(at place: CGFloat) -> Double {
    Double((place - track.minX) / max(1, track.width)) * range.duration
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

  override var isFlipped: Bool { true }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let pixel = context.pixel
    func aligned(_ value: CGFloat) -> CGFloat { (value / pixel).rounded() * pixel }
    let (start, end) = (aligned(place(of: range.start)), aligned(place(of: range.end)))
    let radius = Theme.Radius.control
    context.saveGState()
    context.addPath(
      CGPath.round(bounds, radius))
    context.clip()
    context.setFillColor(Theme.Window.background.cgColor)
    context.fill(bounds)
    drawStrip(context, aligned)
    context.setFillColor(Theme.Window.shade.cgColor)
    context.fill([
      CGRect(x: 0, y: 0, width: start, height: bounds.height),
      CGRect(x: end, y: 0, width: bounds.maxX - end, height: bounds.height),
    ])
    context.restoreGState()
    drawFrame(context, from: start, to: end)
    drawPosition(context, between: start, and: end, aligned)
  }

  private func drawStrip(_ context: CGContext, _ aligned: (CGFloat) -> CGFloat) {
    guard !strip.isEmpty else { return }
    let width = bounds.width / CGFloat(strip.count)
    context.interpolationQuality = .high
    for (index, picture) in strip.enumerated() {
      let left = aligned(CGFloat(index) * width)
      let right = aligned(CGFloat(index + 1) * width)
      let area = CGRect(x: left, y: 0, width: right - left, height: bounds.height)
      let scale = max(area.width / CGFloat(picture.width), area.height / CGFloat(picture.height))
      let size = CGSize(
        width: CGFloat(picture.width) * scale, height: CGFloat(picture.height) * scale)
      context.saveGState()
      context.clip(to: area)
      context.translateBy(x: 0, y: bounds.height)
      context.scaleBy(x: 1, y: -1)
      context.draw(
        picture,
        in: CGRect(
          x: area.midX - size.width / 2, y: bounds.midY - size.height / 2, width: size.width,
          height: size.height))
      context.restoreGState()
    }
  }

  private func drawFrame(_ context: CGContext, from start: CGFloat, to end: CGFloat) {
    let grip = Theme.Size.grip
    let radius = Theme.Radius.control
    let (fill, text) = Theme.Accent.main(.normal, in: effectiveAppearance.isDark)
    let line = Theme.Line.strong
    context.addPath(
      .round(
        CGRect(x: start - grip, y: 0, width: end - start + 2 * grip, height: bounds.height), radius)
    )
    context.addRect(
      CGRect(x: start, y: line, width: max(0, end - start), height: bounds.height - 2 * line))
    context.setFillColor(fill.cgColor)
    context.fillPath(using: .evenOdd)
    context.setFillColor(text.cgColor)
    for middle in [start - grip / 2, end + grip / 2] {
      let mark = CGRect(
        x: middle - line / 2, y: bounds.midY - Theme.Space.small, width: line,
        height: 2 * Theme.Space.small)
      context.addPath(
        CGPath.round(mark, line / 2))
      context.fillPath()
    }
  }

  /// Stays between the grips, so that it never lies on one of them.
  private func drawPosition(
    _ context: CGContext, between start: CGFloat, and end: CGFloat,
    _ aligned: (CGFloat) -> CGFloat
  ) {
    let width = Theme.Line.strong
    let edge = context.pixel
    let least = start + edge
    let place = min(
      max(aligned(place(of: position)) - width / 2, least), max(least, end - width - edge))
    let line = CGRect(
      x: place, y: Theme.Line.strong, width: width, height: bounds.height - 2 * Theme.Line.strong)
    context.setFillColor(Theme.OnPicture.edge.cgColor)
    context.fill(line.insetBy(dx: -edge, dy: 0))
    context.setFillColor(Theme.Window.handle.cgColor)
    context.fill(line)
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
