import AppKit

/// A button that is drawn on a picture. The card below it follows the mouse, so that a drag may start on a button too.
final class CardButton: NSView {
  enum Kind {
    case text(String)
    case symbol(String, label: String)
  }

  let label: String
  private let action: () -> Void
  private let text = CATextLayer()

  var isHovered = false { didSet { if isHovered != oldValue { recolor() } } }
  var isPressed = false { didSet { if isPressed != oldValue { recolor() } } }

  init(_ kind: Kind, key: String, action: @escaping () -> Void) {
    self.action = action
    let size: CGSize
    switch kind {
    case .text(let title):
      label = title
      size = CGSize(width: Theme.Size.buttonWidth, height: Theme.Size.button)
    case .symbol(_, let title):
      label = title
      size = CGSize(width: Theme.Size.icon, height: Theme.Size.icon)
    }
    super.init(frame: CGRect(origin: .zero, size: size))
    wantsLayer = true
    layer?.cornerRadius = size.height / 2
    switch kind {
    case .text(let title): addText(title)
    case .symbol(let name, _): addSymbol(name)
    }
    recolor()
    toolTip = "\(label) \(key)"
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func accessibilityPerformPress() -> Bool {
    action()
    return true
  }

  func press() { action() }

  private func addText(_ title: String) {
    let font = Theme.Face.label
    let height = (title as NSString).size(withAttributes: [.font: font]).height.rounded(.up)
    text.string = title
    text.font = font
    text.fontSize = font.pointSize
    text.alignmentMode = .center
    text.foregroundColor = Theme.OnPicture.buttonText.cgColor
    text.frame = CGRect(
      x: 0, y: ((bounds.height - height) / 2).rounded(), width: bounds.width, height: height)
    layer?.addSublayer(text)
  }

  private func addSymbol(_ name: String) {
    let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
    let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
      .withSymbolConfiguration(configuration)
    let view = NSImageView(frame: bounds)
    view.image = symbol
    view.contentTintColor = Theme.OnPicture.buttonText
    view.setAccessibilityElement(false)
    addSubview(view)
  }

  private func recolor() {
    let color =
      isPressed
      ? Theme.OnPicture.buttonPressed
      : isHovered ? Theme.OnPicture.buttonHover : Theme.OnPicture.button
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer?.backgroundColor = color.cgColor
    CATransaction.commit()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    if let scale = host?.backingScaleFactor { text.contentsScale = scale }
  }
}
