package import AppKit
package import NookshotCore

/// A window that takes keys without making this program the active one.
final class QuietPanel: NSPanel {
  private let takesKeys: Bool

  init(frame: CGRect, level: NSWindow.Level, takesKeys: Bool) {
    self.takesKeys = takesKeys
    super.init(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    self.level = level
    isReleasedWhenClosed = false
    hidesOnDeactivate = false
    isOpaque = false
    backgroundColor = .clear
    animationBehavior = .none
    canHide = false
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
  }

  /// The numbers of the panels that are on the screen. They do not belong in a picture.
  static var shown: Set<CGWindowID> {
    Set(
      NSApplication.shared.windows.filter { $0 is QuietPanel && $0.isVisible }.map {
        CGWindowID($0.windowNumber)
      })
  }

  override var canBecomeKey: Bool { takesKeys }
  override var canBecomeMain: Bool { false }
}

/// Lets the user choose an area or a window on frozen pictures of the displays.
@MainActor
package final class Overlay {
  private var panels: [QuietPanel] = []
  private var views: [OverlayView] = []
  private var selector: TargetSelector?
  private var answer: CheckedContinuation<TargetSelector.Outcome, Never>?
  private var film: FilmOptions?
  private var filmChanged: (FilmOptions) -> Void = { _ in }
  private let place: (NSPanel) -> Void

  /// `place` puts a finished panel on the screen.
  package init(place: @escaping (NSPanel) -> Void = { $0.orderFrontRegardless() }) {
    self.place = place
  }

  package var isOpen: Bool { answer != nil }
  /// The views of the displays while the user chooses.
  package var openViews: [OverlayView] { views }

  /// With `film` it is for a recording: a click beside all windows takes the display, and how it is recorded can be
  /// changed on the way.
  package func choose(
    _ mode: TargetSelector.Mode, on pictures: [DisplayPicture], windows: [WindowInfo],
    pointer: CGPoint, film: FilmOptions? = nil,
    filmChanged: @escaping (FilmOptions) -> Void = { _ in }
  ) async
    -> TargetSelector.Outcome
  {
    guard
      answer == nil,
      let selector = TargetSelector(
        mode: mode, displays: pictures.map(\.display), windows: windows, pointer: pointer,
        takesDisplays: film != nil)
    else { return .cancelled }
    self.selector = selector
    self.film = film
    self.filmChanged = filmChanged
    for picture in pictures {
      open(picture, isUnderPointer: picture.display.id == selector.display.id)
    }
    return await withCheckedContinuation { answer = $0 }
  }

  package func handle(_ input: TargetSelector.Input) {
    guard var selector else { return }
    let outcome = selector.handle(input)
    self.selector = selector
    if let outcome { return close(with: outcome) }
    for view in views { view.show(selector) }
  }

  /// Changes how the recording will be made.
  package func change(_ choice: FilmSwitch) {
    guard var film else { return }
    film.toggle(choice)
    self.film = film
    filmChanged(film)
    for view in views { view.show(film) }
  }

  private func open(_ picture: DisplayPicture, isUnderPointer: Bool) {
    let view = OverlayView(display: picture.display, picture: picture.picture)
    let panel = QuietPanel(
      frame: ScreenSpace.appKit(picture.display.frame), level: Theme.Layer.overlay, takesKeys: true)
    panel.isOpaque = true
    panel.contentView = view
    panel.acceptsMouseMovedEvents = true
    panel.initialFirstResponder = view
    view.input = { [weak self] in self?.handle($0) }
    view.choose = { [weak self] in self?.change($0) }
    if let film { view.show(film) }
    if let selector { view.show(selector) }
    views.append(view)
    panels.append(panel)
    place(panel)
    if isUnderPointer, panel.isVisible { panel.makeKey() }
  }

  private func close(with outcome: TargetSelector.Outcome) {
    for panel in panels {
      panel.orderOut(nil)
      panel.contentView = nil
    }
    panels = []
    views = []
    selector = nil
    film = nil
    answer?.resume(returning: outcome)
    answer = nil
  }
}

extension NSApplication {
  /// The numbers of the previews and overlays that are on the screen.
  package static var ownPanels: Set<CGWindowID> { QuietPanel.shown }
}

/// AppKit counts from the lower left of the main display, the rest of the system from its upper left.
@MainActor
package enum ScreenSpace {
  package static var mainHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

  package static func appKit(_ frame: CGRect, mainHeight: CGFloat = mainHeight) -> CGRect {
    CGRect(x: frame.minX, y: mainHeight - frame.maxY, width: frame.width, height: frame.height)
  }

  package static func system(_ frame: CGRect, mainHeight: CGFloat = mainHeight) -> CGRect {
    appKit(frame, mainHeight: mainHeight)
  }
}
