import AppKit
import NookshotCore

/// One cell of a tool bar. What is seen of it is a little smaller than what can be clicked.
class ToolButton: NSButton {
  enum Look {
    /// Holds one of several, which has the accent when it is chosen.
    case tool
    /// Does something. With the accent, and its name beside the symbol, it is the main one.
    case action
    case main
    /// Has only a name, and a ground of its own.
    case word
  }

  let icon: Icon?
  private let look: Look
  private var isInside = false

  var isChosen = false {
    didSet {
      setAccessibilityValue(isChosen)
      if isChosen != oldValue { needsDisplay = true }
    }
  }

  init(_ icon: Icon?, _ label: String, key: String, look: Look) {
    self.icon = icon
    self.look = look
    super.init(frame: .zero)
    title = label
    isBordered = false
    setButtonType(.momentaryChange)
    toolTip = key.isEmpty ? label : "\(label)  \(key)"
    setAccessibilityLabel(label)
    if look == .tool { setAccessibilityRole(.radioButton) }
    setFrameSize(intrinsicContentSize)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  private var words: Words { Words(title, Self.wordFont, colors.text) }
  private static let wordFont = NSFont.systemFont(ofSize: 13, weight: .medium)

  override var intrinsicContentSize: NSSize {
    let side = Theme.Size.tool
    if icon == nil {
      return NSSize(
        width: words.width + 2 * Theme.Space.medium + side - Theme.Size.toolFace, height: side)
    }
    guard look == .main else { return NSSize(width: side, height: side) }
    return NSSize(
      width: (Theme.Size.icon + words.width + Theme.Space.wide + Theme.Space.tiny).rounded(.up),
      height: side)
  }

  override var isFlipped: Bool { true }
  override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

  private var face: CGRect {
    let inset = (Theme.Size.tool - Theme.Size.toolFace) / 2
    return bounds.insetBy(dx: inset, dy: inset)
  }

  private var colors: (plate: NSColor?, text: NSColor) {
    let isDown = isHighlighted
    switch look {
    case .main:
      let state: CardButton.State = isDown ? .pressed : isInside ? .hovered : .normal
      let (fill, text) = Theme.Accent.main(state, in: effectiveAppearance.isDark)
      return (fill, text)
    case .word:
      let plate =
        isDown ? Theme.Window.held : isInside ? Theme.Window.pressed : Theme.Window.hover
      return (plate, .labelColor)
    case .tool where isChosen:
      let (fill, text) = Theme.Accent.main(.normal, in: effectiveAppearance.isDark)
      return (fill, text)
    default:
      let plate = isDown ? Theme.Window.pressed : isInside ? Theme.Window.hover : nil
      return (plate, isEnabled ? .labelColor : .tertiaryLabelColor)
    }
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let (plate, text) = colors
    if let plate {
      let radius = Theme.Radius.control
      context.addPath(
        CGPath.round(face, radius))
      context.setFillColor(plate.cgColor)
      context.fillPath()
    }
    guard let icon else { return words.draw(in: context, face) }
    guard look == .main else { return icon.draw(in: context, face, color: text) }
    var room = face.insetBy(dx: Theme.Space.small, dy: 0)
    icon.draw(
      in: context, CGRect(x: room.minX, y: 0, width: Theme.Size.icon, height: bounds.height),
      color: text)
    room.origin.x += Theme.Size.icon + Theme.Space.tiny
    room.size.width -= Theme.Size.icon + Theme.Space.tiny
    words.draw(in: context, room, .left)
  }

  override var focusRingMaskBounds: NSRect { face }
  override func drawFocusRingMask() {
    NSBezierPath(
      roundedRect: face, xRadius: Theme.Radius.control, yRadius: Theme.Radius.control
    ).fill()
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
        owner: self))
  }

  override func mouseEntered(with event: NSEvent) { setInside(true) }
  override func mouseExited(with event: NSEvent) { setInside(false) }

  func setInside(_ inside: Bool) {
    isInside = inside
    needsDisplay = true
  }
}
