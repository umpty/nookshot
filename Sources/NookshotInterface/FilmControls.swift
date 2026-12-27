import AppKit
import NookshotCore
import NookshotFilm

/// What lies below the moving picture: the strip, and under its two ends what plays and what the file becomes.
final class FilmControls: NSView {
  static let height = Theme.Space.medium * 3 + Theme.Size.strip + Theme.Size.tool

  var play: () -> Void = {}
  var choose: (FilmChoice) -> Void = { _ in }

  private let playButton = ToolButton(.play, "Play", key: "Space", look: .action)
  private let pauseButton = ToolButton(.pause, "Pause", key: "Space", look: .action)
  private let times = ["Start", "End", "Length"].map { TimeLabel($0) }
  private let notice = NSTextField(labelWithString: "")
  private let format = NSSegmentedControl(
    labels: ["MP4", "GIF"], trackingMode: .selectOne, target: nil, action: nil)
  private let width = NSPopUpButton()
  private let bar: TrimBar
  private var choice: FilmChoice
  private var sides: [NSLayoutConstraint] = []

  /// The distance of what is seen to both sides of the window, which is that of its buttons.
  var margin: CGFloat = Theme.Space.large {
    didSet { for side in sides { side.constant = side.constant < 0 ? -margin : margin } }
  }

  init(bar: TrimBar, choice: FilmChoice) {
    self.bar = bar
    self.choice = choice
    super.init(frame: .zero)
    for button in [playButton, pauseButton] {
      button.target = self
      button.action = #selector(playPressed)
      button.refusesFirstResponder = true
    }
    notice.font = Theme.Face.label
    notice.lineBreakMode = .byTruncatingMiddle
    format.target = self
    format.action = #selector(formatChosen)
    format.refusesFirstResponder = true
    format.setAccessibilityLabel("Format")
    width.target = self
    width.action = #selector(widthChosen)
    width.refusesFirstResponder = true
    width.setAccessibilityLabel("Width")
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  private func build() {
    let row = [playButton, pauseButton, notice, width, format] + times as [NSView]
    for view in [bar] + row {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    let middle =
      Theme.Space.medium * 2 + Theme.Size.strip + Theme.Size.tool / 2
    for view in row {
      view.centerYAnchor.constraint(equalTo: topAnchor, constant: middle).isActive = true
    }
    // The symbol stands in a cell that is larger than it, so the cell begins further out.
    let inset = (Theme.Size.tool - Theme.Size.toolFace) / 2
    sides = [
      bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: margin),
      bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -margin),
    ]
    var before = playButton.trailingAnchor
    for time in times {
      time.leadingAnchor.constraint(equalTo: before, constant: Theme.Space.large).isActive = true
      before = time.trailingAnchor
    }
    NSLayoutConstraint.activate(
      sides + [
        heightAnchor.constraint(equalToConstant: Self.height),
        bar.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.medium),
        bar.heightAnchor.constraint(equalToConstant: Theme.Size.strip),
        playButton.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: -inset),
        pauseButton.leadingAnchor.constraint(equalTo: playButton.leadingAnchor),
        format.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
        width.trailingAnchor.constraint(
          equalTo: format.leadingAnchor, constant: -Theme.Space.small),
        notice.leadingAnchor.constraint(
          greaterThanOrEqualTo: before, constant: Theme.Space.large),
        notice.trailingAnchor.constraint(
          equalTo: width.leadingAnchor, constant: -Theme.Space.medium),
      ])
  }

  func show(_ choice: FilmChoice, film: Film, isPlaying: Bool) {
    self.choice = choice
    playButton.isHidden = isPlaying
    pauseButton.isHidden = !isPlaying
    let range = choice.range
    for (label, value) in zip(times, [range.start, range.end, range.length]) {
      label.show(value.preciseClock)
    }
    format.selectedSegment = choice.format == .mp4 ? 0 : 1
    width.isHidden = choice.format == .mp4
    fillWidths(film)
  }

  private func fillWidths(_ film: Film) {
    let widths = Set(FilmOptions.gifWidths.dropFirst() + [choice.gifWidth]).subtracting([0])
      .filter { CGFloat($0) < film.size.width }.sorted()
    let titles = widths.map { "\($0) px" } + ["\(Int(film.size.width)) px"]
    if width.itemTitles != titles {
      width.removeAllItems()
      width.addItems(withTitles: titles)
      for (item, value) in zip(width.itemArray, widths + [0]) { item.tag = value }
    }
    if !width.selectItem(withTag: choice.gifWidth) { width.selectItem(withTag: 0) }
  }

  func say(_ text: String, isProblem: Bool) {
    notice.stringValue = text
    notice.textColor = isProblem ? Theme.Window.problem : .secondaryLabelColor
  }

  var noticeText: String { notice.stringValue }

  @objc private func playPressed() { play() }

  @objc private func formatChosen() {
    choice.format = format.selectedSegment == 0 ? .mp4 : .gif
    choose(choice)
  }

  @objc private func widthChosen() {
    choice.gifWidth = width.selectedTag()
    choose(choice)
  }
}

/// A time with its name before it.
private final class TimeLabel: NSView {
  private let name: String
  private var value = ""

  init(_ name: String) {
    self.name = name
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.staticText)
    setAccessibilityLabel(name)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }

  private var parts: (Words, Words) {
    (
      Words(name, Theme.Face.label, .secondaryLabelColor),
      Words(value, Theme.Face.figures, .labelColor)
    )
  }

  override var intrinsicContentSize: NSSize {
    let (name, value) = parts
    return NSSize(
      width: name.width + Theme.Space.tiny + value.width, height: Theme.Size.control)
  }

  func show(_ value: String) {
    guard value != self.value else { return }
    self.value = value
    setAccessibilityValue(value)
    invalidateIntrinsicContentSize()
    needsDisplay = true
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let (name, value) = parts
    name.draw(in: context, bounds, .left)
    value.draw(in: context, bounds, .right)
  }
}
