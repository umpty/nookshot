package import AppKit
package import NookshotCore

/// Keeps the size it was given until it is on a screen. AppKit would fit it to the main one.
final class FreeWindow: NSWindow {
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    isVisible ? super.constrainFrameRect(frameRect, to: screen) : frameRect
  }
}

/// A picture and the tools to mark it, in a window of its own.
@MainActor
package final class EditorWindow: NSObject, NSWindowDelegate {
  /// What happens with the drawing outside the window.
  package struct Actions {
    /// Puts the result on the clipboard.
    package var copy: (Drawing) async -> Bool
    /// Writes the result into the folder. Says what went wrong, if anything.
    package var save: (Drawing) async -> String?
    /// Makes a file to drag out.
    package var file: (Drawing) async -> URL?
    /// Called after every change, so that nothing is lost.
    package var keep: (Drawing) -> Void
    /// Whether the drawing can be opened again later.
    package var isKept: () -> Bool
    /// Removes the capture for good.
    package var delete: () -> Void
    /// Called with the last state, and whether that was copied, saved or dragged out.
    package var closed: (Drawing, Bool) -> Void
    package var remember: (Tool, [Tool: Style]) -> Void

    package init(
      copy: @escaping (Drawing) async -> Bool, save: @escaping (Drawing) async -> String?,
      file: @escaping (Drawing) async -> URL?, keep: @escaping (Drawing) -> Void,
      isKept: @escaping () -> Bool, delete: @escaping () -> Void,
      closed: @escaping (Drawing, Bool) -> Void, remember: @escaping (Tool, [Tool: Style]) -> Void
    ) {
      self.copy = copy
      self.save = save
      self.file = file
      self.keep = keep
      self.isKept = isKept
      self.delete = delete
      self.closed = closed
      self.remember = remember
    }
  }

  package enum Choice {
    case save
    case discard
    case stay
  }

  package let window: NSWindow
  package let canvas: Canvas
  /// Asks what to do with changes that would be lost.
  package var ask: (NSWindow) async -> Choice = EditorWindow.askInSheet
  /// Asks whether the capture may be deleted.
  package var confirmDelete: (NSWindow) async -> Bool = NSAlert.confirmDelete
  private let actions: Actions
  private let bar = StyleBar()
  private let tools: ToolBar
  private let start: Drawing
  private var kept: Drawing
  private var delivered: Drawing?
  private var isBusy = false
  private var isSure = false
  private var noticeTask: Task<Void, Never>?

  package init(
    title: String, picture: Bitmap, drawing: Drawing, tool: Tool, styles: [Tool: Style],
    room: CGSize,
    actions: Actions
  ) {
    self.actions = actions
    start = drawing
    kept = drawing
    let editor = Editor(
      size: picture.pixels, scale: picture.scale, drawing: drawing, tool: tool, styles: styles)
    canvas = Canvas(picture: picture, editor: editor)
    tools = ToolBar("editor", tools: Tool.groups)
    var wanted = Self.size(for: editor, room: room, margin: Theme.Space.large)
    window = FreeWindow(
      contentRect: CGRect(origin: .zero, size: wanted),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
    super.init()
    window.title = title
    window.titleVisibility = .hidden
    window.isReleasedWhenClosed = false
    window.contentMinSize = Theme.Size.editor
    window.tabbingMode = .disallowed
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenPrimary]
    window.delegate = self
    window.toolbar = tools.toolbar
    window.toolbarStyle = .unified
    // The toolbar takes another height than the title bar the size was made for.
    let margin = window.buttonMargin
    wanted = Self.size(for: editor, room: room, margin: margin)
    var frame = window.frame
    frame.size.width = wanted.width
    frame.size.height += wanted.height - window.contentLayoutRect.height
    window.setFrame(frame, display: false)
    let content = NSView(frame: CGRect(origin: .zero, size: window.contentLayoutRect.size))
    window.contentView = content
    for view in [canvas, bar] {
      view.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(view)
      view.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
      view.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      canvas.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
      canvas.bottomAnchor.constraint(equalTo: bar.topAnchor),
      bar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
    ])
    window.initialFirstResponder = canvas
    canvas.margin = margin
    bar.margin = margin
    tools.align(to: margin, in: window)
    connect()
    refresh()
  }

  private static func size(for editor: Editor, room: CGSize, margin: CGFloat) -> CGSize {
    let margin = 2 * margin
    let wanted = CGSize(
      width: editor.extent.width / editor.scale + margin,
      height: editor.extent.height / editor.scale + margin + Theme.Size.bar)
    let least = Theme.Size.editor
    return CGSize(
      width: max(least.width, min(wanted.width, room.width)).rounded(),
      height: max(least.height, min(wanted.height, room.height)).rounded())
  }

  private func connect() {
    canvas.changed = { [weak self] in self?.refresh() }
    canvas.viewChanged = { [weak self] in self?.refreshBar() }
    canvas.escaped = { [weak self] in self?.close() }
    canvas.perform = { [weak self] in self?.perform($0) }
    bar.chooseInk = { [weak self] ink in self?.canvas.change { $0.set(ink: ink) } }
    bar.chooseThickness = { [weak self] value in self?.canvas.change { $0.set(thickness: value) } }
    bar.chooseZoom = { [weak self] value in
      if let value { self?.canvas.zoom(to: value) } else { self?.canvas.fit() }
    }
    bar.endCrop = { [weak self] isWanted in
      self?.canvas.change { if isWanted { $0.confirmCrop() } else { _ = $0.cancel() } }
      self.map { _ = $0.window.makeFirstResponder($0.canvas) }
    }
    tools.choose = { [weak self] tool in
      self?.canvas.take(tool)
      self.map { _ = $0.window.makeFirstResponder($0.canvas) }
    }
    tools.perform = { [weak self] in self?.perform($0) }
    tools.file = { [weak self] in await self?.draggableFile() }
    tools.dropped = { [weak self] in
      guard let self else { return }
      delivered = canvas.editor.drawing
    }
  }

  private func refresh() {
    let editor = canvas.editor
    if !editor.isDrawing, !canvas.isEditingText, editor.drawing != kept {
      kept = editor.drawing
      actions.keep(kept)
    }
    actions.remember(editor.tool == .crop ? .select : editor.tool, editor.styles)
    tools.show(editor.tool)
    refreshBar()
  }

  private func refreshBar() { bar.show(canvas.editor, zoom: canvas.zoom) }

  /// What the window says at the moment.
  package var notice: String { bar.noticeText }

  package func say(_ text: String, isProblem: Bool) {
    noticeTask?.cancel()
    bar.say(text, isProblem: isProblem)
    guard !isProblem else { return }
    noticeTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(Theme.Duration.notice))
      if !Task.isCancelled { self?.bar.say("", isProblem: false) }
    }
  }

  // MARK: Actions

  private func finishedDrawing() -> Drawing {
    canvas.endText()
    if canvas.editor.tool == .crop { canvas.change { $0.confirmCrop() } }
    return canvas.editor.drawing
  }

  package func perform(_ command: Canvas.Command) {
    guard !isBusy else { return }
    isBusy = true
    let drawing = finishedDrawing()
    Task {
      defer { isBusy = false }
      switch command {
      case .copy:
        guard await actions.copy(drawing) else { return say("Not copied", isProblem: true) }
        delivered = drawing
        close()
      case .save:
        if let problem = await actions.save(drawing) { return say(problem, isProblem: true) }
        delivered = drawing
        say("Saved", isProblem: false)
      case .delete: if await confirmDelete(window) { actions.delete() }
      }
    }
  }

  private func draggableFile() async -> URL? { await actions.file(finishedDrawing()) }

  // MARK: Window

  package func close() {
    if windowShouldClose(window) { window.close() }
  }

  /// Closes without a question, because the capture is gone.
  package func discard() {
    isSure = true
    window.close()
  }

  package func windowShouldClose(_ sender: NSWindow) -> Bool {
    let drawing = finishedDrawing()
    if isSure || drawing == start || drawing == delivered || actions.isKept() { return true }
    Task {
      switch await ask(window) {
      case .stay: return
      case .discard: isSure = true
      case .save:
        if let problem = await actions.save(drawing) { return say(problem, isProblem: true) }
        delivered = drawing
      }
      window.close()
    }
    return false
  }

  package func windowWillClose(_ notification: Notification) {
    noticeTask?.cancel()
    let drawing = canvas.editor.drawing
    actions.closed(isSure ? start : drawing, drawing == delivered)
  }

  private static func askInSheet(_ window: NSWindow) async -> Choice {
    let alert = NSAlert()
    alert.messageText = "Save the changes?"
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Discard").hasDestructiveAction = true
    switch await alert.beginSheetModal(for: window) {
    case .alertFirstButtonReturn: return .save
    case .alertThirdButtonReturn: return .discard
    default: return .stay
    }
  }
}

extension NSAlert {
  /// Asks in `window` whether what it shows may be deleted.
  @MainActor
  static func confirmDelete(in window: NSWindow) async -> Bool {
    await confirmDelete(in: window, count: 1)
  }

  @MainActor
  static func confirmDelete(in window: NSWindow, count: Int) async -> Bool {
    let alert = NSAlert()
    alert.messageText = count == 1 ? "Delete this capture?" : "Delete \(count) captures?"
    alert.addButton(withTitle: "Delete").hasDestructiveAction = true
    alert.addButton(withTitle: "Cancel")
    return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
  }
}
