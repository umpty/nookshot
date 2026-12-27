import Accessibility
package import AppKit
package import NookshotCore

/// The picture with its marks. Turns mouse, trackpad and keys into changes of an `Editor`.
package final class Canvas: NSView {
  private static let reachInPoints: CGFloat = 6
  private static let zooms: ClosedRange<CGFloat> = 0.05...16
  private static let zoomStep: CGFloat = 1.25

  package private(set) var editor: Editor
  /// One is the size on the screen it was taken from.
  package private(set) var zoom: CGFloat = 1
  package private(set) var picture: Bitmap

  var changed: () -> Void = {}
  var viewChanged: () -> Void = {}
  /// Nothing is left to cancel.
  var escaped: () -> Void = {}
  var perform: (Command) -> Void = { _ in }

  package enum Command {
    case copy
    case save
    case delete
  }

  private let pictureView = PictureView()
  private let marksView = MarksView()
  private var center = CGPoint.zero
  private var isFitted = true
  private var panStart: CGPoint?
  private var isSpaceDown = false
  private var entry: TextEntry?
  private var patches: [Redaction.Patch] = []
  private var patchesFor: Drawing?
  private var markElements: [UUID: MarkElement] = [:]

  package init(picture: Bitmap, editor: Editor) {
    self.picture = picture
    self.editor = editor
    super.init(frame: .zero)
    wantsLayer = true
    clipsToBounds = true
    pictureView.picture = picture.image
    marksView.paint = { [weak self] in self?.paint(in: $0) }
    addSubview(pictureView)
    addSubview(marksView)
    center = CGPoint(x: editor.extent.midX, y: editor.extent.midY)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel("Picture")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var isFlipped: Bool { true }
  package override var acceptsFirstResponder: Bool { true }
  package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  package override var wantsUpdateLayer: Bool { true }
  package override func updateLayer() { layer?.backgroundColor = Theme.Window.background.cgColor }

  // MARK: Position

  /// The part of the picture that can be seen, in its pixels.
  private var shown: CGRect {
    editor.tool == .crop ? CGRect(origin: .zero, size: editor.size) : editor.extent
  }

  /// Points of the view for one pixel of the picture.
  private var factor: CGFloat { zoom / editor.scale }

  private func toView(_ point: CGPoint) -> CGPoint {
    CGPoint(
      x: (point.x - center.x) * factor + bounds.midX, y: (point.y - center.y) * factor + bounds.midY
    )
  }

  private func toView(_ area: CGRect) -> CGRect {
    CGRect(
      origin: toView(area.origin),
      size: CGSize(width: area.width * factor, height: area.height * factor))
  }

  package func toPicture(_ point: CGPoint) -> CGPoint {
    CGPoint(
      x: (point.x - bounds.midX) / factor + center.x, y: (point.y - bounds.midY) / factor + center.y
    )
  }

  package func onView(_ point: CGPoint) -> CGPoint { toView(point) }

  private var reach: CGFloat { Self.reachInPoints / factor }

  package override func setFrameSize(_ newSize: NSSize) {
    super.setFrameSize(newSize)
    if isFitted { fit() } else { place() }
  }

  /// The least distance of the picture to the edges.
  var margin: CGFloat = Theme.Space.large { didSet { if isFitted { fit() } else { place() } } }

  /// Shows the whole picture, never larger than it was on the screen.
  package func fit() {
    isFitted = true
    let margin = 2 * margin
    let size = CGSize(width: shown.width / editor.scale, height: shown.height / editor.scale)
    let room = CGSize(width: max(1, bounds.width - margin), height: max(1, bounds.height - margin))
    zoom = min(
      1, max(Self.zooms.lowerBound, min(room.width / size.width, room.height / size.height)))
    center = CGPoint(x: shown.midX, y: shown.midY)
    place()
  }

  /// Zooms and keeps what is at `place`, a point of the view, where it is.
  package func zoom(to value: CGFloat, at place: CGPoint? = nil) {
    let anchor = place ?? CGPoint(x: bounds.midX, y: bounds.midY)
    let pixel = toPicture(anchor)
    isFitted = false
    zoom = min(Self.zooms.upperBound, max(Self.zooms.lowerBound, value))
    center = CGPoint(
      x: pixel.x - (anchor.x - bounds.midX) / factor, y: pixel.y - (anchor.y - bounds.midY) / factor
    )
    self.place()
  }

  private func pan(by step: CGVector) {
    isFitted = false
    center = CGPoint(x: center.x - step.dx / factor, y: center.y - step.dy / factor)
    place()
  }

  private func place() {
    let half = CGSize(
      width: max(0, bounds.width / 2 - margin) / factor,
      height: max(0, bounds.height / 2 - margin) / factor)
    func limit(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat, _ half: CGFloat) -> CGFloat {
      high - low <= 2 * half ? (low + high) / 2 : min(max(value, low + half), high - half)
    }
    center = CGPoint(
      x: limit(center.x, shown.minX, shown.maxX, half.width),
      y: limit(center.y, shown.minY, shown.maxY, half.height))
    pictureView.show(
      shown, of: editor.size, in: toView(shown), isEnlarged: factor * pixelsPerPoint > 2)
    marksView.frame = bounds
    marksView.needsDisplay = true
    entry?.place(at: factor, toView)
    viewChanged()
  }

  private var pixelsPerPoint: CGFloat { host?.backingScaleFactor ?? 2 }

  // MARK: Drawing

  private func paint(in context: CGContext) {
    let shownOnView = toView(shown)
    context.saveGState()
    context.clip(to: shownOnView)
    context.translateBy(x: bounds.midX - center.x * factor, y: bounds.midY - center.y * factor)
    context.scaleBy(x: factor, y: factor)
    var drawing = editor.drawing
    if editor.tool == .crop { drawing.crop = nil }
    updatePatches(drawing)
    for patch in patches {
      context.saveGState()
      context.interpolationQuality = factor * pixelsPerPoint > 2 ? .none : .medium
      context.translateBy(x: patch.area.minX, y: patch.area.maxY)
      context.scaleBy(x: 1, y: -1)
      context.draw(patch.image, in: CGRect(origin: .zero, size: patch.area.size))
      context.restoreGState()
    }
    Painter(context: context, scale: editor.scale).paint(drawing, on: shown, except: entry?.id)
    context.restoreGState()
    if let crop = editor.pendingCrop {
      paintCrop(crop, in: context)
    } else {
      paintSelection(in: context)
    }
  }

  private func updatePatches(_ drawing: Drawing) {
    var hiding = drawing
    hiding.marks.removeAll { $0.hidden == nil }
    guard hiding != patchesFor else { return }
    patchesFor = hiding
    do {
      patches = try Redaction(picture: picture, drawing: hiding).patches()
    } catch {
      patches = []
      patchesFor = nil
    }
  }

  private func paintSelection(in context: CGContext) {
    guard entry == nil else { return }
    context.setStrokeColor(Theme.Window.selection.cgColor)
    context.setLineWidth(Theme.Line.mark)
    for mark in editor.selectedMarks where mark.handles != [.start, .end] {
      context.stroke(toView(mark.frame(scale: editor.scale)))
    }
    guard let held = editor.held else { return }
    for handle in held.handles {
      paintHandle(at: toView(held.position(of: handle, scale: editor.scale)), in: context)
    }
  }

  private func paintHandle(at point: CGPoint, in context: CGContext) {
    let size = Theme.Size.handle
    let area = CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)
    context.setFillColor(Theme.Window.handle.cgColor)
    context.fillEllipse(in: area)
    context.setStrokeColor(Theme.Window.selection.cgColor)
    context.setLineWidth(Theme.Line.mark)
    context.strokeEllipse(in: area.insetBy(dx: Theme.Line.mark / 2, dy: Theme.Line.mark / 2))
  }

  private func paintCrop(_ crop: CGRect, in context: CGContext) {
    let area = toView(crop)
    context.saveGState()
    context.addRect(toView(shown))
    context.addRect(area)
    context.setFillColor(Theme.Window.shade.cgColor)
    context.fillPath(using: .evenOdd)
    context.restoreGState()
    context.setStrokeColor(Theme.Window.handle.cgColor)
    context.setLineWidth(Theme.Line.mark)
    context.stroke(area)
    for handle in Handle.allCases where handle != .start && handle != .end {
      paintHandle(at: handle.position(on: area), in: context)
    }
  }

  // MARK: Changes

  /// Changes the editor and shows what came out.
  package func change(_ body: (inout Editor) -> Void) {
    let before = (editor.drawing, editor.tool == .crop, editor.extent)
    // The body may read this view, which the editor is a part of.
    var next = editor
    body(&next)
    editor = next
    marksView.needsDisplay = true
    if before.1 != (editor.tool == .crop) || before.2 != editor.extent {
      if isFitted { fit() } else { place() }
    }
    changed()
  }

  package func take(_ tool: Tool) {
    endText()
    change { $0.take(tool) }
    host?.invalidateCursorRects(for: self)
  }

  // MARK: Mouse

  private func modifiers(_ event: NSEvent) -> Editor.Modifiers {
    var result: Editor.Modifiers = []
    if event.modifierFlags.contains(.shift) { result.insert(.shift) }
    if event.modifierFlags.contains(.command) { result.insert(.command) }
    return result
  }

  private func place(of event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

  package override func mouseDown(with event: NSEvent) {
    let place = place(of: event)
    let wasEditing = entry != nil
    endText()
    host?.makeFirstResponder(self)
    if isSpaceDown {
      panStart = place
      return
    }
    // A click beside a text ends it. The next one starts another.
    if wasEditing, editor.tool == .text { return change { $0.select([]) } }
    var answer = Editor.Answer.done
    let point = toPicture(place)
    change { answer = $0.press(at: point, modifiers: modifiers(event), reach: reach) }
    if event.clickCount == 2, let held = editor.held, held.tool == .text {
      answer = .editText(held.id)
    }
    switch answer {
    case .done: break
    case .pan: panStart = place
    case .editText(let id): edit(id)
    }
  }

  package override func mouseDragged(with event: NSEvent) {
    let place = place(of: event)
    if let start = panStart {
      pan(by: CGVector(dx: place.x - start.x, dy: place.y - start.y))
      panStart = place
    } else if editor.isDrawing {
      let point = toPicture(place)
      change { $0.drag(to: point, modifiers: modifiers(event)) }
    }
  }

  package override func mouseUp(with event: NSEvent) {
    if panStart != nil {
      panStart = nil
    } else if entry == nil, editor.isDrawing {
      let point = toPicture(place(of: event))
      change { $0.release(at: point, modifiers: modifiers(event), reach: reach) }
    }
  }

  package override func resetCursorRects() {
    let cursor: NSCursor =
      switch editor.tool {
      case .select: .arrow
      case .text: .iBeam
      default: .crosshair
      }
    addCursorRect(bounds, cursor: cursor)
  }

  // MARK: Trackpad

  package override func scrollWheel(with event: NSEvent) {
    let step = event.hasPreciseScrollingDeltas ? 1 : Theme.Space.medium
    if event.modifierFlags.contains(.command) {
      zoom(to: zoom * exp(event.scrollingDeltaY * step / 200), at: place(of: event))
    } else {
      pan(by: CGVector(dx: event.scrollingDeltaX * step, dy: event.scrollingDeltaY * step))
    }
  }

  package override func magnify(with event: NSEvent) {
    zoom(to: zoom * (1 + event.magnification), at: place(of: event))
  }

  package override func smartMagnify(with event: NSEvent) {
    if isFitted, zoom < 1 { zoom(to: 1, at: place(of: event)) } else { fit() }
  }

  // MARK: Keys

  package override func keyDown(with event: NSEvent) {
    let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
    switch event.keyCode {
    case 53: cancel()
    case 49: isSpaceDown = true
    case 36, 76: confirm()
    case 48: moveSelection(backwards: event.modifierFlags.contains(.shift))
    case 51, 117: change { $0.deleteSelection() }
    case 123: nudge(CGVector(dx: -step, dy: 0), event)
    case 124: nudge(CGVector(dx: step, dy: 0), event)
    case 125: nudge(CGVector(dx: 0, dy: step), event)
    case 126: nudge(CGVector(dx: 0, dy: -step), event)
    default:
      if !type(event.charactersIgnoringModifiers?.lowercased() ?? "") { super.keyDown(with: event) }
    }
  }

  package override func keyUp(with event: NSEvent) {
    if event.keyCode == 49 { isSpaceDown = false }
  }

  package override func resignFirstResponder() -> Bool {
    isSpaceDown = false
    return super.resignFirstResponder()
  }

  private func type(_ key: String) -> Bool {
    if let tool = Tool.allCases.first(where: { $0.key == key }) {
      take(tool)
    } else if let number = Int(key), Ink.allCases.indices.contains(number - 1) {
      change { $0.set(ink: Ink.allCases[number - 1]) }
    } else if key == "[" || key == "]" {
      let next = editor.style.thickness.rawValue + (key == "]" ? 1 : -1)
      if let thickness = Thickness(rawValue: next) { change { $0.set(thickness: thickness) } }
    } else {
      return false
    }
    return true
  }

  private func nudge(_ step: CGVector, _ event: NSEvent) {
    let isResizing = event.modifierFlags.contains(.option)
    change { editor in
      if editor.tool == .crop {
        editor.nudgeCrop(by: step, isResizing: isResizing)
      } else if isResizing {
        editor.stretch(by: step)
      } else {
        editor.nudge(by: step)
      }
    }
  }

  private func cancel() {
    var didCancel = false
    change { didCancel = $0.cancel() }
    if !didCancel { escaped() }
  }

  private func confirm() {
    if editor.tool == .crop { return change { $0.confirmCrop() } }
    if let held = editor.held { return held.tool == .text ? edit(held.id) : () }
    var answer = Editor.Answer.done
    let visible = CGRect(
      origin: toPicture(.zero),
      size: CGSize(width: bounds.width / factor, height: bounds.height / factor))
    change { answer = $0.insert(in: visible) }
    if case .editText(let id) = answer { edit(id) }
  }

  /// Goes to the next mark, and after the last one to the next control.
  private func moveSelection(backwards: Bool) {
    let last = backwards ? editor.drawing.marks.first : editor.drawing.marks.last
    if last == nil || editor.held?.id == last?.id {
      change { $0.select([]) }
      if backwards { host?.selectPreviousKeyView(self) } else { host?.selectNextKeyView(self) }
      return
    }
    change { $0.selectNext(backwards: backwards) }
    if let held = editor.held {
      AccessibilityNotification.Announcement(
        held.label(number: editor.drawing.number(of: held.id), isSelected: true)
      ).post()
    }
  }

  package override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
    guard flags == .command || flags == [.command, .shift] else { return false }
    let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
    let isShifted = flags.contains(.shift)
    if let entry, entry.wants(key) { return false }
    if event.keyCode == 51 || event.keyCode == 117, flags == .command, entry == nil {
      perform(.delete)
      return true
    }
    switch (key, isShifted) {
    case ("c", false): perform(.copy)
    case ("s", false): perform(.save)
    case ("z", false): change { $0.undo() }
    case ("z", true): change { $0.redo() }
    case ("d", false): change { $0.duplicateSelection() }
    case ("a", false):
      take(.select)
      change { $0.selectAll() }
    case ("=", _), ("+", _): zoom(to: zoom * Self.zoomStep)
    case ("-", false): zoom(to: zoom / Self.zoomStep)
    case ("0", false): fit()
    case ("1", false): zoom(to: 1)
    default: return false
    }
    return true
  }

  // MARK: Text

  package var isEditingText: Bool { entry != nil }

  private func edit(_ id: UUID) {
    guard let mark = editor.mark(id), case .text(let origin, let string, let size) = mark.shape
    else { return }
    let entry = TextEntry(id: id, string: string, size: size, origin: origin, ink: mark.style.ink)
    entry.ended = { [weak self] in
      self?.endText()
      self.map { _ = $0.host?.makeFirstResponder($0) }
    }
    self.entry = entry
    addSubview(entry.view)
    entry.place(at: factor, toView)
    marksView.needsDisplay = true
    host?.makeFirstResponder(entry.view)
  }

  /// Puts the typed text on the picture.
  package func endText() {
    guard let entry else { return }
    self.entry = nil
    entry.view.removeFromSuperview()
    change { $0.setText(entry.view.string, of: entry.id) }
  }

  package override func updateTrackingAreas() {
    super.updateTrackingAreas()
    marksView.needsDisplay = true
  }

  package override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    place()
  }

  // MARK: Accessibility

  package override func accessibilityChildren() -> [Any]? {
    // Assistive technology keeps no element alive itself, and knows one again by its identity.
    var elements: [UUID: MarkElement] = [:]
    let children = editor.drawing.marks.map { mark in
      let element =
        markElements[mark.id]
        ?? MarkElement { [weak self] in self?.change { $0.select([mark.id]) } }
      element.setAccessibilityRole(.button)
      element.setAccessibilityLabel(
        mark.label(
          number: editor.drawing.number(of: mark.id), isSelected: editor.selection.contains(mark.id)
        ))
      element.setAccessibilityParent(self)
      let frame = toView(mark.frame(scale: editor.scale))
      element.setAccessibilityFrame(host?.convertToScreen(convert(frame, to: nil)) ?? .zero)
      elements[mark.id] = element
      return element
    }
    markElements = elements
    return children
  }
}

