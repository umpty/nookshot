package import CoreGraphics
import CoreText
package import Foundation

/// Draws marks into a context that counts in pixels of the picture from its upper left.
package struct Painter {
  private static let highlight = 0.42
  private static let edge = 0.16
  private static let shade = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55)
  private static let corner: CGFloat = 8

  private let context: CGContext
  private let scale: CGFloat

  package init(context: CGContext, scale: CGFloat) {
    self.context = context
    self.scale = scale
  }

  /// Draws everything that lies on the picture. What hides something is not part of it, see `Redaction`.
  package func paint(_ drawing: Drawing, on extent: CGRect, except skipped: UUID? = nil) {
    paintShade(drawing, on: extent)
    for mark in drawing.marks where mark.id != skipped {
      context.saveGState()
      paint(mark, number: drawing.number(of: mark.id))
      context.restoreGState()
    }
  }

  private func paintShade(_ drawing: Drawing, on extent: CGRect) {
    let lights = drawing.marks.compactMap { mark -> CGRect? in
      guard case .spotlight(let area) = mark.shape else { return nil }
      return area.standardized
    }
    guard !lights.isEmpty else { return }
    context.saveGState()
    defer { context.restoreGState() }
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setFillColor(Self.shade)
    context.fill(extent)
    context.setBlendMode(.clear)
    for light in lights {
      let path = CGMutablePath()
      let radius = min(Self.corner * scale, light.width / 2, light.height / 2)
      path.addRoundedRect(in: light, cornerWidth: radius, cornerHeight: radius)
      context.addPath(path)
      context.fillPath()
    }
    context.endTransparencyLayer()
  }

  private func paint(_ mark: Mark, number: Int) {
    let ink = mark.style.ink.color
    context.setStrokeColor(ink)
    context.setFillColor(ink)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(mark.lineWidth(scale: scale))
    switch mark.shape {
    case .arrow(let start, let end):
      paintArrow(from: start, to: end, width: mark.lineWidth(scale: scale))
    case .line(let start, let end): context.strokeLineSegments(between: [start, end])
    case .rectangle(let area):
      context.setLineJoin(.miter)
      context.stroke(area.standardized)
    case .ellipse(let area): context.strokeEllipse(in: area.standardized)
    case .pen(let points): paintCurve(through: points)
    case .highlighter(let points):
      context.setAlpha(Self.highlight)
      context.setLineCap(.butt)
      paintCurve(through: points)
    case .text(let origin, let string, let size):
      paintText(string, at: origin, size: size, ink: mark.style.ink)
    case .step(let center, let radius):
      paintStep(number, at: center, radius: radius, ink: mark.style.ink)
    case .blur, .pixelate, .cover, .spotlight: break
    }
  }

  private func paintArrow(from start: CGPoint, to end: CGPoint, width: CGFloat) {
    let length = start.distance(to: end)
    guard length > 0 else { return }
    let head = min(width * 2.5 + 8 * scale, length)
    let half = head * 0.5
    let direction = CGVector(dx: (end.x - start.x) / length, dy: (end.y - start.y) / length)
    let base = CGPoint(x: end.x - direction.dx * head, y: end.y - direction.dy * head)
    if length > head {
      // The shaft ends inside the head, so that no gap can show between them.
      let inside = CGPoint(x: base.x + direction.dx * head / 4, y: base.y + direction.dy * head / 4)
      context.strokeLineSegments(between: [start, inside])
    }
    context.addLines(between: [
      end,
      CGPoint(x: base.x - direction.dy * half, y: base.y + direction.dx * half),
      CGPoint(x: base.x + direction.dy * half, y: base.y - direction.dx * half),
    ])
    context.closePath()
    context.setLineWidth(min(width, 2 * scale))
    context.drawPath(using: .fillStroke)
  }

  private func paintCurve(through points: [CGPoint]) {
    guard let first = points.first, let last = points.last else { return }
    context.move(to: first)
    if points.count < 3 {
      context.addLine(to: last)
    } else {
      for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
        context.addQuadCurve(
          to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
      }
      context.addLine(to: last)
    }
    context.strokePath()
  }

  private func paintText(_ string: String, at origin: CGPoint, size: CGFloat, ink: Ink) {
    let layout = TextLayout(string: string, size: size)
    // An edge in the opposite colour keeps the text readable on any picture.
    context.setTextDrawingMode(.stroke)
    context.setLineWidth(size * Self.edge)
    context.setStrokeColor(ink.contrast.color)
    layout.draw(at: origin, in: context)
    context.setTextDrawingMode(.fill)
    layout.draw(at: origin, in: context)
  }

  private func paintStep(_ number: Int, at center: CGPoint, radius: CGFloat, ink: Ink) {
    let area = CGRect(
      x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    context.fillEllipse(in: area)
    context.setStrokeColor(ink.contrast.color)
    context.setLineWidth(max(1, radius * 0.12))
    context.strokeEllipse(in: area.insetBy(dx: radius * 0.06, dy: radius * 0.06))
    context.setFillColor(ink.contrast.color)
    let text = String(number)
    let layout = TextLayout(string: text, size: radius * (text.count < 3 ? 1.1 : 0.8))
    let glyphs = layout.ink
    let ascent = CTFontGetAscent(TextLayout.font(radius * (text.count < 3 ? 1.1 : 0.8)))
    layout.draw(
      at: CGPoint(x: center.x - glyphs.midX, y: center.y + glyphs.midY - ascent), in: context)
  }
}
