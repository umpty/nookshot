package import AppKit
package import NookshotCore

/// All captures of the history, in a window.
@MainActor
package final class Library: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate,
  NSWindowDelegate
{
  private static let cell = NSUserInterfaceItemIdentifier("capture")

  package let window: NSWindow
  private let grid = CaptureGrid()
  private let layout = NSCollectionViewFlowLayout()
  private let empty = NSTextField(labelWithString: "No captures")
  private let thumbnails: Thumbnails
  package private(set) var entries: [History.Entry] = []
  private var isClosed = false

  package var open: (History.Entry) -> Void = { _ in }
  package var delete: (History.Entry) -> Void = { _ in }
  /// Asks whether the selected captures may be deleted.
  package var confirmDelete: (NSWindow, Int) async -> Bool = NSAlert.confirmDelete

  package init(thumbnails: Thumbnails) {
    self.thumbnails = thumbnails
    window = NSWindow(
      contentRect: CGRect(origin: .zero, size: Theme.Size.library),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    super.init()
    window.title = "Captures"
    window.isReleasedWhenClosed = false
    window.contentMinSize = Theme.Size.libraryLeast
    window.delegate = self
    let ring = Theme.Size.ringRoom
    let margin = Theme.Space.large - ring
    layout.itemSize = CaptureItem.size
    layout.minimumInteritemSpacing = Theme.Space.large - 2 * ring
    layout.minimumLineSpacing = Theme.Space.wide - 2 * ring
    layout.sectionInset = NSEdgeInsets(top: margin, left: margin, bottom: margin, right: margin)
    grid.collectionViewLayout = layout
    grid.register(CaptureItem.self, forItemWithIdentifier: Self.cell)
    grid.dataSource = self
    grid.delegate = self
    grid.isSelectable = true
    grid.allowsMultipleSelection = true
    grid.backgroundColors = [.clear]
    grid.open = { [weak self] in self?.openSelected() }
    grid.remove = { [weak self] in self?.deleteSelected() }
    grid.setAccessibilityLabel("Captures")
    let scroll = NSScrollView()
    scroll.documentView = grid
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    let content = NSView()
    for view in [scroll, empty] {
      view.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(view)
    }
    empty.textColor = .secondaryLabelColor
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: content.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      empty.centerXAnchor.constraint(equalTo: content.centerXAnchor),
      empty.centerYAnchor.constraint(equalTo: content.centerYAnchor),
    ])
    window.contentView = content
    window.initialFirstResponder = grid
  }

  /// Shows `entries`, which come when something changed.
  package func show(_ entries: [History.Entry]) {
    self.entries = entries.filter { !$0.isUnfinished }
    empty.isHidden = !self.entries.isEmpty
    // Without a window on the screen nothing has to be drawn yet.
    if window.isVisible { grid.reloadData() }
  }

  /// Has to come before the window does. It cannot wait for the keyboard, which the system may keep from the window.
  package func appear() {
    isClosed = false
    grid.reloadData()
  }

  /// Nobody sees the pictures any more, and those of a long history take a lot of memory.
  package func windowWillClose(_ notification: Notification) {
    isClosed = true
    grid.reloadData()
    thumbnails.forget(PreviewSize.small.card)
  }

  private var selected: [History.Entry] {
    grid.selectionIndexPaths.map(\.item).sorted().compactMap {
      entries.indices.contains($0) ? entries[$0] : nil
    }
  }

  /// Whether every capture that can be seen has its picture. A damaged one never gets any.
  package var isDrawn: Bool {
    let damaged = Set(entries.filter(\.isDamaged).map(\.id))
    return grid.visibleItems().allSatisfy { item in
      guard let item = item as? CaptureItem, let id = item.shown else { return false }
      return item.picture != nil || damaged.contains(id)
    }
  }

  package func select(_ ids: Set<UUID>) {
    isClosed = false
    grid.reloadData()
    let paths = entries.indices.filter { ids.contains(entries[$0].id) }.map {
      IndexPath(item: $0, section: 0)
    }
    grid.selectionIndexPaths = Set(paths)
  }

  package func openSelected() { for entry in selected { open(entry) } }

  package func deleteSelected() {
    let chosen = selected
    guard !chosen.isEmpty else { return }
    Task { if await confirmDelete(window, chosen.count) { for entry in chosen { delete(entry) } } }
  }

  package func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int
  { isClosed ? 0 : entries.count }

  package func collectionView(
    _ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath
  ) -> NSCollectionViewItem {
    let item = view.makeItem(withIdentifier: Self.cell, for: path)
    guard let item = item as? CaptureItem, entries.indices.contains(path.item) else { return item }
    let entry = entries[path.item]
    let size = PreviewSize.small.card
    item.show(entry, picture: thumbnails.known(entry, size))
    if item.picture == nil, !entry.isDamaged {
      Task {
        let picture = await thumbnails.picture(of: entry, size)
        if isClosed { return thumbnails.forget(size) }
        if item.shown == entry.id { item.show(entry, picture: picture) }
      }
    }
    return item
  }
}