/// A mark as assistive technology sees it.
@MainActor
private final class MarkElement: NSAccessibilityElement {
  private nonisolated let press: @MainActor @Sendable () -> Void

  init(press: @escaping @MainActor @Sendable () -> Void) {
    self.press = press
    super.init()
  }

  override nonisolated func accessibilityPerformPress() -> Bool {
    let press = press
    MainActor.assumeIsolated { press() }
    return true
  }
}

/// The picture itself, drawn by the graphics card.
private final class PictureView: NSView {
  private let content = CALayer()
  var picture: CGImage? { didSet { content.contents = picture } }

  init() {
    super.init(frame: .zero)
    let root = CALayer()
    root.masksToBounds = true
    layer = root
    wantsLayer = true
    content.contentsGravity = .resize
    root.addSublayer(content)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// Shows `part` of a picture of `size` in `area` of the view above.
  func show(_ part: CGRect, of size: CGSize, in area: CGRect, isEnlarged: Bool) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    frame = area
    content.frame = bounds
    content.contentsRect = CGRect(
      x: part.minX / size.width, y: part.minY / size.height, width: part.width / size.width,
      height: part.height / size.height)
    content.magnificationFilter = isEnlarged ? .nearest : .linear
    content.minificationFilter = .trilinear
    CATransaction.commit()
  }
}

