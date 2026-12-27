package import AppKit
package import NookshotCore

/// What can be changed about a recording right before it starts.
package enum FilmSwitch: String, CaseIterable, Sendable {
  case gif
  case systemSound
  case microphone
  case pointer
  case clicks

  package init?(key: String) {
    guard let choice = Self.allCases.first(where: { $0.key == key.lowercased() }) else {
      return nil
    }
    self = choice
  }

  package var key: String {
    switch self {
    case .gif: "g"
    case .systemSound: "s"
    case .microphone: "m"
    case .pointer: "p"
    case .clicks: "c"
    }
  }

  package var label: String {
    switch self {
    case .gif: "GIF"
    case .systemSound: "System sound"
    case .microphone: "Microphone"
    case .pointer: "Pointer"
    case .clicks: "Clicks"
    }
  }

  func icon(isOn: Bool) -> Icon {
    switch self {
    case .gif: .gif
    case .systemSound: isOn ? .sound : .soundOff
    case .microphone: isOn ? .microphone : .microphoneOff
    case .pointer: .pointer
    case .clicks: .click
    }
  }
}

extension FilmOptions {
  package func isOn(_ choice: FilmSwitch) -> Bool {
    switch choice {
    case .gif: format == .gif
    case .systemSound: hasSystemSound
    case .microphone: hasMicrophone
    case .pointer: pointer
    case .clicks: clicks
    }
  }

  /// Whether the choice makes a difference.
  package func isPossible(_ choice: FilmSwitch) -> Bool {
    choice != .systemSound && choice != .microphone || format == .mp4
  }

  package mutating func toggle(_ choice: FilmSwitch) {
    guard isPossible(choice) else { return }
    switch choice {
    case .gif: format = format == .gif ? .mp4 : .gif
    case .systemSound: systemSound.toggle()
    case .microphone: microphone.toggle()
    case .pointer: pointer.toggle()
    case .clicks: clicks.toggle()
    }
  }
}

/// The choices on the overlay. Each has a key, and none takes the keyboard away from it.
package final class FilmBar: NSView {
  private var toggles: [FilmToggle] = []

  init(choose: @escaping (FilmSwitch) -> Void) {
    let cell = Theme.Size.choice
    let gap = Theme.Space.tiny
    let count = CGFloat(FilmSwitch.allCases.count)
    super.init(
      frame: CGRect(
        x: 0, y: 0, width: count * cell.width + (count + 1) * gap, height: cell.height + 2 * gap))
    wantsLayer = true
    layer?.backgroundColor = Theme.OnPicture.plate.cgColor
    layer?.cornerRadius = Theme.Radius.card
    for (index, choice) in FilmSwitch.allCases.enumerated() {
      let toggle = FilmToggle(choice) { choose(choice) }
      toggle.setFrameOrigin(CGPoint(x: gap + CGFloat(index) * (cell.width + gap), y: gap))
      addSubview(toggle)
      toggles.append(toggle)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var isFlipped: Bool { true }
  package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  package override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
  package override func mouseDown(with event: NSEvent) {}
  package override func mouseUp(with event: NSEvent) {}
  package override func mouseDragged(with event: NSEvent) {}

  func show(_ film: FilmOptions) {
    for toggle in toggles {
      toggle.show(isOn: film.isOn(toggle.choice), isPossible: film.isPossible(toggle.choice))
    }
  }
}

/// One choice: a symbol, and below it the key, both in the same places in every cell.
final class FilmToggle: NSView {
  let choice: FilmSwitch
  private let press: () -> Void
  private var isOn = false
  private var isPossible = true

  init(_ choice: FilmSwitch, press: @escaping () -> Void) {
    self.choice = choice
    self.press = press
    super.init(frame: CGRect(origin: .zero, size: Theme.Size.choice))
    toolTip = "\(choice.label)  \(choice.key.uppercased())"
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilityLabel(choice.label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }

  func show(isOn: Bool, isPossible: Bool) {
    self.isOn = isOn
    self.isPossible = isPossible
    needsDisplay = true
    setAccessibilityValue(isOn)
    setAccessibilityEnabled(isPossible)
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let main = Theme.Accent.main
    let color = isOn ? main.text : Theme.OnPicture.text.withAlphaComponent(isPossible ? 0.86 : 0.4)
    if isOn {
      let radius = Theme.Radius.card - Theme.Space.tiny
      context.addPath(
        CGPath.round(bounds, radius))
      context.setFillColor(main.fill.cgColor)
      context.fillPath()
    }
    choice.icon(isOn: isOn).draw(
      in: context,
      CGRect(x: 0, y: Theme.Space.tiny, width: bounds.width, height: Theme.Size.icon),
      color: color)
    Words(choice.key.uppercased(), Theme.Face.key, color).draw(
      in: context,
      CGRect(
        x: 0, y: Theme.Space.tiny + Theme.Size.icon, width: bounds.width, height: Theme.Space.medium
      )
    )
  }

  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {
    if bounds.contains(convert(event.locationInWindow, from: nil)) { press() }
  }

  override func accessibilityPerformPress() -> Bool {
    press()
    return true
  }
}
