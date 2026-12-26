package import CoreGraphics
package import CoreText
import Foundation

/// Lines of text as they are drawn and measured, in pixels.
package struct TextLayout {
  private let lines: [CTLine]
  private let ascent: CGFloat
  package let lineHeight: CGFloat
  package let size: CGSize

  package static func font(_ size: CGFloat) -> CTFont {
    CTFontCreateUIFontForLanguage(.emphasizedSystem, size, nil)
      ?? CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
  }

  package init(string: String, size: CGFloat) {
    let font = Self.font(size)
    ascent = CTFontGetAscent(font)
    lineHeight = (ascent + CTFontGetDescent(font) + CTFontGetLeading(font)).rounded(.up)
    lines = string.components(separatedBy: "\n").map { text in
      // The colour is that of the context, so that one layout serves the text and its edge.
      let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
      ]
      return CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attributes))
    }
    let width = lines.map { CTLineGetBoundsWithOptions($0, []).width }.max() ?? 0
    self.size = CGSize(
      width: max(size / 2, width.rounded(.up)), height: lineHeight * CGFloat(lines.count))
  }

  /// Draws at `origin`, the upper left, into a context that counts from the upper left.
  func draw(at origin: CGPoint, in context: CGContext) {
    context.saveGState()
    defer { context.restoreGState() }
    context.textMatrix = .identity
    for (index, line) in lines.enumerated() {
      context.saveGState()
      context.translateBy(x: origin.x, y: origin.y + CGFloat(index) * lineHeight + ascent)
      context.scaleBy(x: 1, y: -1)
      context.textPosition = .zero
      CTLineDraw(line, context)
      context.restoreGState()
    }
  }

  /// The width of one line, to put a number in the middle.
  var ink: CGRect {
    lines.first.map { CTLineGetBoundsWithOptions($0, .useGlyphPathBounds) } ?? .zero
  }
}