/// Everything that lies on the picture.
private final class MarksView: NSView {
  var paint: (CGContext) -> Void = { _ in }

  override var isFlipped: Bool { true }
  override var isOpaque: Bool { false }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  override func draw(_ dirtyRect: NSRect) {
    if let context = NSGraphicsContext.current?.cgContext { paint(context) }
  }
}

/// A field on the picture that writes in the letters of the mark.
@MainActor
private final class TextEntry: NSObject, NSTextViewDelegate {
  let id: UUID
  let view = NSTextView()
  var ended: () -> Void = {}
  private let size: CGFloat
  private let origin: CGPoint
  private var place: (() -> Void)?

  init(id: UUID, string: String, size: CGFloat, origin: CGPoint, ink: Ink) {
    self.id = id
    self.size = size
    self.origin = origin
    super.init()
    view.string = string
    view.drawsBackground = false
    view.isRichText = false
    view.allowsUndo = true
    view.textColor = NSColor(cgColor: ink.color)
    view.insertionPointColor = Theme.Window.selection
    view.textContainerInset = .zero
    view.container?.lineFragmentPadding = 0
    view.container?.widthTracksTextView = false
    view.isAutomaticQuoteSubstitutionEnabled = false
    view.isAutomaticDashSubstitutionEnabled = false
    view.isAutomaticTextReplacementEnabled = false
    view.delegate = self
    view.selectAll(nil)
    view.setAccessibilityLabel("Text")
  }

  func place(at factor: CGFloat, _ toView: @escaping (CGPoint) -> CGPoint) {
    let origin = origin
    let size = size
    let view = view
    place = {
      view.font = TextLayout.font(size * factor) as NSFont
      let room = TextLayout(string: view.string, size: size).size
      let far = CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
      view.container?.containerSize = far
      view.frame = CGRect(
        origin: toView(origin),
        size: CGSize(width: (room.width + size) * factor, height: room.height * factor + 2))
    }
    place?()
  }

  func textDidChange(_ notification: Notification) { place?() }

  func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    guard
      selector == #selector(NSResponder.cancelOperation)
        || selector == #selector(NSResponder.complete(_:))
    else {
      return false
    }
    ended()
    return true
  }

  /// Whether this key belongs to the text while it is edited.
  func wants(_ key: String) -> Bool {
    switch key {
    case "c", "x": view.selectedRange().length > 0
    case "v", "a", "z": true
    default: false
    }
  }
}
