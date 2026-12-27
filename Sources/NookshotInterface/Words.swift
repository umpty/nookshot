import AppKit
import CoreText
import NookshotCore

/// One line of text that is placed by its letters, not by the room that its font keeps above and below them.
@MainActor
struct Words {
  let font: NSFont
  private let line: CTLine

  init(_ text: String, _ font: NSFont, _ color: NSColor, width: CGFloat = .infinity) {
    self.font = font
    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    let whole = CTLineCreateWithAttributedString(
      NSAttributedString(string: text, attributes: attributes))
    let dots = CTLineCreateWithAttributedString(
      NSAttributedString(string: "…", attributes: attributes))
    line =
      CTLineGetBoundsWithOptions(whole, []).width <= width
      ? whole : CTLineCreateTruncatedLine(whole, width, .middle, dots) ?? whole
  }

  /// The width in whole points.
  var width: CGFloat { CTLineGetBoundsWithOptions(line, []).width.rounded(.up) }

  /// Draws with the capitals in the middle of the height of `area`. The origin is the upper left.
  func draw(in context: CGContext, _ area: CGRect, _ alignment: NSTextAlignment = .center) {
    let pixel = context.pixel
    let room = area.width - CTLineGetBoundsWithOptions(line, []).width
    let start: CGFloat =
      switch alignment {
      case .left: 0
      case .right: room
      default: room / 2
      }
    let capitals = (font.capHeight / pixel).rounded() * pixel
    let base = ((area.midY + capitals / 2) / pixel).rounded() * pixel
    context.saveGState()
    context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    context.textPosition = CGPoint(x: ((area.minX + start) / pixel).rounded() * pixel, y: base)
    CTLineDraw(line, context)
    context.restoreGState()
  }
}

extension NSView {
  /// Fades to `alpha`, at once when motion is not wanted or nothing is seen anyway.
  func fade(to alpha: CGFloat, in duration: Double) {
    guard host?.isVisible == true, !Theme.reducesMotion else {
      alphaValue = alpha
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = alpha > 0 ? Theme.Curve.enter : Theme.Curve.leave
      animator().alphaValue = alpha
    }
  }
}

extension NSView {
  /// Moves to `place`, at once when motion is not wanted or nothing is seen anyway.
  func move(to place: CGPoint, in duration: Double) {
    guard frame.origin != place else { return }
    guard host?.isVisible == true, !Theme.reducesMotion, alphaValue > 0 else {
      setFrameOrigin(place)
      return
    }
    NSAnimationContext.runAnimationGroup { context in
      context.duration = duration
      context.timingFunction = Theme.Curve.enter
      animator().setFrameOrigin(place)
    }
  }
}

extension CGContext {
  /// Fills a shape with full round ends, and lights up the inside of its edge.
  func fillPlate(_ area: CGRect, _ color: NSColor, rim: NSColor? = Theme.OnPicture.rim) {
    let radius = area.height / 2
    addPath(CGPath.round(area, radius))
    setFillColor(color.cgColor)
    fillPath()
    guard let rim else { return }
    let half = pixel / 2
    addPath(
      CGPath.round(area.insetBy(dx: half, dy: half), radius - half))
    setStrokeColor(rim.cgColor)
    setLineWidth(pixel)
    strokePath()
  }
}
