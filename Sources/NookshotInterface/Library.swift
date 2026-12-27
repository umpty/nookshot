package import AppKit
package import NookshotCore
import NookshotFilm

/// All captures of the history, in a window.
@MainActor
package final class Library: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate,
  NSWindowDelegate
{
  private static let cell = NSUserInterfaceItemIdentifier("capture")

  package let window: NSWindow
  private let history: History
  private let grid = CaptureGrid()
  private let layout = NSCollectionViewFlowLayout()
  private let empty = NSTextField(labelWithString: "No captures")
  private let pictures = NSCache<NSUUID, NSImage>()
  package private(set) var entries: [History.Entry] = []

  package var open: (History.Entry) -> Void = { _ in }
  package var delete: (History.Entry) -> Void = { _ in }
  /// Asks whether the selected captures may be deleted.
  package var confirmDelete: (NSWindow, Int) async -> Bool = NSAlert.confirmDelete

  package init(history: History) {
    self.history = history
    window = NSWindow(
      contentRect: CGRect(origin: .zero, size: Theme.Size.library),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    super.init()
    window.title = "Captures"
    window.isReleasedWhenClosed = false
    window.contentMinSize = Theme.Size.libraryLeast
    window.delegate = self
    let margin = Theme.Space.large
    layout.itemSize = CaptureItem.size
    layout.minimumInteritemSpacing = Theme.Space.medium
    layout.minimumLineSpacing = Theme.Space.large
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

  package func windowDidBecomeKey(_ notification: Notification) { grid.reloadData() }

  private var selected: [History.Entry] {
    grid.selectionIndexPaths.map(\.item).sorted().compactMap {
      entries.indices.contains($0) ? entries[$0] : nil
    }
  }

  /// Whether every capture that can be seen has its picture.
  package var isDrawn: Bool {
    grid.visibleItems().allSatisfy { ($0 as? CaptureItem)?.picture != nil }
  }

  package func select(_ ids: Set<UUID>) {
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
  { entries.count }

  package func collectionView(
    _ view: NSCollectionView, itemForRepresentedObjectAt path: IndexPath
  ) -> NSCollectionViewItem {
    let item = view.makeItem(withIdentifier: Self.cell, for: path)
    guard let item = item as? CaptureItem, entries.indices.contains(path.item) else { return item }
    let entry = entries[path.item]
    item.show(entry, picture: pictures.object(forKey: entry.id as NSUUID))
    if item.picture == nil, !entry.isDamaged { Task { await load(entry, into: item) } }
    return item
  }

  private func load(_ entry: History.Entry, into item: CaptureItem) async {
    guard let image = await CaptureThumbnail.image(of: entry, in: history) else { return }
    pictures.setObject(image, forKey: entry.id as NSUUID)
    if item.shown == entry.id { item.show(entry, picture: image) }
  }
}

/// The small picture of a capture in a list.
@MainActor
enum CaptureThumbnail {
  static func image(of entry: History.Entry, in history: History) async -> NSImage? {
    let limit = PreviewSize.small.limits.largest
    let picture: Bitmap?
    if entry.film == nil {
      let drawing = (try? await history.drawing(of: entry.id)) ?? Drawing()
      picture = try? await small(history.pictureFile(of: entry.id), drawing, fitting: limit)
    } else {
      let size = CGSize(width: limit.width * 2, height: limit.height * 2)
      let film = try? await Film(history.filmFile(of: entry.id))
      picture = (try? await film?.picture(at: 0, fitting: size)).map { Bitmap(image: $0, scale: 2) }
    }
    return picture.map { NSImage(cgImage: $0.image, size: $0.points) }
  }

  @concurrent
  private static func small(_ file: URL, _ drawing: Drawing, fitting size: CGSize) async throws
    -> Bitmap
  {
    let picture = try Bitmap.decoded(Data(contentsOf: file))
    return try (drawing.isEmpty ? picture : picture.drawn(drawing)).thumbnail(
      fitting: size, scale: 2)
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
    width: PreviewSize.small.limits.largest.width,
    height: PreviewSize.small.limits.smallest.height + Theme.Size.bar)

  private let thumbnail = NSImageView()
  private let label = NSTextField(labelWithString: "")
  private(set) var shown: UUID?
  private(set) var picture: NSImage?

  override func loadView() {
    let view = NSView(frame: CGRect(origin: .zero, size: Self.size))
    view.wantsLayer = true
    view.layer?.cornerRadius = Theme.Radius.small
    thumbnail.frame = CGRect(
      x: 0, y: Theme.Size.bar, width: Self.size.width, height: Self.size.height - Theme.Size.bar)
    thumbnail.imageScaling = .scaleProportionallyDown
    label.frame = CGRect(
      x: Theme.Space.tiny, y: 0, width: Self.size.width - 2 * Theme.Space.tiny,
      height: Theme.Size.bar - Theme.Space.tiny)
    label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
    label.alignment = .center
    label.maximumNumberOfLines = 2
    label.lineBreakMode = .byTruncatingTail
    view.addSubview(thumbnail)
    view.addSubview(label)
    self.view = view
  }

  override var isSelected: Bool {
    didSet {
      view.effectiveAppearance.performAsCurrentDrawingAppearance {
        view.layer?.backgroundColor =
          isSelected ? NSColor.tertiarySystemFill.cgColor : nil
      }
    }
  }

  func show(_ entry: History.Entry, picture: NSImage?) {
    shown = entry.id
    self.picture = picture
    label.stringValue = entry.title
    thumbnail.image =
      entry.isDamaged
      ? NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
      : picture
    view.setAccessibilityElement(true)
    view.setAccessibilityRole(.button)
    view.setAccessibilityLabel(entry.title)
  }
}
