import AppKit
import NookshotCore

/// Colour, thickness and zoom below the picture. While cropping, the size and the way out.
final class StyleBar: NSView {
  var chooseInk: (Ink) -> Void = { _ in }
  var chooseThickness: (Thickness) -> Void = { _ in }
  var chooseZoom: (CGFloat?) -> Void = { _ in }
  var endCrop: (Bool) -> Void = { _ in }

  private static let zooms: [CGFloat] = [0.5, 1, 2, 4]

  private let swatches = Ink.allCases.map { Swatch(ink: $0) }
  private let thickness = NSSegmentedControl()
  private let zoom = NSPopUpButton(frame: .zero, pullsDown: true)
  private let notice = NSTextField(labelWithString: "")
  private let size = NSTextField(labelWithString: "")
  private let cancel = NSButton(title: "Cancel", target: nil, action: nil)
  private let crop = NSButton(title: "Crop", target: nil, action: nil)
  private let styles = NSStackView()
  private let cropping = NSStackView()

  init() {
    super.init(frame: .zero)
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  private func build() {
    for swatch in swatches {
      swatch.target = self
      swatch.action = #selector(inkChosen)
      styles.addArrangedSubview(swatch)
    }
    thickness.segmentCount = Thickness.allCases.count
    thickness.trackingMode = .selectOne
    thickness.target = self
    thickness.action = #selector(thicknessChosen)
    thickness.setAccessibilityLabel("Thickness")
    for (index, value) in Thickness.allCases.enumerated() {
      thickness.setImage(Self.image(of: value), forSegment: index)
      thickness.setToolTip("\(value.label)  [ ]", forSegment: index)
    }
    styles.addArrangedSubview(thickness)
    styles.setCustomSpacing(Theme.Space.large, after: swatches[swatches.count - 1])
    styles.spacing = Theme.Space.small

    size.font = Theme.Face.figures
    size.textColor = .secondaryLabelColor
    cancel.target = self
    cancel.action = #selector(cancelCrop)
    crop.target = self
    crop.action = #selector(confirmCrop)
    crop.bezelColor = .controlAccentColor
    for view in [size, cancel, crop] as [NSView] { cropping.addArrangedSubview(view) }
    cropping.spacing = Theme.Space.small

    zoom.isBordered = false
    zoom.font = Theme.Face.figures
    zoom.setAccessibilityLabel("Zoom")
    notice.font = Theme.Face.label
    notice.lineBreakMode = .byTruncatingMiddle
    for view in [styles, cropping, notice, zoom] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
      view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      styles.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.large),
      cropping.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.large),
      zoom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.medium),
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
    for swatch in swatches {
      swatch.isEnabled = tool.hasInk
      swatch.isChosen = tool.hasInk && swatch.ink == editor.style.ink
    }
    thickness.isEnabled = tool.hasThickness
    thickness.selectedSegment = tool.hasThickness ? editor.style.thickness.rawValue - 1 : -1
    fillZoomMenu("\(Int((value * 100).rounded()))%")
  }

  func say(_ text: String, isProblem: Bool) {
    notice.stringValue = text
    notice.textColor = isProblem ? .systemRed : .secondaryLabelColor
  }

  var noticeText: String { notice.stringValue }

  private func fillZoomMenu(_ title: String) {
    guard zoom.itemTitles.first != title else { return }
    zoom.removeAllItems()
    zoom.addItem(withTitle: title)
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

  private static func image(of thickness: Thickness) -> NSImage {
    let side = Theme.Size.swatch
    let diameter = 3 + 2.5 * CGFloat(thickness.rawValue)
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
      NSColor.black.setFill()
      NSBezierPath(
        ovalIn: NSRect(
          x: bounds.midX - diameter / 2, y: bounds.midY - diameter / 2, width: diameter,
          height: diameter)
      ).fill()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = thickness.label
    return image
  }

  @objc private func inkChosen(_ sender: Swatch) { chooseInk(sender.ink) }

  @objc private func thicknessChosen() {
    if let value = Thickness(rawValue: thickness.selectedSegment + 1) { chooseThickness(value) }
  }

  @objc private func zoomChosen(_ sender: NSMenuItem) {
    chooseZoom(sender.representedObject as? CGFloat)
  }

  @objc private func cancelCrop() { endCrop(false) }

  @objc private func confirmCrop() { endCrop(true) }
}

/// One colour. It is a radio button for everybody who does not see it.
final class Swatch: NSButton {
  let ink: Ink
  var isChosen = false {
    didSet {
      setAccessibilityValue(isChosen)
      if isChosen != oldValue { needsDisplay = true }
    }
  }

  init(ink: Ink) {
    self.ink = ink
    super.init(frame: .zero)
    title = ""
    isBordered = false
    setButtonType(.momentaryChange)
    toolTip = "\(ink.label)  \((Ink.allCases.firstIndex(of: ink) ?? 0) + 1)"
    setAccessibilityRole(.radioButton)
    setAccessibilityLabel(ink.label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: NSSize {
    NSSize(width: Theme.Size.button, height: Theme.Size.button)
  }

  override func draw(_ dirtyRect: NSRect) {
    let side = Theme.Size.swatch
    let area = NSRect(
      x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    let circle = NSBezierPath(ovalIn: area)
    (NSColor(cgColor: ink.color) ?? .clear).withAlphaComponent(isEnabled ? 1 : 0.25).setFill()
    circle.fill()
    NSColor.tertiaryLabelColor.setStroke()
    circle.lineWidth = Theme.Size.line
    circle.stroke()
    guard isChosen else { return }
    let ring = NSBezierPath(ovalIn: area.insetBy(dx: -3, dy: -3))
    ring.lineWidth = Theme.Size.focus
    NSColor.labelColor.setStroke()
    ring.stroke()
  }

  override var focusRingMaskBounds: NSRect { bounds }
  override func drawFocusRingMask() { NSBezierPath(ovalIn: bounds).fill() }
}
