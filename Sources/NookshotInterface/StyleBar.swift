import AppKit
import NookshotCore

/// Colour, thickness and zoom below the picture. While cropping, the size and the way out.
final class StyleBar: NSView {
  var chooseInk: (Ink) -> Void = { _ in }
  var chooseThickness: (Thickness) -> Void = { _ in }
  var chooseZoom: (CGFloat?) -> Void = { _ in }
  var endCrop: (Bool) -> Void = { _ in }

  private static let zooms: [CGFloat] = [0.5, 1, 2, 4]

  private let inks = Ink.allCases.map { Choice(.ink($0)) }
  private let thicknesses = Thickness.allCases.map { Choice(.thickness($0)) }
  private let zoom = ZoomButton(frame: .zero, pullsDown: true)
  private let notice = NSTextField(labelWithString: "")
  private let size = NSTextField(labelWithString: "")
  private let cancel = ToolButton(nil, "Cancel", key: "Esc", look: .word)
  private let crop = ToolButton(nil, "Crop", key: "↩", look: .main)
  private let styles: Row
  private let cropping = NSStackView()
  private var left: NSLayoutConstraint?
  private var right: NSLayoutConstraint?

  init() {
    styles = Row([inks, thicknesses], label: "Style")
    super.init(frame: .zero)
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// The distance of what is seen to both sides of the window, which is that of its buttons.
  var margin: CGFloat = Theme.Space.large {
    didSet {
      left?.constant = margin
      right?.constant = -margin
      needsLayout = true
    }
  }

  private func build() {
    for choice in inks + thicknesses {
      choice.target = self
      choice.action = #selector(chosen)
    }
    size.font = Theme.Face.figures
    size.textColor = .secondaryLabelColor
    cancel.target = self
    cancel.action = #selector(cancelCrop)
    crop.target = self
    crop.action = #selector(confirmCrop)
    for view in [size, cancel, crop] as [NSView] { cropping.addArrangedSubview(view) }
    // The cells of the buttons are larger than what is seen of them.
    cropping.spacing = Theme.Space.small - (Theme.Size.tool - Theme.Size.toolFace)
    cropping.setCustomSpacing(Theme.Space.medium, after: size)

    zoom.isBordered = false
    zoom.setAccessibilityLabel("Zoom")
    notice.font = Theme.Face.label
    notice.lineBreakMode = .byTruncatingMiddle
    for view in [styles, cropping, notice, zoom] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
      view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    }
    let left = styles.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin)
    let right = zoom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin)
    self.left = left
    self.right = right
    NSLayoutConstraint.activate([
      left, right,
      cropping.leadingAnchor.constraint(equalTo: styles.leadingAnchor),
      notice.trailingAnchor.constraint(equalTo: zoom.leadingAnchor, constant: -Theme.Space.medium),
      notice.leadingAnchor.constraint(
        greaterThanOrEqualTo: styles.trailingAnchor, constant: Theme.Space.medium),
      heightAnchor.constraint(equalToConstant: Theme.Size.bar),
    ])
    fillZoomMenu("100%")
  }

  func show(_ editor: Editor, zoom value: CGFloat) {
    let isCropping = editor.tool == .crop
    styles.isHidden = isCropping
    cropping.isHidden = !isCropping
    if let area = editor.pendingCrop {
      size.stringValue = "\(Int(area.width)) × \(Int(area.height))"
    }
    let tool = editor.styledTool
    for choice in inks {
      choice.isEnabled = tool.hasInk
      choice.isChosen = tool.hasInk && choice.kind == .ink(editor.style.ink)
    }
    for choice in thicknesses {
      choice.isEnabled = tool.hasThickness
      choice.isChosen = tool.hasThickness && choice.kind == .thickness(editor.style.thickness)
    }
    fillZoomMenu("\(Int((value * 100).rounded()))%")
  }

  func say(_ text: String, isProblem: Bool) {
    notice.stringValue = text
    notice.textColor = isProblem ? Theme.Window.problem : .secondaryLabelColor
  }

  var noticeText: String { notice.stringValue }

  private func fillZoomMenu(_ title: String) {
    guard zoom.itemTitles.first != title else { return }
    zoom.removeAllItems()
    zoom.addItem(withTitle: title)
    zoom.invalidateIntrinsicContentSize()
    zoom.needsDisplay = true
    let fit = NSMenuItem(title: "Fit", action: #selector(zoomChosen), keyEquivalent: "0")
    let steps = Self.zooms.map { value in
      let item = NSMenuItem(
        title: "\(Int(value * 100))%", action: #selector(zoomChosen),
        keyEquivalent: value == 1 ? "1" : "")
      item.representedObject = value
      return item
    }
    for item in [fit] + steps {
      item.target = self
      zoom.menu?.addItem(item)
    }
  }

  @objc private func chosen(_ sender: Choice) {
    switch sender.kind {
    case .ink(let ink): chooseInk(ink)
    case .thickness(let thickness): chooseThickness(thickness)
    }
  }

  @objc private func zoomChosen(_ sender: NSMenuItem) {
    chooseZoom(sender.representedObject as? CGFloat)
  }

  @objc private func cancelCrop() { endCrop(false) }

  @objc private func confirmCrop() { endCrop(true) }
}

