package import AppKit

/// A button that is drawn on a picture. The card below it follows the mouse, so that a drag may start on a button too.
package final class CardButton: NSView {
  package enum Face {
    case word(String)
    case icon(Icon, label: String)
  }

  package enum State: CaseIterable {
    case normal
    case hovered
    case pressed
  }

  let label: String
  private let face: Face
  private let isMain: Bool
  private let isDangerous: Bool
  private let action: () -> Void

  package var state = State.normal { didSet { if state != oldValue { needsDisplay = true } } }

  /// The `isMain` one is what most people want most of the time.
  package init(
    _ face: Face, key: String, isMain: Bool = false, isDangerous: Bool = false,
    action: @escaping () -> Void
  ) {
    self.face = face
    self.isMain = isMain
    self.isDangerous = isDangerous
    self.action = action
    switch face {
    case .word(let title), .icon(_, let title): label = title
    }
    super.init(
      frame: CGRect(x: 0, y: 0, width: Theme.Size.control, height: Theme.Size.control))
    wantsLayer = true
    toolTip = "\(label)  \(key)"
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var isFlipped: Bool { true }
  package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  package override func accessibilityPerformPress() -> Bool {
    action()
    return true
  }

  func press() { action() }

  /// The colours of a state. The main button has the accent, a dangerous one shows it before it is pressed.
  package static func colors(_ state: State, isMain: Bool, isDangerous: Bool)
    -> (plate: NSColor, text: NSColor)
  {
    if isMain {
      let (fill, text) = Theme.Accent.main
      let shifted: NSColor =
        switch state {
        case .normal: fill
        case .hovered:
          fill.blended(withFraction: 0.14, of: text == .white ? .black : .white) ?? fill
        case .pressed:
          fill.blended(withFraction: 0.32, of: text == .white ? .black : .white) ?? fill
        }
      return (shifted, text)
    }
    let plate: NSColor =
      switch state {
      case .normal: Theme.OnPicture.plate
      case .hovered: isDangerous ? Theme.OnPicture.danger : Theme.OnPicture.plateHover
      case .pressed:
        isDangerous
          ? Theme.OnPicture.danger.blended(withFraction: 0.3, of: .black) ?? Theme.OnPicture.danger
          : Theme.OnPicture.platePressed
      }
    return (plate, Theme.OnPicture.text)
  }

  package override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let (plate, text) = Self.colors(state, isMain: isMain, isDangerous: isDangerous)
    context.fillPlate(bounds, plate)
    switch face {
    case .word(let title): Words(title, Theme.Face.label, text).draw(in: context, bounds)
    case .icon(let icon, _): icon.draw(in: context, bounds, color: text, scale: 0.8)
    }
  }
}
