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

  func symbol(isOn: Bool) -> String? {
    switch self {
    case .gif: nil
    case .systemSound: isOn ? "speaker.wave.2.fill" : "speaker.slash.fill"
    case .microphone: isOn ? "mic.fill" : "mic.slash.fill"
    case .pointer: "cursorarrow"
    case .clicks: "cursorarrow.click"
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
final class FilmBar: NSView {
  private var toggles: [FilmToggle] = []

  init(choose: @escaping (FilmSwitch) -> Void) {
    let step = Theme.Size.titleBar
    let count = CGFloat(FilmSwitch.allCases.count)
    super.init(
      frame: CGRect(
        x: 0, y: 0, width: count * step + (count + 1) * Theme.Space.tiny,
        height: Theme.Size.bar + 2 * Theme.Space.tiny))
    wantsLayer = true
    layer?.backgroundColor = Theme.OnPicture.tag.cgColor
    layer?.cornerRadius = Theme.Radius.card
    for (index, choice) in FilmSwitch.allCases.enumerated() {
      let toggle = FilmToggle(choice) { choose(choice) }
      toggle.setFrameOrigin(
        CGPoint(
          x: Theme.Space.tiny + CGFloat(index) * (step + Theme.Space.tiny), y: Theme.Space.tiny))
      addSubview(toggle)
      toggles.append(toggle)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
  override func mouseDown(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}

  func show(_ film: FilmOptions) {
    for toggle in toggles {
      toggle.show(isOn: film.isOn(toggle.choice), isPossible: film.isPossible(toggle.choice))
    }
  }
}

/// One choice, with its key below it.
final class FilmToggle: NSView {
  let choice: FilmSwitch
  private let press: () -> Void
  private let image = NSImageView()
  private let word = NSTextField(labelWithString: "")
  private let key = NSTextField(labelWithString: "")

  init(_ choice: FilmSwitch, press: @escaping () -> Void) {
    self.choice = choice
    self.press = press
    super.init(
      frame: CGRect(x: 0, y: 0, width: Theme.Size.titleBar, height: Theme.Size.bar))
    wantsLayer = true
    layer?.cornerRadius = Theme.Radius.small + 2
    let upper = CGRect(
      x: 0, y: Theme.Space.large, width: bounds.width, height: Theme.Size.icon - Theme.Space.tiny)
    image.frame = upper
    word.frame = upper
    word.font = Theme.Face.label
    word.alignment = .center
    word.stringValue = choice.symbol(isOn: true) == nil ? choice.label : ""
    key.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Theme.Space.large)
    key.font = Theme.Face.key
    key.alignment = .center
    key.stringValue = choice.key.uppercased()
    for view in [image, word, key] as [NSView] {
      view.setAccessibilityElement(false)
      addSubview(view)
    }
    toolTip = "\(choice.label)  \(choice.key.uppercased())"
    setAccessibilityElement(true)
    setAccessibilityRole(.checkBox)
    setAccessibilityLabel(choice.label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func show(isOn: Bool, isPossible: Bool) {
    if let symbol = choice.symbol(isOn: isOn) {
      image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .medium))
    }
    let color = isOn ? Theme.OnPicture.buttonText : Theme.OnPicture.off
    image.contentTintColor = color
    word.textColor = color
    key.textColor = color
    alphaValue = isPossible ? 1 : 0.4
    layer?.backgroundColor = isOn ? Theme.OnPicture.button.cgColor : nil
    setAccessibilityValue(isOn)
    setAccessibilityEnabled(isPossible)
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
