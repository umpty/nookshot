import Accessibility
package import AppKit
package import NookshotCore

/// What a person can do with a picture that was just taken.
package enum CardAction: Sendable, CaseIterable {
  case copy
  case edit
  case save
  case close
  case delete

  package var shortcut: Shortcut {
    switch self {
    case .copy: Shortcut(keyCode: 8, character: "c", modifiers: .command)
    case .edit: Shortcut(keyCode: 14, character: "e", modifiers: .command)
    case .save: Shortcut(keyCode: 1, character: "s", modifiers: .command)
    case .close: Shortcut(keyCode: 13, character: "w", modifiers: .command)
    case .delete: Shortcut(keyCode: 51, character: nil, modifiers: .command)
    }
  }

  /// The keys when a capture has the usual ones.
  package var otherShortcut: Shortcut? {
    self == .edit ? Shortcut(keyCode: 36, character: nil, modifiers: .command) : nil
  }

  var label: String {
    switch self {
    case .copy: "Copy"
    case .edit: "Edit"
    case .save: "Save"
    case .close: "Close"
    case .delete: "Delete"
    }
  }
}

/// Holds the message above the buttons and lets the mouse through.
private final class Banner: NSView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The small picture in the corner. A click is a button, a drag takes the file out, a swipe to the edge closes it.
package final class PreviewCard: NSView, NSDraggingSource {
  private static let dragDistance: CGFloat = 4

  private let picture = CALayer()
  private let scrim = CALayer()
  private let duration = CATextLayer()
  private let durationTag = CALayer()
  private let message = CATextLayer()
  private let messageBackground = CALayer()
  private let controls = NSView()
  private var buttons: [CardButton] = []
  private var pressed: (point: CGPoint, button: CardButton?)?
  private var slide: CGFloat = 0
  private var isSwiping = false
  private let stack: PreviewStack
  private let thumbnail: Bitmap
  private let keys: [CardAction: String]

  var act: (CardAction) -> Void = { _ in }
  var hovered: (Bool) -> Void = { _ in }
  /// Moves the card sideways while a finger holds it, and says at the end whether it was let go outside.
  var moved: (CGFloat) -> Void = { _ in }
  var released: (Bool) -> Void = { _ in }
  /// The file to drag out.
  var file: () -> URL? = { nil }
  var dropped: (NSDragOperation) -> Void = { _ in }

  /// `keys` are the labels of the shortcuts that work on this card. A recording has a `duration` in seconds.
  package init(
    size: CGSize, thumbnail: Bitmap, duration: Double? = nil, stack: PreviewStack,
    keys: [CardAction: String] = [:]
  ) {
    self.stack = stack
    self.keys = keys
    self.thumbnail = thumbnail
    super.init(frame: CGRect(origin: .zero, size: size))
    wantsLayer = true
    layer?.cornerRadius = Theme.Radius.card
    layer?.masksToBounds = true
    layer?.borderWidth = Theme.Size.line
    picture.contents = thumbnail.image
    picture.contentsGravity =
      thumbnail.points.width < size.width && thumbnail.points.height < size.height
      ? .center : .resizeAspect
    picture.contentsScale = thumbnail.scale
    picture.frame = bounds
    layer?.addSublayer(picture)
    if let duration { show(duration: duration) }
    controls.frame = bounds
    controls.wantsLayer = true
    controls.isHidden = true
    scrim.frame = bounds
    scrim.backgroundColor = Theme.OnPicture.shade.cgColor
    controls.layer?.addSublayer(scrim)
    addSubview(controls)
    addButtons()
    buildMessage()
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(
      duration.map { "Recording, \($0.clock)" }
        ?? "Screenshot, \(Int(thumbnail.points.width)) by \(Int(thumbnail.points.height)) points")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var wantsUpdateLayer: Bool { true }
  package override func updateLayer() {
    layer?.backgroundColor = Theme.Card.background.cgColor
    layer?.borderColor = Theme.Card.border.cgColor
  }

  package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  package override func accessibilityChildren() -> [Any]? { buttons }

  private func button(_ action: CardAction, _ kind: CardButton.Kind) -> CardButton {
    let button = CardButton(kind, key: keys[action] ?? action.shortcut.label) { [weak self] in
      self?.act(action)
    }
    buttons.append(button)
    controls.addSubview(button)
    return button
  }

  private func addButtons() {
    let center = [CardAction.copy, .edit, .save].map { button($0, .text($0.label)) }
    let step = Theme.Size.button + Theme.Space.tiny
    let height = CGFloat(center.count) * step - Theme.Space.tiny
    for (index, button) in center.reversed().enumerated() {
      button.setFrameOrigin(
        CGPoint(
          x: ((bounds.width - button.frame.width) / 2).rounded(),
          y: ((bounds.height - height) / 2).rounded() + CGFloat(index) * step))
    }
    let top = bounds.height - Theme.Space.small - Theme.Size.icon
    let close = button(.close, .symbol("xmark", label: CardAction.close.label))
    let delete = button(.delete, .symbol("trash", label: CardAction.delete.label))
    close.setFrameOrigin(CGPoint(x: Theme.Space.small, y: top))
    delete.setFrameOrigin(CGPoint(x: bounds.width - Theme.Space.small - Theme.Size.icon, y: top))
  }

  private func show(duration seconds: Double) {
    let text = "▶︎ \(seconds.clock)"
    let font = Theme.Face.figures
    let size = (text as NSString).size(withAttributes: [.font: font])
    let whole = CGSize(
      width: size.width.rounded(.up) + 2 * Theme.Space.small,
      height: size.height.rounded(.up) + Theme.Space.tiny)
    let tag = durationTag
    tag.backgroundColor = Theme.OnPicture.tag.cgColor
    tag.cornerRadius = Theme.Radius.small
    tag.frame = CGRect(
      origin: CGPoint(x: bounds.width - whole.width - Theme.Space.small, y: Theme.Space.small),
      size: whole)
    duration.string = text
    duration.font = font
    duration.fontSize = font.pointSize
    duration.alignmentMode = .center
    duration.foregroundColor = Theme.OnPicture.tagText.cgColor
    duration.contentsScale = 2
    duration.frame = CGRect(
      x: 0, y: Theme.Space.tiny / 2, width: whole.width, height: size.height.rounded(.up))
    tag.addSublayer(duration)
    layer?.addSublayer(tag)
  }

  private func buildMessage() {
    let font = Theme.Face.label
    message.font = font
    message.fontSize = font.pointSize
    message.alignmentMode = .center
    message.truncationMode = .middle
    message.foregroundColor = Theme.OnPicture.tagText.cgColor
    message.contentsScale = 2
    messageBackground.cornerRadius = Theme.Radius.small
    messageBackground.isHidden = true
    messageBackground.addSublayer(message)
    let banner = Banner(frame: bounds)
    banner.wantsLayer = true
    banner.layer?.addSublayer(messageBackground)
    addSubview(banner)
  }

  /// Takes back what the card said.
  package func clearMessage() {
    messageBackground.isHidden = true
    durationTag.isHidden = false
  }

  /// Says what happened, over the picture.
  package func show(message text: String, isProblem: Bool) {
    let height = (text as NSString).size(withAttributes: [.font: Theme.Face.label]).height.rounded(
      .up)
    let whole = CGRect(
      x: Theme.Space.small,
      y: Theme.Space.small,
      width: bounds.width - 2 * Theme.Space.small,
      height: height + Theme.Space.small
    )
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    messageBackground.backgroundColor =
      (isProblem ? Theme.OnPicture.danger : Theme.OnPicture.tag).cgColor
    messageBackground.frame = whole
    message.frame = CGRect(
      x: Theme.Space.small, y: Theme.Space.tiny, width: whole.width - 2 * Theme.Space.small,
      height: height)
    message.string = text
    messageBackground.isHidden = false
    durationTag.isHidden = true
    CATransaction.commit()
    AccessibilityNotification.Announcement(text).post()
  }

  /// What the card says, if anything.
  package var messageText: String? { messageBackground.isHidden ? nil : message.string as? String }

  /// Shows or hides the buttons.
  package func setHovered(_ inside: Bool) {
    guard controls.isHidden == inside else { return }
    controls.isHidden = !inside
    if !inside { for button in buttons { button.isHovered = false } }
    hovered(inside)
  }

  // MARK: Mouse

  package override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
        owner: self))
  }

  /// The card moves below the pointer, so a distance has to be measured on the screen.
  private func positionOnScreen(_ event: NSEvent) -> CGPoint {
    host?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
  }

  private func button(at point: CGPoint) -> CardButton? {
    controls.isHidden ? nil : buttons.first { $0.frame.contains(point) }
  }

  package override func mouseMoved(with event: NSEvent) {
    setHovered(true)
    let target = button(at: convert(event.locationInWindow, from: nil))
    for button in buttons { button.isHovered = button === target }
  }

  package override func mouseExited(with event: NSEvent) {
    if pressed == nil { setHovered(false) }
  }

  package override func mouseDown(with event: NSEvent) {
    setHovered(true)
    let point = convert(event.locationInWindow, from: nil)
    let target = button(at: point)
    target?.isPressed = true
    pressed = (positionOnScreen(event), target)
  }

  package override func mouseDragged(with event: NSEvent) {
    guard let pressed else { return }
    let here = positionOnScreen(event)
    let movement = CGVector(dx: here.x - pressed.point.x, dy: here.y - pressed.point.y)
    if isSwiping {
      slide(to: movement.dx)
      return
    }
    guard max(abs(movement.dx), abs(movement.dy)) >= Self.dragDistance else { return }
    pressed.button?.isPressed = false
    if stack.leaves(movement) {
      isSwiping = true
      slide(to: movement.dx)
    } else {
      self.pressed = nil
      dragOut(with: event)
    }
  }

  package override func mouseUp(with event: NSEvent) {
    let target = pressed?.button
    pressed = nil
    target?.isPressed = false
    if isSwiping {
      endSlide()
    } else if let target, target === button(at: convert(event.locationInWindow, from: nil)) {
      target.press()
    }
  }

  // MARK: Swipe

  package override func scrollWheel(with event: NSEvent) {
    guard event.hasPreciseScrollingDeltas, event.momentumPhase.isEmpty else { return }
    if event.phase == .began || event.phase == .changed {
      let movement = CGVector(
        dx: slide + event.scrollingDeltaX, dy: slide == 0 ? event.scrollingDeltaY : 0)
      if isSwiping || stack.leaves(movement) {
        isSwiping = true
        slide(to: movement.dx)
      }
    } else if event.phase == .ended || event.phase == .cancelled, isSwiping {
      endSlide()
    }
  }

  private func slide(to distance: CGFloat) {
    slide = stack.side == .left ? min(0, distance) : max(0, distance)
    moved(slide)
  }

  private func endSlide() {
    let leaves = abs(slide) > bounds.width / 4
    slide = 0
    isSwiping = false
    released(leaves)
  }

  // MARK: Drag

  private func dragOut(with event: NSEvent) {
    guard let file = file() else { return }
    let item = NSDraggingItem(pasteboardWriter: file as NSURL)
    let size = thumbnail.points
    item.setDraggingFrame(
      CGRect(
        x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width,
        height: size.height),
      contents: dragImage()
    )
    beginDraggingSession(with: [item], event: event, source: self)
      .animatesToStartingPositionsOnCancelOrFail = true
  }

  private func dragImage() -> NSImage {
    NSImage(cgImage: thumbnail.image, size: thumbnail.points)
  }

  package func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  )
    -> NSDragOperation
  { context == .outsideApplication ? [.copy, .generic, .delete] : .copy }

  package func draggingSession(
    _ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation
  ) {
    ended(with: operation)
  }

  /// Hands on what the other program did with the file.
  package func ended(with operation: NSDragOperation) {
    setHovered(false)
    dropped(operation)
  }
}
