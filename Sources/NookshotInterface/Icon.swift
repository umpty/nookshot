package import AppKit
import NookshotCore

/// All symbols of the application, drawn on one square of 20 points with one line and one height.
///
/// The system has most of them, but each with a size and a weight of its own.
package enum Icon: String, CaseIterable, Sendable {
  case select, arrow, line, rectangle, ellipse, pen, highlighter
  case text, step
  case blur, pixelate, cover, spotlight
  case crop
  case share, save, copy, edit, trash, close
  case play, pause
  case gif, sound, soundOff, microphone, microphoneOff, pointer, click
  case warning, unfold

  package static let side: CGFloat = 20

  /// The symbols that stand side by side.
  package static let groups: [[Icon]] = [
    [.select, .arrow, .line, .rectangle, .ellipse, .pen, .highlighter],
    [.text, .step], [.blur, .pixelate, .cover, .spotlight, .crop],
    [.share, .save, .copy, .trash], [.play, .pause],
    [.gif, .sound, .soundOff, .microphone, .microphoneOff, .pointer, .click],
  ]

  /// Draws the symbol in the middle of `area`, larger or smaller than it is with `scale`. The origin is the upper left.
  package func draw(in context: CGContext, _ area: CGRect, color: NSColor, scale: CGFloat = 1) {
    context.saveGState()
    defer { context.restoreGState() }
    let side = Self.side * scale
    context.translateBy(x: area.midX - side / 2, y: area.midY - side / 2)
    context.scaleBy(x: scale, y: scale)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(Theme.Line.icon)
    context.setStrokeColor(color.cgColor)
    context.setFillColor(color.cgColor)
    context.setAlpha(color.alphaComponent)
    context.setStrokeColor(color.withAlphaComponent(1).cgColor)
    context.setFillColor(color.withAlphaComponent(1).cgColor)
    // Lines that cross would be darker there if each of them were transparent.
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    let pen = Pen(context: context)
    draw(with: pen)
    context.endTransparencyLayer()
  }

  /// A picture that takes the colour of what holds it.
  package func image(scale: CGFloat = 1) -> NSImage {
    let side = Self.side * scale
    let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { bounds in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      draw(in: context, bounds, color: .black, scale: scale)
      return true
    }
    image.isTemplate = true
    return image
  }

  private struct Pen {
    let context: CGContext

    func line(_ points: (CGFloat, CGFloat)..., closes: Bool = false) {
      path(points, closes)
      context.strokePath()
    }

    func shape(_ points: (CGFloat, CGFloat)...) {
      path(points, true)
      context.drawPath(using: .fillStroke)
    }

    private func path(_ points: [(CGFloat, CGFloat)], _ closes: Bool) {
      context.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
      if closes { context.closePath() }
    }

    func box(
      _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ radius: CGFloat,
      fills: Bool = false
    ) {
      context.addPath(
        CGPath.round(CGRect(x: x, y: y, width: width, height: height), radius))
      fills ? context.fillPath() : context.strokePath()
    }

    func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, fills: Bool = false) {
      let area = CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)
      fills ? context.fillEllipse(in: area) : context.strokeEllipse(in: area)
    }

    /// A part of a circle that opens to the left.
    func wave(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
      context.addArc(
        center: CGPoint(x: x, y: y), radius: radius, startAngle: -.pi / 4, endAngle: .pi / 4,
        clockwise: false)
      context.strokePath()
    }

    /// The stroke through a symbol for something that is off, with room around it.
    func slash() {
      context.saveGState()
      context.setBlendMode(.clear)
      context.setLineWidth(3 * Theme.Line.icon)
      line((3.75, 3.75), (16.25, 16.25))
      context.restoreGState()
      line((3.75, 3.75), (16.25, 16.25))
    }
  }

  private func draw(with pen: Pen) {
    switch self {
    case .select, .pointer:
      pen.line(
        (5.25, 3.75), (5.25, 14.5), (8.25, 11.9), (10.25, 16.25), (12.25, 15.35), (10.3, 11.1),
        (14.25, 10.9), closes: true)
    case .arrow:
      pen.line((4.25, 15.75), (15.75, 4.25))
      pen.line((8.25, 4.25), (15.75, 4.25), (15.75, 11.75))
    case .line: pen.line((4.25, 15.75), (15.75, 4.25))
    case .rectangle: pen.box(3.25, 4.25, 13.5, 11.5, 2)
    case .ellipse: pen.circle(10, 10, 6.25)
    case .pen: drawPen(pen)
    case .highlighter: drawHighlighter(pen)
    case .text:
      pen.line((4.75, 6.25), (4.75, 4.25), (15.25, 4.25), (15.25, 6.25))
      pen.line((10, 4.25), (10, 15.75))
      pen.line((8, 15.75), (12, 15.75))
    case .step:
      pen.circle(10, 10, 6.25)
      pen.line((8.75, 8.35), (10.5, 7.25), (10.5, 12.75))
    case .blur: drawDrop(pen)
    case .pixelate:
      for (column, row) in [(0, 0), (2, 0), (1, 1), (0, 2), (2, 2)] {
        pen.box(4 + 4 * CGFloat(column), 4 + 4 * CGFloat(row), 4, 4, 0.5, fills: true)
      }
    case .cover: pen.box(2.5, 3.5, 15, 13, 2.75, fills: true)
    case .spotlight:
      pen.context.addPath(
        CGPath.round(CGRect(x: 2.5, y: 3.5, width: 15, height: 13), 2.75))
      pen.context.addEllipse(in: CGRect(x: 6.25, y: 6.25, width: 7.5, height: 7.5))
      pen.context.fillPath(using: .evenOdd)
    case .crop:
      pen.line((6.25, 3.75), (6.25, 13.75), (16.25, 13.75))
      pen.line((3.75, 6.25), (13.75, 6.25), (13.75, 16.25))
    case .share:
      pen.line((7, 8.25), (4.75, 8.25), (4.75, 16.25), (15.25, 16.25), (15.25, 8.25), (13, 8.25))
      pen.line((10, 12.25), (10, 3.75))
      pen.line((7.25, 6.5), (10, 3.75), (12.75, 6.5))
    case .save:
      pen.line((3.75, 12.75), (3.75, 16.25), (16.25, 16.25), (16.25, 12.75))
      pen.line((10, 3.75), (10, 12.25))
      pen.line((6.75, 9), (10, 12.25), (13.25, 9))
    case .copy:
      pen.box(7.25, 7.25, 9, 9, 2)
      pen.context.move(to: CGPoint(x: 4.75, y: 12.75))
      pen.context.addArc(
        tangent1End: CGPoint(x: 3.75, y: 12.75), tangent2End: CGPoint(x: 3.75, y: 10), radius: 1)
      pen.context.addArc(
        tangent1End: CGPoint(x: 3.75, y: 3.75), tangent2End: CGPoint(x: 10, y: 3.75), radius: 2)
      pen.context.addArc(
        tangent1End: CGPoint(x: 12.75, y: 3.75), tangent2End: CGPoint(x: 12.75, y: 4.75), radius: 1)
      pen.context.addLine(to: CGPoint(x: 12.75, y: 4.75))
      pen.context.strokePath()
    case .edit:
      pen.line((4.25, 15.75), (5, 12.25), (13, 4.25), (15.75, 7), (7.75, 15), closes: true)
      pen.line((11, 6.25), (13.75, 9))
    case .trash:
      pen.line((3.75, 5.75), (16.25, 5.75))
      pen.line((7.75, 5.5), (7.75, 3.75), (12.25, 3.75), (12.25, 5.5))
      pen.line((5.25, 5.75), (6, 16.25), (14, 16.25), (14.75, 5.75))
      pen.line((8.5, 9), (8.5, 13))
      pen.line((11.5, 9), (11.5, 13))
    case .close:
      pen.line((5, 5), (15, 15))
      pen.line((15, 5), (5, 15))
    case .play: pen.shape((5.75, 4.5), (14.25, 10), (5.75, 15.5))
    case .pause:
      pen.box(5.5, 4, 3, 12, 1, fills: true)
      pen.box(11.5, 4, 3, 12, 1, fills: true)
    case .gif: drawGif(pen)
    case .sound, .soundOff: drawSound(pen)
    case .microphone, .microphoneOff: drawMicrophone(pen)
    case .click:
      pen.line((8.25, 8.25), (11.25, 16.25), (12.75, 12.75), (16.25, 11.25), closes: true)
      pen.line((8, 3.75), (8, 4.75))
      pen.line((3.75, 8), (4.75, 8))
      pen.line((5, 5), (5.7, 5.7))
      pen.line((11, 5), (10.3, 5.7))
      pen.line((5, 11), (5.7, 10.3))
    case .unfold: pen.line((6.75, 8.5), (10, 11.75), (13.25, 8.5))
    case .warning:
      pen.line((10, 4.25), (16.5, 15.5), (3.5, 15.5), closes: true)
      pen.line((10, 8.75), (10, 11.25))
      pen.circle(10, 13.35, 0.9, fills: true)
    }
  }

  private func drawPen(_ pen: Pen) {
    let context = pen.context
    context.move(to: CGPoint(x: 3.5, y: 13.25))
    context.addCurve(
      to: CGPoint(x: 8.75, y: 6), control1: CGPoint(x: 5, y: 5.5),
      control2: CGPoint(x: 8.25, y: 1.75))
    context.addCurve(
      to: CGPoint(x: 8.5, y: 15.75), control1: CGPoint(x: 9.25, y: 10),
      control2: CGPoint(x: 5.25, y: 15.75))
    context.addCurve(
      to: CGPoint(x: 13.25, y: 9.25), control1: CGPoint(x: 11, y: 15.75),
      control2: CGPoint(x: 11.25, y: 9.25))
    context.addCurve(
      to: CGPoint(x: 16.5, y: 13.75), control1: CGPoint(x: 15.25, y: 9.25),
      control2: CGPoint(x: 12.25, y: 16))
    context.strokePath()
  }

  private func drawHighlighter(_ pen: Pen) {
    pen.line((7, 9), (12.25, 3.75), (16, 7.5), (10.75, 12.75), closes: true)
    pen.line((7, 9), (5.75, 11.5), (8.25, 14), (10.75, 12.75))
    pen.line((3.75, 16.25), (16, 16.25))
  }

  private func drawDrop(_ pen: Pen) {
    let context = pen.context
    context.move(to: CGPoint(x: 10, y: 3.75))
    context.addCurve(
      to: CGPoint(x: 15, y: 11.5), control1: CGPoint(x: 12, y: 6.25),
      control2: CGPoint(x: 15, y: 9))
    context.addArc(
      center: CGPoint(x: 10, y: 11.25), radius: 5, startAngle: 0.05, endAngle: .pi - 0.05,
      clockwise: false)
    context.addCurve(
      to: CGPoint(x: 10, y: 3.75), control1: CGPoint(x: 5, y: 9),
      control2: CGPoint(x: 8, y: 6.25))
    context.closePath()
    context.strokePath()
  }

  private func drawGif(_ pen: Pen) {
    pen.box(2.25, 4.25, 15.5, 11.5, 2)
    pen.context.setLineWidth(1.25)
    pen.line((8, 8.25), (5, 8.25), (5, 11.75), (8, 11.75), (8, 10.25), (7, 10.25))
    pen.line((10.4, 8.25), (10.4, 11.75))
    pen.line((15, 8.25), (12.75, 8.25), (12.75, 11.75))
    pen.line((12.75, 10.1), (14.5, 10.1))
  }

  private func drawSound(_ pen: Pen) {
    pen.shape((3.5, 8), (5.75, 8), (9, 5), (9, 15), (5.75, 12), (3.5, 12))
    pen.wave(8.75, 10, 3.75)
    pen.wave(8.75, 10, 7)
    if self == .soundOff { pen.slash() }
  }

  private func drawMicrophone(_ pen: Pen) {
    pen.box(7.25, 3, 5.5, 9, 2.75, fills: true)
    pen.context.addArc(
      center: CGPoint(x: 10, y: 9.25), radius: 5, startAngle: 0, endAngle: .pi, clockwise: false)
    pen.context.strokePath()
    pen.line((10, 14.25), (10, 16.25))
    if self == .microphoneOff { pen.slash() }
  }
}
