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

/// The small picture in the corner. A click is a button, a drag takes the file out, a swipe to the edge closes it.
package final class PreviewCard: NSView, NSDraggingSource {
  private static let dragDistance: CGFloat = 4

  private let controls = CardControls()
  private let veil = NSView()
  private let label = Tag()
  private var buttons: [CardAction: CardButton] = [:]
  private var pressed: (point: CGPoint, button: CardButton?)?
  private var slide: CGFloat = 0
  private var isSwiping = false
  private let stack: PreviewStack
  private let picture: Bitmap
  private let duration: Tag.Content?
  private let keys: [CardAction: String]
  package private(set) var isHovered = false

  var act: (CardAction) -> Void = { _ in }
  var hovered: (Bool) -> Void = { _ in }
  /// Moves the card sideways while a finger holds it, and says at the end whether it was let go outside.
  var moved: (CGFloat) -> Void = { _ in }
  var released: (Bool) -> Void = { _ in }
  /// The file to drag out.
  var file: () -> URL? = { nil }
  var dropped: (NSDragOperation) -> Void = { _ in }

  /// `picture` has the size of the card. `keys` are the labels of the shortcuts that work on it. A recording has a
  /// `duration` in seconds.
  package init(
    picture: Bitmap, duration: Double? = nil, stack: PreviewStack, keys: [CardAction: String] = [:]
  ) {
    self.stack = stack
    self.keys = keys
    self.picture = picture
    self.duration = duration.map { Tag.Content($0.clock, icon: .play) }
    super.init(frame: CGRect(origin: .zero, size: picture.points))
    wantsLayer = true
    controls.frame = bounds
    controls.wantsLayer = true
    controls.alphaValue = 0
    veil.frame = bounds
    veil.wantsLayer = true
    veil.layer?.backgroundColor = Theme.OnPicture.veil.cgColor
    veil.layer?.cornerRadius = Theme.Radius.card
    controls.addSubview(veil)
    addSubview(controls)
    addButtons()
    addSubview(label)
    say(self.duration)
    setAccessibilityElement(true)
    setAccessibilityRole(.group)
    setAccessibilityLabel(duration.map { "Recording, \($0.clock)" } ?? "Screenshot")
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var isFlipped: Bool { true }
  package override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  package override func accessibilityChildren() -> [Any]? {
    CardAction.allCases.compactMap { buttons[$0] }
  }

  package override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    draw(in: context, bounds)
  }

  /// The card without its buttons, as large as `area`.
  private func draw(in context: CGContext, _ area: CGRect) {
    context.drawCard(
      picture.image, in: area, radius: Theme.Radius.card * area.width / bounds.width)
  }

  // MARK: Buttons

  private func add(
    _ action: CardAction, _ face: CardButton.Face, isMain: Bool = false, isDangerous: Bool = false
  ) -> CardButton {
    let button = CardButton(
      face, key: keys[action] ?? action.shortcut.label, isMain: isMain, isDangerous: isDangerous
    ) { [weak self] in self?.act(action) }
    buttons[action] = button
    controls.addSubview(button)
    return button
  }

  /// Everything keeps the same distance to the edge: two corners at the top and a row of three at the bottom.
  private func addButtons() {
    let space = Theme.Space.small
    let side = Theme.Size.control
    let close = add(.close, .icon(.close, label: CardAction.close.label))
    let delete = add(.delete, .icon(.trash, label: CardAction.delete.label), isDangerous: true)
    close.setFrameOrigin(CGPoint(x: space, y: space))
    delete.setFrameOrigin(CGPoint(x: bounds.width - space - side, y: space))
    let row = [CardAction.copy, .edit, .save].map { action in
      add(action, .word(action.label), isMain: action == .copy)
    }
    let count = CGFloat(row.count)
    let width = ((bounds.width - (count + 1) * space) / count).rounded(.down)
    for (index, button) in row.enumerated() {
      button.frame = CGRect(
        x: space + CGFloat(index) * (width + space), y: bounds.height - space - side,
        width: width, height: side)
    }
  }

  // MARK: Tag

  private func say(_ content: Tag.Content?) {
    label.content = content
    guard content != nil else { return }
    let space = Theme.Space.small
    let size = label.size(upTo: bounds.width - 2 * space)
    label.frame = CGRect(origin: tagPlace(size), size: size)
    label.alphaValue = isTagSeen ? 1 : 0
  }

  /// The duration makes room for the buttons, and a message does not.
  private var isTagSeen: Bool { !isHovered || label.content != duration }

  /// The lower left, or right above the buttons while they are there.
  private func tagPlace(_ size: CGSize) -> CGPoint {
    let space = Theme.Space.small
    let row = isHovered ? space + Theme.Size.control : 0
    return CGPoint(x: space, y: bounds.height - space - row - size.height)
  }

  /// Puts the tag where it belongs now. The duration stays in its place and fades.
  private func arrangeTag() {
    label.fade(to: isTagSeen ? 1 : 0, in: Theme.Duration.hover)
    if label.content != duration || !isHovered {
      label.move(to: tagPlace(label.frame.size), in: Theme.Duration.hover)
    }
  }

  /// Takes back what the card said.
  package func clearMessage() { say(duration) }

  /// Says what happened, in the place of the duration.
  package func show(message text: String, isProblem: Bool) {
    say(Tag.Content(text, isProblem: isProblem))
    AccessibilityNotification.Announcement(text).post()
  }

  /// What the card says, if anything.
  package var messageText: String? {
    label.content == duration ? nil : label.content?.text
  }

  /// Shows or hides the buttons.
  package func setHovered(_ inside: Bool) {
    guard isHovered != inside else { return }
    isHovered = inside
    controls.fade(to: inside ? 1 : 0, in: Theme.Duration.hover)
    arrangeTag()
    if !inside { for button in buttons.values { button.state = .normal } }
    hovered(inside)
  }

  /// Draws a button in one of its states.
  package func show(_ state: CardButton.State, of action: CardAction) {
    buttons[action]?.state = state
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
    isHovered ? buttons.values.first { $0.frame.contains(point) } : nil
  }

  package override func mouseMoved(with event: NSEvent) {
    setHovered(true)
    let target = button(at: convert(event.locationInWindow, from: nil))
    for button in buttons.values { button.state = button === target ? .hovered : .normal }
  }

  package override func mouseExited(with event: NSEvent) {
    if pressed == nil { setHovered(false) }
  }

  package override func mouseDown(with event: NSEvent) {
    setHovered(true)
    let point = convert(event.locationInWindow, from: nil)
    let target = button(at: point)
    target?.state = .pressed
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
    pressed.button?.state = .normal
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
    target?.state = .hovered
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
    let width = Theme.Size.dragWidth
    let size = CGSize(width: width, height: (width * bounds.height / bounds.width).rounded())
    let image = NSImage(size: size, flipped: true) { [weak self] area in
      guard let self, let context = NSGraphicsContext.current?.cgContext else { return false }
      draw(in: context, area)
      return true
    }
    // The card shrinks around the place where it was taken.
    let hand = convert(event.locationInWindow, from: nil)
    let area = CGRect(
      x: hand.x - size.width * hand.x / bounds.width,
      y: hand.y - size.height * hand.y / bounds.height, width: size.width, height: size.height)
    item.setDraggingFrame(area, contents: image)
    beginDraggingSession(with: [item], event: event, source: self)
      .animatesToStartingPositionsOnCancelOrFail = true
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

/// Holds the buttons. Its origin is that of the card, which looks for the button below the pointer.
private final class CardControls: NSView {
  override var isFlipped: Bool { true }
}

extension Bitmap {
  /// The picture as it lies in a card of this application, for a display of double density.
  package func asCard(_ size: CGSize) throws -> Bitmap {
    try card(size, scale: 2)
  }
}

extension CGContext {
  /// Draws the shadow of a card. What casts it ends a pixel inside of the card, or it would be seen as a thin dark line
  /// at the round corners.
  func castShadow(
    of card: CGRect, radius: CGFloat, blur: CGFloat, drop: CGFloat, color: CGColor
  ) {
    saveGState()
    // Shadows are measured in pixels, whatever the scale is.
    setShadow(offset: CGSize(width: 0, height: -drop / pixel), blur: blur / pixel, color: color)
    addPath(CGPath.round(card.insetBy(dx: pixel, dy: pixel), radius - pixel))
    setFillColor(gray: 0, alpha: 1)
    fillPath()
    restoreGState()
  }

  /// Draws `picture` with round corners, and in a list with a small `shadow` around it, light in a dark window. The
  /// origin is the upper left.
  func drawCard(
    _ picture: CGImage, in area: CGRect, radius: CGFloat, shadow: NSColor? = nil
  ) {
    let edge = CGPath.round(area, radius)
    if let shadow {
      castShadow(
        of: area, radius: radius, blur: Theme.Shadow.inList, drop: 0, color: shadow.cgColor)
    }
    saveGState()
    addPath(edge)
    clip()
    translateBy(x: 0, y: area.maxY + area.minY)
    scaleBy(x: 1, y: -1)
    interpolationQuality = .high
    draw(picture, in: area)
    restoreGState()
  }
}
