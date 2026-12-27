import AppKit
import NookshotCore
import Testing

@testable import NookshotInterface

/// Pictures that look like what people capture. All of it is made up.
@MainActor
enum Scene: String, CaseIterable {
  case web, code, chat, photo, wide, tall, icon, white, black, window

  var size: CGSize {
    switch self {
    case .web, .code, .white, .black: CGSize(width: 960, height: 600)
    case .chat: CGSize(width: 420, height: 560)
    case .photo: CGSize(width: 900, height: 600)
    case .wide: CGSize(width: 1200, height: 72)
    case .tall: CGSize(width: 240, height: 1100)
    case .icon: CGSize(width: 48, height: 48)
    case .window: CGSize(width: 480, height: 380)
    }
  }

  func picture(scale: CGFloat = 2) throws -> Bitmap {
    let context = try Pictures.canvas(size, scale: scale, opaque: self != .window)
    context.translateBy(x: 0, y: size.height)
    context.scaleBy(x: 1, y: -1)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
    let area = CGRect(origin: .zero, size: size)
    if self != .window { Self.fill(area, 1) }
    switch self {
    case .web: drawWeb(area)
    case .code: drawCode(area)
    case .chat: drawChat(area)
    case .photo: drawPhoto(context, area)
    case .wide: drawWide(area)
    case .tall: drawTall(area)
    case .icon: drawIcon(area)
    case .white: break
    case .black: Self.fill(area, 0)
    case .window: drawWindow(context, area)
    }
    return Bitmap(image: try #require(context.makeImage()), scale: scale)
  }

  private static func fill(_ area: CGRect, _ gray: CGFloat) { fill(area, gray, gray, gray) }

  private static func fill(
    _ area: CGRect, _ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, radius: CGFloat = 0
  ) {
    NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).setFill()
    NSBezierPath(roundedRect: area, xRadius: radius, yRadius: radius).fill()
  }

  private static func write(
    _ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .regular,
    _ color: NSColor = NSColor(white: 0.12, alpha: 1), mono: Bool = false, width: CGFloat = 2000
  ) {
    let font =
      mono
      ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
      : NSFont.systemFont(ofSize: size, weight: weight)
    (text as NSString).draw(
      in: CGRect(x: x, y: y, width: width, height: 400),
      withAttributes: [.font: font, .foregroundColor: color])
  }

  private func drawWeb(_ area: CGRect) {
    Self.fill(CGRect(x: 0, y: 0, width: area.width, height: 56), 0.97)
    Self.write("Harbour Bakery", 40, 18, 16, .semibold)
    for (index, name) in ["Bread", "Hours", "Order"].enumerated() {
      Self.write(name, 720 + CGFloat(index) * 72, 20, 13)
    }
    Self.write("Sourdough at four,\ngone by ten", 40, 110, 44, .bold, width: 460)
    Self.write(
      "Baked every night on the quay. Order before noon and it waits for you the next morning.",
      40, 240, 15, width: 380)
    Self.fill(CGRect(x: 40, y: 310, width: 132, height: 40), 0.13, 0.36, 0.3, radius: 8)
    Self.write("Order bread", 64, 321, 14, .semibold, .white)
    Self.fill(CGRect(x: 520, y: 96, width: 400, height: 290), 0.86, 0.72, 0.5, radius: 12)
    Self.fill(CGRect(x: 580, y: 180, width: 280, height: 140), 0.62, 0.4, 0.2, radius: 70)
    for index in 0..<4 {
      let x = 40 + CGFloat(index) * 224
      Self.fill(CGRect(x: x, y: 430, width: 208, height: 130), 0.95, 0.93, 0.89, radius: 10)
      Self.write(["Rye", "Spelt", "Olive", "Seeded"][index], x + 16, 520, 14, .semibold)
    }
  }

  private func drawCode(_ area: CGRect) {
    Self.fill(area, 0.1, 0.11, 0.14)
    let lines: [(String, NSColor)] = [
      ("import Foundation", .systemPink), ("", .white),
      ("struct Tide {", .systemTeal), ("  let harbour: String", .white),
      ("  let height: Double", .white), ("", .white),
      ("  /// Metres above the lowest water.", .systemGray),
      ("  func height(at time: Date) async throws -> Double {", .systemTeal),
      ("    let table = try await Tables.load(harbour)", .white),
      ("    guard let entry = table.entry(near: time) else {", .white),
      ("      throw TideError.unknown(harbour)", .systemOrange), ("    }", .white),
      ("    return entry.height + entry.surge", .white), ("  }", .white), ("}", .white),
    ]
    for (index, line) in lines.enumerated() {
      let y = 40 + CGFloat(index) * 34
      Self.write("\(index + 1)", 28, y, 17, .regular, .systemGray, mono: true)
      Self.write(line.0, 80, y, 17, .regular, line.1, mono: true)
    }
  }

