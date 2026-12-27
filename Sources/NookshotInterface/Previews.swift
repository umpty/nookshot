package import AppKit
package import NookshotCore

/// Holds the capture behind a preview.
@MainActor
package protocol PreviewOwner: AnyObject {
  func act(_ action: CardAction, on id: UUID)
  /// The file to drag out, if it is ready.
  func file(of id: UUID) -> URL?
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
    let display: CGDirectDisplayID
    fileprivate weak var owner: (any PreviewOwner)?
    var isLeaving = false

    init(
      id: UUID, card: PreviewCard, panel: NSPanel, display: CGDirectDisplayID,
      owner: any PreviewOwner
    ) {
      self.id = id
      self.owner = owner
      self.card = card
      self.panel = panel
      self.display = display
    }
  }

  package private(set) var entries: [Entry] = []
  private let hotKeys: any HotKeys
  private let preferences: () -> Preferences
  private let place: (NSPanel) -> Void
  private var hoverKeys: [HotKeyRegistration] = []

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
    id: UUID, thumbnail: Bitmap, duration: Double? = nil, on display: CGDirectDisplayID,
    owner: any PreviewOwner
  ) {
    let preferences = preferences()
    let stack = PreviewStack(side: preferences.previewSide)
    let size = preferences.previewSize.card(for: thumbnail.points)
    let card = PreviewCard(
      size: size, thumbnail: thumbnail, duration: duration, stack: stack,
      keys: keys().mapValues(\.label))
    let panel = QuietPanel(
      frame: CGRect(origin: .zero, size: size), level: Theme.Layer.preview, takesKeys: false)
    panel.contentView = card
    panel.hasShadow = true
    panel.title = duration == nil ? "Screenshot" : "Recording"
    let entry = Entry(id: id, card: card, panel: panel, display: display, owner: owner)
    card.act = { [weak self] in self?.act($0, on: id) }
    card.file = { [weak entry] in entry?.owner?.file(of: id) }
    card.hovered = { [weak self] in self?.setKeys(for: $0 ? id : nil) }
    card.moved = { [weak self] in self?.slide(entry, by: $0) }
    card.released = { [weak self] in $0 ? self?.close(id) : self?.arrange(animated: true) }
    card.dropped = { [weak self] operation in
      if operation.contains(.delete) {
        self?.act(.delete, on: id)
      } else if !operation.isEmpty {
        self?.close(id)
      }
    }
    entries.insert(entry, at: 0)
    arrange(animated: true, entering: entry)
    place(panel)
    changed()
  }

  private func act(_ action: CardAction, on id: UUID) {
    entries.first { $0.id == id }?.owner?.act(action, on: id)
  }

  package func clearMessage(on id: UUID) { entries.first { $0.id == id }?.card.clearMessage() }

  package func say(_ text: String, on id: UUID, isProblem: Bool = false) {
    entries.first { $0.id == id }?.card.show(message: text, isProblem: isProblem)
  }

  package func close(_ id: UUID) {
    guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
    let entry = entries.remove(at: index)
    entry.isLeaving = true
    setKeys(for: nil)
    let outside = outside(entry)
    if entry.panel.isVisible, !Theme.reducesMotion {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = Theme.Duration.leave
        context.timingFunction = CAMediaTimingFunction(name: .easeIn)
        entry.panel.animator().setFrame(
          CGRect(origin: outside, size: entry.panel.frame.size), display: true)
        entry.panel.animator().alphaValue = 0
      } completionHandler: {
        MainActor.assumeIsolated { entry.panel.close() }
      }
    } else {
      entry.panel.close()
    }
    arrange(animated: true)
    entry.owner?.previewClosed(id)
    changed()
  }

  /// Places all previews again, after a change of the displays or the preferences.
  package func arrange(animated: Bool = false) { arrange(animated: animated, entering: nil) }

  private func arrange(animated: Bool, entering: Entry?) {
    let stack = PreviewStack(side: preferences().previewSide)
    var overflow: [UUID] = []
    for (display, entries) in Dictionary(grouping: entries, by: \.display) {
      let area = usableArea(display)
      let frames = stack.frames(for: entries.map(\.card.frame.size), in: area)
      for (index, entry) in entries.enumerated() {
        guard index < frames.count else {
          overflow.append(entry.id)
          continue
        }
        if entry === entering {
          entry.panel.setFrame(frames[index], display: false)
          enter(entry)
        } else {
          move(entry, to: frames[index].origin, animated: animated)
        }
      }
    }
    for id in overflow { close(id) }
  }

  private func enter(_ entry: Entry) {
    guard !Theme.reducesMotion else { return }
    entry.panel.alphaValue = 0
    NSAnimationContext.runAnimationGroup { context in
      context.duration = Theme.Duration.enter
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      entry.panel.animator().alphaValue = 1
    }
  }

  private func move(_ entry: Entry, to origin: CGPoint, animated: Bool) {
    guard entry.panel.frame.origin != origin else { return }
    if animated, entry.panel.isVisible, !Theme.reducesMotion {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = Theme.Duration.enter
        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
        entry.panel.animator().setFrame(
          CGRect(origin: origin, size: entry.panel.frame.size), display: true)
      }
    } else {
      entry.panel.setFrameOrigin(origin)
    }
  }

  private func slide(_ entry: Entry, by distance: CGFloat) {
    let area = usableArea(entry.display)
    let rest =
      preferences().previewSide == .left
      ? area.minX + PreviewStack.margin : area.maxX - PreviewStack.margin - entry.panel.frame.width
    entry.panel.setFrameOrigin(CGPoint(x: rest + distance, y: entry.panel.frame.minY))
  }

  private func outside(_ entry: Entry) -> CGPoint {
    let distance = entry.panel.frame.width / 2
    let step = preferences().previewSide == .left ? -distance : distance
    return CGPoint(x: entry.panel.frame.minX + step, y: entry.panel.frame.minY)
  }

  /// While the pointer is on a card its keys work, without taking the keyboard from the program in use.
  private func setKeys(for id: UUID?) {
    for key in hoverKeys { key.release() }
    hoverKeys = []
    guard let id else { return }
    for (action, shortcut) in keys() {
      let result = hotKeys.register(shortcut) { [weak self] in self?.act(action, on: id) }
      if case .success(let registration) = result { hoverKeys.append(registration) }
    }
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

extension NSScreen {
  package var displayID: CGDirectDisplayID {
    (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
  }

  package static func with(id: CGDirectDisplayID) -> NSScreen? {
    screens.first { $0.displayID == id } ?? screens.first
  }
}