/// Hears the keys of a list.
private final class CaptureGrid: NSCollectionView {
  var open: () -> Void = {}
  var remove: () -> Void = {}

  override func keyDown(with event: NSEvent) {
    switch event.keyCode {
    case 36, 76: open()
    case 51, 117: remove()
    default: super.keyDown(with: event)
    }
  }

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    if flags == .command, event.keyCode == 51 {
      remove()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  override func mouseDown(with event: NSEvent) {
    super.mouseDown(with: event)
    if event.clickCount == 2 { open() }
  }
}

/// One capture in the list, with when it was taken and what it is.
final class CaptureItem: NSCollectionViewItem {
  static let size = CGSize(
    width: PreviewSize.small.card.width + 2 * Theme.Size.ringRoom,
    height: PreviewSize.small.card.height + Theme.Space.small + 2 * Theme.Space.large
      + 2 * Theme.Size.ringRoom)

  private let cell = CaptureCell(frame: CGRect(origin: .zero, size: CaptureItem.size))
  private(set) var shown: UUID?
  var picture: CGImage? { cell.picture }

  override func loadView() { view = cell }

  override var isSelected: Bool { didSet { cell.isChosen = isSelected } }

  override func prepareForReuse() {
    super.prepareForReuse()
    shown = nil
    cell.clear()
  }

  func show(_ entry: History.Entry, picture: CGImage?) {
    shown = entry.id
    cell.show(entry, picture)
  }
}

private final class CaptureCell: NSView {
  private var entry: History.Entry?
  private(set) var picture: CGImage?
  var isChosen = false { didSet { needsDisplay = true } }

  override var isFlipped: Bool { true }

  func clear() {
    entry = nil
    picture = nil
    needsDisplay = true
  }

  func show(_ entry: History.Entry, _ picture: CGImage?) {
    self.entry = entry
    self.picture = picture
    needsDisplay = true
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    setAccessibilityLabel("\(entry.kind), \(entry.time)")
  }

  override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, let entry else { return }
    let ring = Theme.Size.ringRoom
    let area = CGRect(origin: CGPoint(x: ring, y: ring), size: PreviewSize.small.card)
    let radius = Theme.Radius.card
    if let picture {
      context.drawCard(
        picture, in: area, radius: radius, shadow: isChosen ? nil : Theme.Window.cardShadow)
    } else {
      context.addPath(
        CGPath.round(area, radius))
      context.setFillColor(Theme.Window.hover.cgColor)
      context.fillPath()
      if entry.isDamaged { Icon.warning.draw(in: context, area, color: .secondaryLabelColor) }
    }
    if isChosen {
      let line = Theme.Line.chosen
      let out = ring - line / 2
      context.addPath(CGPath.round(area.insetBy(dx: -out, dy: -out), radius + out))
      context.setStrokeColor(Theme.Accent.fill.cgColor)
      context.setLineWidth(line)
      context.strokePath()
    }
    let line = Theme.Space.large
    let first = CGRect(
      x: area.minX, y: area.maxY + Theme.Space.small, width: area.width, height: line)
    Words(entry.time, Theme.Face.figures, .labelColor).draw(in: context, first, .left)
    Words(entry.kind, Theme.Face.label, .secondaryLabelColor, width: area.width).draw(
      in: context, first.offsetBy(dx: 0, dy: line), .left)
  }
}