/// Says how large the picture is shown. What is seen ends where the button ends, which the one of the system does not.
final class ZoomButton: NSPopUpButton {
  private static let arrowScale: CGFloat = 0.8
  /// From the edge of the square of the arrow to the arrow.
  private static let arrowInset: CGFloat = 6 * arrowScale

  private var words: Words {
    Words(itemTitles.first ?? "", Theme.Face.figures, .labelColor)
  }

  private static var arrowWidth: CGFloat { Theme.Size.icon * arrowScale }

  override var isFlipped: Bool { true }
  override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
  override var intrinsicContentSize: NSSize {
    NSSize(
      width: words.width + Self.arrowWidth - Self.arrowInset, height: Theme.Size.control)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    words.draw(in: context, bounds, .left)
    let arrow = CGRect(
      x: bounds.maxX - Self.arrowWidth + Self.arrowInset, y: 0, width: Self.arrowWidth,
      height: bounds.height)
    Icon.unfold.draw(in: context, arrow, color: .labelColor, scale: Self.arrowScale)
  }
}

/// One colour or one thickness. It is a radio button for everybody who does not see it.
final class Choice: NSButton {
  enum Kind: Equatable {
    case ink(Ink)
    case thickness(Thickness)
  }

  let kind: Kind
  var isChosen = false {
    didSet {
      setAccessibilityValue(isChosen)
      if isChosen != oldValue { needsDisplay = true }
    }
  }

  init(_ kind: Kind) {
    self.kind = kind
    super.init(frame: CGRect(x: 0, y: 0, width: Theme.Size.control, height: Theme.Size.control))
    title = ""
    isBordered = false
    setButtonType(.momentaryChange)
    switch kind {
    case .ink(let ink):
      toolTip = "\(ink.label)  \((Ink.allCases.firstIndex(of: ink) ?? 0) + 1)"
      setAccessibilityLabel(ink.label)
    case .thickness(let value):
      toolTip = "\(value.label)  [ ]"
      setAccessibilityLabel(value.label)
    }
    setAccessibilityRole(.radioButton)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: NSSize { frame.size }

  private func circle(_ diameter: CGFloat) -> CGRect {
    CGRect(
      x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2, width: diameter,
      height: diameter)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    context.setAlpha(isEnabled ? 1 : 0.3)
    switch kind {
    case .ink(let ink):
      let area = circle(Theme.Size.swatch)
      context.setFillColor(ink.color)
      context.fillEllipse(in: area)
      let half = context.pixel / 2
      context.setStrokeColor(Theme.Window.edge.cgColor)
      context.setLineWidth(2 * half)
      context.strokeEllipse(in: area.insetBy(dx: half, dy: half))
    case .thickness(let value):
      context.setFillColor(NSColor.labelColor.cgColor)
      context.fillEllipse(in: circle(2 + 2 * CGFloat(value.rawValue)))
    }
    guard isChosen else { return }
    // The same ring with the same gap for a colour and for a thickness.
    context.setStrokeColor(NSColor.labelColor.cgColor)
    context.setLineWidth(Theme.Line.strong)
    context.strokeEllipse(in: bounds.insetBy(dx: Theme.Line.strong / 2, dy: Theme.Line.strong / 2))
  }

  override var focusRingMaskBounds: NSRect { bounds }
  override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds).fill() }
}
