package import AppKit
package import NookshotCore

/// Covers one display with its frozen picture and shows what would be taken.
package final class OverlayView: NSView {
  private let display: Display
  private let shade = CAShapeLayer()
  private let outline = CAShapeLayer()
  private let outlineEdge = CAShapeLayer()
  private let highlight = CALayer()
  private let crosshair = CAShapeLayer()
  private let crosshairEdge = CAShapeLayer()
  private let label = Tag()
  private var filmBar: FilmBar?
  var input: (TargetSelector.Input) -> Void = { _ in }
  var choose: (FilmSwitch) -> Void = { _ in }

  package init(display: Display, picture: Bitmap) {
    self.display = display
    super.init(frame: CGRect(origin: .zero, size: display.frame.size))
    let root = CALayer()
    root.isGeometryFlipped = true
    root.contents = picture.image
    root.contentsGravity = .resize
    layer = root
    wantsLayer = true
    build()
    for sublayer in [
      shade, highlight, outlineEdge, outline, crosshairEdge, crosshair,
    ] {
      sublayer.contentsScale = display.scale
      root.addSublayer(sublayer)
    }
    addSubview(label)
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel("Capture area")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var isFlipped: Bool { true }
  package override var acceptsFirstResponder: Bool { true }
  package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func build() {
    shade.fillRule = .evenOdd
    shade.fillColor = Theme.OnPicture.shade.cgColor
    // A light and a dark line side by side, so that one of them is seen on every picture. What is between them is exact.
    for (line, edge) in [(outline, outlineEdge), (crosshair, crosshairEdge)] {
      line.fillColor = nil
      line.strokeColor = Theme.OnPicture.line.cgColor
      edge.fillColor = nil
      edge.strokeColor = Theme.OnPicture.edge.cgColor
    }
    highlight.borderWidth = Theme.Line.strong
  }

  /// Shows how a recording will be made.
  func show(_ film: FilmOptions) {
    let bar = filmBar ?? FilmBar { [weak self] in self?.choose($0) }
    if filmBar == nil {
      bar.setFrameOrigin(
        CGPoint(
          x: ((bounds.width - bar.frame.width) / 2).rounded(),
          y: bounds.height - bar.frame.height - Theme.Space.bottom))
      addSubview(bar)
      filmBar = bar
      setAccessibilityRole(.group)
    }
    bar.show(film)
  }

  /// Shows the state of `selector`.
  package func show(_ selector: TargetSelector) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let here = selector.display.id == display.id
    filmBar?.isHidden = !here || selector.selection != nil
    let selection = here ? selector.selection.map(local) : nil
    let window = selector.selection == nil && selector.mode == .window ? selector.window : nil
    showSelection(selection)
    showWindow(window.map { local($0.frame) })
    let aims = here && selection == nil && selector.mode == .area
    showCrosshair(aims ? local(selector.pointer) : nil)
    guard here else {
      label.content = nil
      return
    }
    let pointer = local(selector.pointer)
    if let selection {
      let pixels = display.pixels(of: selector.selection ?? .zero).size
      showTag(
        "\(Int(pixels.width)) × \(Int(pixels.height))",
        near: CGPoint(x: selection.maxX, y: selection.maxY))
    } else if let window {
      let pixels = display.pixels(of: window.frame).size
      showTag("\(window.application)  \(Int(pixels.width)) × \(Int(pixels.height))", near: pointer)
    } else if selector.mode == .area {
      let pixel = display.pixels(of: CGRect(origin: selector.pointer, size: .zero)).origin
      showTag("\(Int(pixel.x)), \(Int(pixel.y))", near: pointer)
    } else {
      label.content = nil
    }
  }

  private func local(_ point: CGPoint) -> CGPoint {
    CGPoint(x: point.x - display.frame.minX, y: point.y - display.frame.minY)
  }

  private func local(_ area: CGRect) -> CGRect {
    CGRect(origin: local(area.origin), size: area.size)
  }

  private func showSelection(_ selection: CGRect?) {
    for part in [shade, outline, outlineEdge] { part.isHidden = selection == nil }
    guard let selection else { return }
    let path = CGMutablePath()
    path.addRect(bounds)
    path.addRect(selection)
    shade.path = path
    func around(_ distance: CGFloat) -> CGPath {
      let path = CGMutablePath()
      path.addRect(selection.insetBy(dx: -distance, dy: -distance))
      return path
    }
    outline.path = around(outline.lineWidth / 2)
    outlineEdge.path = around(outline.lineWidth + outlineEdge.lineWidth / 2)
  }

  private func showWindow(_ window: CGRect?) {
    highlight.isHidden = window == nil
    guard let window else { return }
    effectiveAppearance.performAsCurrentDrawingAppearance {
      highlight.backgroundColor =
        Theme.Accent.fill.withAlphaComponent(Theme.OnPicture.windowStrength).cgColor
      highlight.borderColor = Theme.Accent.fill.cgColor
    }
    highlight.frame = window
  }

  private func showCrosshair(_ point: CGPoint?) {
    crosshair.isHidden = point == nil
    crosshairEdge.isHidden = point == nil
    guard let point else { return }
    func cross(_ distance: CGFloat) -> CGPath {
      let path = CGMutablePath()
      path.move(to: CGPoint(x: point.x + distance, y: 0))
      path.addLine(to: CGPoint(x: point.x + distance, y: bounds.maxY))
      path.move(to: CGPoint(x: 0, y: point.y + distance))
      path.addLine(to: CGPoint(x: bounds.maxX, y: point.y + distance))
      return path
    }
    crosshair.path = cross(crosshair.lineWidth / 2)
    crosshairEdge.path = cross(-crosshairEdge.lineWidth / 2)
  }

  private func showTag(_ text: String, near corner: CGPoint) {
    label.content = Tag.Content(text)
    let size = label.size(upTo: bounds.width - 2 * Theme.Space.small)
    let away = Theme.Space.medium
    var origin = CGPoint(x: corner.x + away, y: corner.y + away)
    if origin.x + size.width > bounds.maxX - Theme.Space.tiny {
      origin.x = corner.x - away - size.width
    }
    if origin.y + size.height > bounds.maxY - Theme.Space.tiny {
      origin.y = corner.y - away - size.height
    }
    label.frame = CGRect(
      origin: CGPoint(x: max(0, origin.x).rounded(), y: max(0, origin.y).rounded()), size: size)
  }

  // MARK: Input

  package override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
        owner: self))
  }

  package override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
  package override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }

  private func position(_ event: NSEvent) -> CGPoint {
    let point = convert(event.locationInWindow, from: nil)
    return CGPoint(x: point.x + display.frame.minX, y: point.y + display.frame.minY)
  }

  package override func mouseMoved(with event: NSEvent) { input(.move(position(event))) }
  package override func mouseDown(with event: NSEvent) { input(.press(position(event))) }
  package override func mouseDragged(with event: NSEvent) { input(.drag(position(event))) }
  package override func mouseUp(with event: NSEvent) { input(.release(position(event))) }
  package override func rightMouseDown(with event: NSEvent) { input(.cancel) }

  package override func keyDown(with event: NSEvent) {
    let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
    switch event.keyCode {
    case 53: input(.cancel)
    case 49: if !event.isARepeat { input(.space(down: true)) }
    case 36, 76: input(.confirm)
    case 123: input(.nudge(CGVector(dx: -step, dy: 0)))
    case 124: input(.nudge(CGVector(dx: step, dy: 0)))
    case 125: input(.nudge(CGVector(dx: 0, dy: step)))
    case 126: input(.nudge(CGVector(dx: 0, dy: -step)))
    default:
      if let choice = FilmSwitch(key: event.charactersIgnoringModifiers ?? ""), !event.isARepeat {
        choose(choice)
      }
    }
  }

  package override func keyUp(with event: NSEvent) {
    if event.keyCode == 49 { input(.space(down: false)) }
  }

  package override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
}
