package import AppKit

/// Says one short thing on a picture. There is one kind, wherever it is.
package final class Tag: NSView {
  package struct Content: Equatable {
    package var icon: Icon?
    package var text: String
    package var isProblem = false

    package init(_ text: String, icon: Icon? = nil, isProblem: Bool = false) {
      self.text = text
      self.icon = icon
      self.isProblem = isProblem
    }
  }

  /// The symbol is as high as the figures beside it.
  private static let iconScale: CGFloat = 0.64
  private static let iconWidth: CGFloat = 8

  package var content: Content? {
    didSet {
      guard content != oldValue else { return }
      isHidden = content == nil
      needsDisplay = true
    }
  }

  package init(_ content: Content? = nil) {
    self.content = content
    super.init(frame: .zero)
    wantsLayer = true
    isHidden = content == nil
    setAccessibilityElement(false)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  package override var isFlipped: Bool { true }
  package override func hitTest(_ point: NSPoint) -> NSView? { nil }

  /// How wide the words may be. A text that was made shorter to fit is not made shorter again when it is drawn.
  private var most: CGFloat = .infinity

  private var words: Words {
    Words(content?.text ?? "", Theme.Face.figures, Theme.OnPicture.text, width: most)
  }

  private var iconRoom: CGFloat { content?.icon == nil ? 0 : Self.iconWidth + Theme.Space.tiny }

  /// The size the content wants, up to `width`.
  package func size(upTo width: CGFloat = .infinity) -> CGSize {
    let room = 2 * Theme.Space.small + iconRoom
    most = width - room
    return CGSize(width: min(width, words.width + room), height: Theme.Size.tag)
  }

  package override func draw(_ dirtyRect: NSRect) {
    guard let context = NSGraphicsContext.current?.cgContext, let content else { return }
    context.fillPlate(
      bounds, content.isProblem ? Theme.OnPicture.danger : Theme.OnPicture.plate)
    var room = bounds.insetBy(dx: Theme.Space.small, dy: 0)
    if let icon = content.icon {
      icon.draw(
        in: context,
        CGRect(x: room.minX, y: 0, width: Self.iconWidth, height: bounds.height),
        color: Theme.OnPicture.text, scale: Self.iconScale)
      room.origin.x += iconRoom
      room.size.width -= iconRoom
    }
    words.draw(in: context, room, .left)
  }
}
