package import AppKit
package import NookshotCore

/// Holds the capture behind a preview.
@MainActor
package protocol PreviewOwner: AnyObject {
  func act(_ action: CardAction, on id: UUID)
  /// The file to drag out, if it is ready.
  func file(of id: UUID) -> URL?
  /// Another program took the file, and may still read it.
  func fileWasTaken(of id: UUID)
  /// Somebody took care of the capture.
  func previewClosed(_ id: UUID)
}

/// The previews on the screen and what happens to them.
@MainActor
package final class Previews {
  @MainActor
  package final class Entry {
    package let id: UUID
    package let card: PreviewCard
    let panel: NSPanel
    /// Lies below the panel and lets the mouse through, which a shadow of the panel itself would not.
    package let shadow: NSPanel
    let display: CGDirectDisplayID
    fileprivate weak var owner: (any PreviewOwner)?
    /// Whether there is room for it.
    package fileprivate(set) var isShown = false

    init(
      id: UUID, card: PreviewCard, panel: NSPanel, shadow: NSPanel, display: CGDirectDisplayID,
      owner: any PreviewOwner
    ) {
      self.id = id
      self.owner = owner
      self.card = card
      self.panel = panel
      self.shadow = shadow
      self.display = display
    }
  }

  package private(set) var entries: [Entry] = []
  private let hotKeys: any HotKeys
  private let preferences: () -> Preferences
  private let place: (NSPanel) -> Void
  private var hoverKeys: [HotKeyRegistration] = []
  /// The card that the keys belong to.
  private var keyOwner: UUID?

  package var changed: () -> Void = {}
  /// The usable part of a display in the coordinates of AppKit.
  package var usableArea: (CGDirectDisplayID) -> CGRect = {
    NSScreen.with(id: $0)?.visibleFrame ?? .zero
  }

  package init(
    hotKeys: any HotKeys,
    preferences: @escaping () -> Preferences,
    place: @escaping (NSPanel) -> Void = { $0.orderFrontRegardless() }
  ) {
    self.hotKeys = hotKeys
    self.preferences = preferences
    self.place = place
  }

  package func show(
    id: UUID, picture: Bitmap, duration: Double? = nil, on display: CGDirectDisplayID,
    owner: any PreviewOwner
  ) {
    let preferences = preferences()
    let stack = PreviewStack(side: preferences.previewSide)
    let size = picture.points
    let card = PreviewCard(
      picture: picture, duration: duration, stack: stack, keys: keys().mapValues(\.label))
    let panel = QuietPanel(
      frame: CGRect(origin: .zero, size: size), level: Theme.Layer.preview, takesKeys: false)
    panel.contentView = card
    panel.hasShadow = false
    let shadow = QuietPanel(
      frame: CardShadow.frame(around: panel.frame), level: Theme.Layer.preview, takesKeys: false)
    shadow.contentView = CardShadow()
    shadow.hasShadow = false
    shadow.ignoresMouseEvents = true
    panel.title = duration == nil ? "Screenshot" : "Recording"
    let entry = Entry(
      id: id, card: card, panel: panel, shadow: shadow, display: display, owner: owner)
    card.act = { [weak self] in self?.act($0, on: id) }
    card.file = { [weak entry] in entry?.owner?.file(of: id) }
    card.hovered = { [weak self] in $0 ? self?.setKeys(for: id) : self?.dropKeys(of: id) }
    card.moved = { [weak self, weak entry] distance in
      if let entry { self?.slide(entry, by: distance) }
    }
    card.released = { [weak self] in $0 ? self?.close(id) : self?.arrange(animated: true) }
    card.dropped = { [weak self] operation in
      if operation.contains(.delete) {
        self?.act(.delete, on: id)
      } else if !operation.isEmpty {
        self?.entries.first { $0.id == id }?.owner?.fileWasTaken(of: id)
        self?.close(id)
      }
    }
    entries.insert(entry, at: 0)
    arrange(animated: true, entering: entry)
    changed()
  }

  private func act(_ action: CardAction, on id: UUID) {
    entries.first { $0.id == id }?.owner?.act(action, on: id)
  }

  package func clearMessage(on id: UUID) { entries.first { $0.id == id }?.card.clearMessage() }

  package func say(_ text: String, on id: UUID, isProblem: Bool = false) {
    entries.first { $0.id == id }?.card.show(message: text, isProblem: isProblem)
  }

  /// Takes the preview away. Its owner hears of it, unless the capture only moves to a window.
  package func close(_ id: UUID, tellsOwner: Bool = true) {
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
    let entry = entries.remove(at: index)
    dropKeys(of: id)
    leave(entry)
    arrange(animated: true)
    if tellsOwner { entry.owner?.previewClosed(id) }
    changed()
  }

  /// Closes every preview, as if each was closed by hand.
  package func closeAll() { for id in entries.map(\.id) { close(id) } }

  /// Places all previews again, after a change of the displays or the preferences.
  package func arrange(animated: Bool = false) { arrange(animated: animated, entering: nil) }

  private func arrange(animated: Bool, entering: Entry?) {
    let stack = PreviewStack(side: preferences().previewSide)
    for (display, entries) in Dictionary(grouping: entries, by: \.display) {
      let area = usableArea(display)
      let frames = stack.frames(for: entries.map(\.card.frame.size), in: area)
      for (index, entry) in entries.enumerated() {
        // One without room waits, and comes back when others are gone.
        guard index < frames.count else {
          entry.isShown = false
          hide(entry)
          continue
        }
        if !entry.isShown {
          entry.isShown = true
          enter(entry, at: frames[index].origin)
          // One that comes back lies below the newer ones, and so does its shadow.
          if index > 0, entry.panel.isVisible {
            entry.panel.order(.below, relativeTo: entries[index - 1].shadow.windowNumber)
          }
        } else {
          move(entry, to: frames[index].origin, animated: animated)
        }
      }
    }
  }

  // MARK: Movement

  /// Comes in from the side where it will leave.
  private func enter(_ entry: Entry, at origin: CGPoint) {
    let moves = !Theme.reducesMotion
    entry.panel.setFrameOrigin(moves ? beside(origin) : origin)
    entry.shadow.setFrameOrigin(CardShadow.frame(around: entry.panel.frame).origin)
    place(entry.panel)
    guard entry.panel.isVisible else { return entry.panel.setFrameOrigin(origin) }
    entry.panel.addChildWindow(entry.shadow, ordered: .below)
    guard moves else { return }
    entry.panel.alphaValue = 0
    entry.shadow.alphaValue = 0
    animate(Theme.Duration.enter, Theme.Curve.enter) {
      entry.panel.animator().setFrame(
        CGRect(origin: origin, size: entry.panel.frame.size), display: true)
      entry.panel.animator().alphaValue = 1
      entry.shadow.animator().alphaValue = 1
    }
  }

  private func leave(_ entry: Entry) {
    guard entry.panel.isVisible, !Theme.reducesMotion else { return hide(entry, forGood: true) }
    let outside = beside(entry.panel.frame.origin)
    animate(Theme.Duration.leave, Theme.Curve.leave) {
      entry.panel.animator().setFrame(
        CGRect(origin: outside, size: entry.panel.frame.size), display: true)
      entry.panel.animator().alphaValue = 0
      entry.shadow.animator().alphaValue = 0
    } then: { [weak self] in
      self?.hide(entry, forGood: true)
    }
  }

  private func hide(_ entry: Entry, forGood: Bool = false) {
    entry.panel.removeChildWindow(entry.shadow)
    for panel in [entry.shadow, entry.panel] { forGood ? panel.close() : panel.orderOut(nil) }
  }

  private func move(_ entry: Entry, to origin: CGPoint, animated: Bool) {
    guard entry.panel.frame.origin != origin else { return }
    guard animated, entry.panel.isVisible, !Theme.reducesMotion else {
      return entry.panel.setFrameOrigin(origin)
    }
    animate(Theme.Duration.enter, Theme.Curve.enter) {
      entry.panel.animator().setFrame(
        CGRect(origin: origin, size: entry.panel.frame.size), display: true)
    }
  }

  private func animate(
    _ duration: Double, _ curve: CAMediaTimingFunction, _ changes: () -> Void,
    then: @escaping @MainActor () -> Void = {}
  ) {
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = curve
      changes()
    } completionHandler: {
      MainActor.assumeIsolated { then() }
    }
  }

  /// A little to the side of `origin`, on the way out of the screen.
  private func beside(_ origin: CGPoint) -> CGPoint {
    let step = preferences().previewSide == .left ? -Theme.Space.huge : Theme.Space.huge
    return CGPoint(x: origin.x + step, y: origin.y)
  }

  private func slide(_ entry: Entry, by distance: CGFloat) {
    let area = usableArea(entry.display)
    let rest =
      preferences().previewSide == .left
      ? area.minX + PreviewStack.margin : area.maxX - PreviewStack.margin - entry.panel.frame.width
    entry.panel.setFrameOrigin(CGPoint(x: rest + distance, y: entry.panel.frame.minY))
  }

  /// While the pointer is on a card its keys work, without taking the keyboard from the program in use.
  private func setKeys(for id: UUID) {
    for key in hoverKeys { key.release() }
    hoverKeys = []
    keyOwner = id
    for (action, shortcut) in keys() {
      let result = hotKeys.register(shortcut) { [weak self] in self?.act(action, on: id) }
      if case .success(let registration) = result { hoverKeys.append(registration) }
    }
  }

  /// Gives the keys back, unless the pointer is on another card by now, which has them then.
  private func dropKeys(of id: UUID) {
    guard keyOwner == id else { return }
    for key in hoverKeys { key.release() }
    hoverKeys = []
    keyOwner = nil
  }

  /// The keys of a card. Those that take a capture keep doing that.
  private func keys() -> [CardAction: Shortcut] {
    let taken = Set(preferences().shortcuts.values)
    let pairs = CardAction.allCases.compactMap { action -> (CardAction, Shortcut)? in
      let free = [action.shortcut, action.otherShortcut].compactMap(\.self).first {
        !taken.contains($0)
      }
      return free.map { (action, $0) }
    }
    return Dictionary(uniqueKeysWithValues: pairs)
  }
}

/// The shadow of a card, without what the card covers.
package final class CardShadow: NSView {
  package static func frame(around card: CGRect) -> CGRect {
    card.insetBy(dx: -Theme.Shadow.room, dy: -Theme.Shadow.room)
  }

  package override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext else { return }
    let card = bounds.insetBy(dx: Theme.Shadow.room, dy: Theme.Shadow.room)
    let radius = Theme.Radius.card
    let edge = CGPath.round(card, radius)
    context.addRect(bounds)
    context.addPath(edge)
    context.clip(using: .evenOdd)
    for shadow in [Theme.Shadow.light, Theme.Shadow.far, Theme.Shadow.close] {
      context.castShadow(
        of: card, radius: radius, blur: shadow.blur, drop: shadow.drop,
        color: CGColor(gray: shadow.gray, alpha: shadow.alpha))
    }
  }
}

extension NSScreen {
  package var displayID: CGDirectDisplayID {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
  }

  package static func with(id: CGDirectDisplayID) -> NSScreen? {
    screens.first { $0.displayID == id } ?? screens.first
  }
}