  private func drawChat(_ area: CGRect) {
    let messages: [(String, Bool)] = [
      ("Is the north pier open today?", false), ("Yes, until six.", true),
      ("And the lift?", false), ("Being repaired. There is a ramp at gate 3.", true),
      ("Perfect, see you at four", false),
    ]
    var y: CGFloat = 28
    for (text, isMine) in messages {
      let width = min(290, CGFloat(text.count) * 8 + 32)
      let height: CGFloat = text.count > 34 ? 60 : 40
      let x = isMine ? area.width - width - 20 : 20
      if isMine {
        Self.fill(CGRect(x: x, y: y, width: width, height: height), 0.2, 0.5, 0.95, radius: 18)
      } else {
        Self.fill(CGRect(x: x, y: y, width: width, height: height), 0.92, 0.92, 0.94, radius: 18)
      }
      Self.write(
        text, x + 16, y + 11, 14, .regular, isMine ? .white : NSColor(white: 0.12, alpha: 1),
        width: width - 30)
      y += height + 16
    }
  }

  private func drawPhoto(_ context: CGContext, _ area: CGRect) {
    let sky = [
      NSColor(srgbRed: 0.16, green: 0.24, blue: 0.5, alpha: 1),
      NSColor(srgbRed: 0.92, green: 0.55, blue: 0.42, alpha: 1),
      NSColor(srgbRed: 0.98, green: 0.84, blue: 0.6, alpha: 1),
    ]
    NSGradient(colors: sky)?.draw(in: area, angle: 90)
    context.setFillColor(CGColor(srgbRed: 1, green: 0.95, blue: 0.8, alpha: 1))
    context.fillEllipse(in: CGRect(x: 600, y: 250, width: 90, height: 90))
    for (index, tone) in [0.42, 0.28, 0.14].enumerated() {
      let base = 340 + CGFloat(index) * 80
      context.move(to: CGPoint(x: 0, y: area.maxY))
      for step in 0...30 {
        let x = CGFloat(step) * 30
        let wave = sin(x / 90 + CGFloat(index) * 2) * 40 + sin(x / 37 + CGFloat(index)) * 16
        context.addLine(to: CGPoint(x: x, y: base + wave))
      }
      context.addLine(to: CGPoint(x: area.maxX, y: area.maxY))
      context.setFillColor(CGColor(srgbRed: tone * 0.8, green: tone, blue: tone * 1.4, alpha: 1))
      context.fillPath()
    }
  }

  private func drawWide(_ area: CGRect) {
    Self.fill(area, 0.96)
    for index in 0..<12 {
      let x = 24 + CGFloat(index) * 98
      Self.fill(
        CGRect(x: x, y: 20, width: 32, height: 32), 0.3 + CGFloat(index) * 0.05, 0.5, 0.8, radius: 8
      )
      Self.write("Item \(index + 1)", x + 40, 28, 12)
    }
  }

  private func drawTall(_ area: CGRect) {
    Self.fill(CGRect(x: 0, y: 0, width: area.width, height: 220), 0.18, 0.42, 0.44)
    Self.write("Field notes", 20, 160, 24, .bold, .white)
    for index in 0..<24 {
      Self.fill(
        CGRect(x: 20, y: 250 + CGFloat(index) * 34, width: index % 4 == 3 ? 120 : 200, height: 12),
        0.86, 0.87, 0.88, radius: 6)
    }
  }

  /// A small window as it is taken with its shadow.
  private func drawWindow(_ context: CGContext, _ area: CGRect) {
    let window = area.insetBy(dx: 50, dy: 50)
    context.saveGState()
    context.setShadow(
      offset: CGSize(width: 0, height: -20), blur: 60, color: CGColor(gray: 0, alpha: 0.5))
    Self.fill(window, 0.98, 0.98, 0.98, radius: 26)
    context.restoreGState()
    for (index, tone) in [0.95, 0.75, 0.35].enumerated() {
      Self.fill(
        CGRect(
          x: window.minX + 18 + CGFloat(index) * 22, y: window.minY + 18, width: 13, height: 13),
        tone, 0.6, 0.3, radius: 7)
    }
    Self.write("Tides", window.minX + 100, window.minY + 15, 14, .semibold)
    for index in 0..<5 {
      Self.write(
        "Harbour \(index + 1)", window.minX + 24, window.minY + 60 + CGFloat(index) * 40, 15)
      Self.write("\(index + 2).4 m", window.minX + 300, window.minY + 60 + CGFloat(index) * 40, 15)
    }
  }

  private func drawIcon(_ area: CGRect) {
    Self.fill(area, 0.98, 0.5, 0.2, radius: 0)
    Self.fill(area.insetBy(dx: 12, dy: 12), 1, 1, 1, radius: 12)
  }
}
