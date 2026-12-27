import AppKit
import NookshotCore
import UniformTypeIdentifiers

/// The tools, and at the end what happens with the picture.
@MainActor
final class ToolBar: NSObject, NSToolbarDelegate {
  private static let drag = NSToolbarItem.Identifier("drag")
  private static let save = NSToolbarItem.Identifier("save")
  private static let copy = NSToolbarItem.Identifier("copy")
  private static let delete = NSToolbarItem.Identifier("delete")
  private static let groupNames = ["Selection", "Marks", "Hide", "Crop"]

  let toolbar: NSToolbar
  private let tools: [[Tool]]
  var choose: (Tool) -> Void = { _ in }
  var perform: (Canvas.Command) -> Void = { _ in }
  var file: () async -> URL? = { nil } { didSet { handle.file = file } }
  var dropped: () -> Void = {} { didSet { handle.dropped = dropped } }
  private let groups: [NSSegmentedControl]
  private let handle = DragHandle()

  init(_ name: String, tools: [[Tool]]) {
    toolbar = NSToolbar(identifier: name)
    self.tools = tools
    groups = tools.map { _ in NSSegmentedControl() }
    super.init()
    for (index, tools) in tools.enumerated() {
      build(groups[index], tools, name: Self.groupNames[index])
    }
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    toolbar.delegate = self
  }

  private func build(_ group: NSSegmentedControl, _ tools: [Tool], name: String) {
    group.segmentCount = tools.count
    group.trackingMode = .selectOne
    group.segmentStyle = .texturedRounded
    group.target = self
    group.action = #selector(toolChosen)
    group.setAccessibilityLabel(name)
    for (index, tool) in tools.enumerated() {
      let image = NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.label)
      group.setImage(image, forSegment: index)
      group.setToolTip("\(tool.label)  \(tool.key.uppercased())", forSegment: index)
      group.setWidth(Theme.Size.icon + Theme.Space.small, forSegment: index)
    }
  }

  func show(_ tool: Tool) {
    for (index, tools) in tools.enumerated() {
      groups[index].selectedSegment = tools.firstIndex(of: tool) ?? -1
    }
  }

  @objc private func toolChosen(_ sender: NSSegmentedControl) {
    guard let index = groups.firstIndex(of: sender),
      tools[index].indices.contains(sender.selectedSegment)
    else {
      return
    }
    choose(tools[index][sender.selectedSegment])
  }

  @objc private func saveChosen() { perform(.save) }

  @objc private func deleteChosen() { perform(.delete) }

  @objc private func copyChosen() { perform(.copy) }

  private static func identifier(_ index: Int) -> NSToolbarItem.Identifier {
    .init("tools\(index)")
  }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    tools.indices.map(Self.identifier) + [
      .flexibleSpace, Self.delete, Self.drag, Self.save, Self.copy,
    ]
  }

  func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    toolbarDefaultItemIdentifiers(toolbar)
  }

  func toolbar(
    _ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
    willBeInsertedIntoToolbar flag: Bool
  ) -> NSToolbarItem? {
    let item = NSToolbarItem(itemIdentifier: identifier)
    item.visibilityPriority = .high
    if let index = tools.indices.first(where: { Self.identifier($0) == identifier }) {
      item.view = groups[index]
      item.label = Self.groupNames[index]
    } else if identifier == Self.drag {
      item.view = handle
      item.label = "Drag"
    } else if identifier == Self.delete {
      fill(item, "Delete", "trash", "⌘⌫", #selector(deleteChosen))
    } else if identifier == Self.save {
      fill(item, "Save", "square.and.arrow.down", "⌘S", #selector(saveChosen))
    } else if identifier == Self.copy {
      fill(item, "Copy", "doc.on.doc", "⌘C", #selector(copyChosen))
      if #available(macOS 26.0, *) { item.style = .prominent }
    } else {
      return nil
    }
    return item
  }

  private func fill(
    _ item: NSToolbarItem, _ label: String, _ symbol: String, _ key: String, _ action: Selector
  ) {
    item.label = label
    item.toolTip = "\(label)  \(key)"
    item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
    item.isBordered = true
    item.target = self
    item.action = action
  }
}

/// Gives the finished file to another program.
final class DragHandle: NSView, NSDraggingSource {
  private static let distance: CGFloat = 4

  var file: () async -> URL? = { nil }
  var dropped: () -> Void = {}
  private var ready: URL?
  private var start: CGPoint?

  init() {
    super.init(
      frame: NSRect(x: 0, y: 0, width: Theme.Size.icon + Theme.Space.small, height: Theme.Size.icon)
    )
    let image = NSImageView(frame: bounds)
    image.image = NSImage(systemSymbolName: "arrow.up.doc", accessibilityDescription: nil)
    image.contentTintColor = .secondaryLabelColor
    image.autoresizingMask = [.width, .height]
    image.setAccessibilityElement(false)
    addSubview(image)
    toolTip = "Drag file"
    setAccessibilityElement(true)
    setAccessibilityRole(.image)
    setAccessibilityLabel("Drag file")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var intrinsicContentSize: NSSize { frame.size }
  override var mouseDownCanMoveWindow: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

  override func mouseDown(with event: NSEvent) {
    start = event.locationInWindow
    ready = nil
    Task { ready = await file() }
  }

  override func mouseDragged(with event: NSEvent) {
    guard let start, let ready else { return }
    let here = event.locationInWindow
    guard hypot(here.x - start.x, here.y - start.y) >= Self.distance else { return }
    self.start = nil
    let item = NSDraggingItem(pasteboardWriter: ready as NSURL)
    item.setDraggingFrame(bounds, contents: NSWorkspace.shared.icon(for: .image))
    beginDraggingSession(with: [item], event: event, source: self)
  }

  override func mouseUp(with event: NSEvent) { start = nil }

  func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  )
    -> NSDragOperation
  { [.copy, .generic] }

  func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    if !operation.isEmpty { dropped() }
  }
}
