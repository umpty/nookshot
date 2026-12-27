import AppKit
import NookshotCore

/// The tools, and at the end what happens with the picture.
@MainActor
final class ToolBar: NSObject, NSToolbarDelegate {
  private static let toolItem = NSToolbarItem.Identifier("tools")
  private static let actionItem = NSToolbarItem.Identifier("actions")

  let toolbar: NSToolbar
  var choose: (Tool) -> Void = { _ in }
  var perform: (Canvas.Command) -> Void = { _ in }
  var file: () async -> URL? = { nil } { didSet { handle.file = file } }
  var dropped: () -> Void = {} { didSet { handle.dropped = dropped } }
  let tools: Row
  let actions: Row
  private var buttons: [Tool: ToolButton] = [:]
  private let handle = DragHandle()

  /// `groups` are the tools, with room between one group and the next.
  init(_ name: String, tools groups: [[Tool]]) {
    toolbar = NSToolbar(identifier: name)
    for tool in groups.joined() {
      buttons[tool] = ToolButton(
        tool.icon, tool.label, key: tool.key.uppercased(), look: .tool)
    }
    let delete = ToolButton(.trash, "Delete", key: "⌘⌫", look: .action)
    let save = ToolButton(.save, "Save", key: "⌘S", look: .action)
    let copy = ToolButton(.copy, "Copy", key: "⌘C", look: .main)
    tools = Row(groups.map { [buttons] group in group.compactMap { buttons[$0] } }, label: "Tools")
    actions = Row([[delete], [handle, save], [copy]], label: "Actions")
    super.init()
    for button in buttons.values {
      button.target = self
      button.action = #selector(toolChosen)
    }
    delete.target = self
    delete.action = #selector(deleteChosen)
    save.target = self
    save.action = #selector(saveChosen)
    copy.target = self
    copy.action = #selector(copyChosen)
    toolbar.displayMode = .iconOnly
    toolbar.allowsUserCustomization = false
    toolbar.delegate = self
  }

  /// Puts the last button as far from the edge of `window` as everything below it. The system leaves less room.
  func align(to margin: CGFloat, in window: NSWindow) {
    window.contentView?.above?.layoutSubtreeIfNeeded()
    guard actions.host === window else { return }
    let hidden = (Theme.Size.tool - Theme.Size.toolFace) / 2
    let left = window.frame.width - actions.convert(actions.bounds, to: nil).maxX + hidden
    actions.addRoom(max(0, margin - left))
  }

  func show(_ tool: Tool) { for (other, button) in buttons { button.isChosen = other == tool } }

  @objc private func toolChosen(_ sender: ToolButton) {
    if let tool = buttons.first(where: { $0.value === sender })?.key { choose(tool) }
  }

  @objc private func deleteChosen() { perform(.delete) }

  @objc private func saveChosen() { perform(.save) }

  @objc private func copyChosen() { perform(.copy) }

  func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
    (buttons.isEmpty ? [] : [Self.toolItem]) + [.flexibleSpace, Self.actionItem]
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
    item.isBordered = false
    item.view = identifier == Self.toolItem ? tools : actions
    item.label = identifier == Self.toolItem ? "Tools" : "Actions"
    return item
  }
}

/// Views side by side, with a larger gap between groups.
final class Row: NSView {
  private var size = CGSize.zero

  init(_ groups: [[NSView]], label: String) {
    super.init(frame: .zero)
    var x: CGFloat = 0
    var height: CGFloat = 0
    for group in groups {
      if x > 0 { x += Theme.Space.medium }
      for view in group {
        view.setFrameOrigin(CGPoint(x: x, y: 0))
        addSubview(view)
        x += view.frame.width
        height = max(height, view.frame.height)
      }
    }
    size = CGSize(width: x, height: height)
    setFrameSize(size)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// Leaves `width` empty behind the last view.
  func addRoom(_ width: CGFloat) {
    size.width += width
    setFrameSize(size)
    invalidateIntrinsicContentSize()
  }

  override var intrinsicContentSize: NSSize { size }
  override func accessibilityChildren() -> [Any]? { subviews }
}

/// Gives the finished file to another program.
final class DragHandle: ToolButton, NSDraggingSource {
  private static let distance: CGFloat = 4

  var file: () async -> URL? = { nil }
  var dropped: () -> Void = {}
  private var ready: URL?
  private var start: CGPoint?

  init() {
    super.init(.share, "Drag file", key: "", look: .action)
    setAccessibilityRole(.image)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var mouseDownCanMoveWindow: Bool { false }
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
    item.setDraggingFrame(bounds, contents: NSWorkspace.shared.icon(forFile: ready.path))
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
