import AppKit
import NookshotCore
import NookshotFilm

/// What lies below the moving picture: the strip, the times and the kind of file.
final class FilmControls: NSView {
  var play: () -> Void = {}
  var choose: (FilmChoice) -> Void = { _ in }

  private let playButton = NSButton()
  private let times = NSTextField(labelWithString: "")
  private let notice = NSTextField(labelWithString: "")
  private let format = NSSegmentedControl(
    labels: ["MP4", "GIF"], trackingMode: .selectOne, target: nil, action: nil)
  private let width = NSPopUpButton()
  private var choice: FilmChoice

  init(bar: TrimBar, choice: FilmChoice) {
    self.choice = choice
    super.init(frame: .zero)
    playButton.isBordered = false
    playButton.target = self
    playButton.action = #selector(playPressed)
    playButton.refusesFirstResponder = true
    times.font = Theme.Face.figures
    times.textColor = .secondaryLabelColor
    notice.font = Theme.Face.label
    notice.lineBreakMode = .byTruncatingMiddle
    format.target = self
    format.action = #selector(formatChosen)
    format.refusesFirstResponder = true
    format.setAccessibilityLabel("Format")
    width.isBordered = false
    width.font = Theme.Face.figures
    width.target = self
    width.action = #selector(widthChosen)
    width.refusesFirstResponder = true
    width.setAccessibilityLabel("Width")
    for view in [playButton, bar, times, notice, width, format] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    let side = Theme.Space.large
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: Theme.Size.filmBar),
      bar.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.medium),
      bar.heightAnchor.constraint(equalToConstant: Theme.Size.strip),
      bar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -side),
      bar.leadingAnchor.constraint(
        equalTo: playButton.trailingAnchor, constant: Theme.Space.small),
      playButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: side),
      playButton.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
      playButton.widthAnchor.constraint(equalToConstant: Theme.Size.icon + Theme.Space.tiny),
      playButton.heightAnchor.constraint(equalToConstant: Theme.Size.strip),
      times.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: Theme.Size.grip),
      times.centerYAnchor.constraint(
        equalTo: bottomAnchor, constant: -(Theme.Size.filmBar - Theme.Size.strip) / 2 + 6),
      format.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
      width.trailingAnchor.constraint(equalTo: format.leadingAnchor, constant: -Theme.Space.small),
      notice.centerXAnchor.constraint(equalTo: centerXAnchor),
      notice.leadingAnchor.constraint(
        greaterThanOrEqualTo: times.trailingAnchor, constant: Theme.Space.medium),
      notice.trailingAnchor.constraint(
        lessThanOrEqualTo: width.leadingAnchor, constant: -Theme.Space.medium),
    ])
    for view in [format, width, notice] as [NSView] {
      view.centerYAnchor.constraint(equalTo: times.centerYAnchor).isActive = true
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func show(_ choice: FilmChoice, film: Film, isPlaying: Bool) {
    self.choice = choice
    let range = choice.range
    let label = isPlaying ? "Pause" : "Play"
    if playButton.toolTip?.hasPrefix(label) != true {
      playButton.image = NSImage(
        systemSymbolName: isPlaying ? "pause.fill" : "play.fill", accessibilityDescription: label)?
        .withSymbolConfiguration(.init(pointSize: 16, weight: .medium))
      playButton.toolTip = "\(label)  Space"
      playButton.setAccessibilityLabel(label)
    }
    times.stringValue =
      "\(range.start.preciseClock) – \(range.end.preciseClock)   \(range.length.preciseClock)"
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
    notice.textColor = isProblem ? .systemRed : .secondaryLabelColor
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
