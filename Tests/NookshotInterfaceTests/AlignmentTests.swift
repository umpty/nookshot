import AppKit
import NookshotCore
import Testing

@testable import NookshotInterface

@MainActor
@Suite struct AlignmentTests {
  /// A button that is drawn in one place and pressed in another is a button that does nothing.
  @Test(arguments: PreviewSize.allCases) func buttonsAreSeenWhereTheyArePressed(size: PreviewSize)
    async throws
  {
    let picture = try Pictures.desktop(size: size.card, scale: 2)
    let card = PreviewCard(picture: picture, duration: 4325, stack: PreviewStack(side: .left))
    let buttons = try #require(card.accessibilityChildren() as? [CardButton])
    #expect(buttons.count == CardAction.allCases.count)
    let tag = try #require(card.subviews.compactMap { $0 as? NookshotInterface.Tag }.first)
    let bottom = card.bounds.maxY - 8
    #expect(tag.alphaValue == 1 && tag.frame.minX == 8 && tag.frame.maxY == bottom)
    card.setHovered(true)
    #expect(tag.alphaValue == 0)
    var seen: [String: CGRect] = [:]
    for text in ["Copied", "Not saved in a folder with a very long name"] {
      card.show(message: text, isProblem: true)
      #expect(tag.alphaValue == 1 && tag.frame.minX == 8)
      for button in buttons {
        let place = button.convert(button.bounds, to: card)
        #expect(place == button.frame)
        #expect(card.bounds.insetBy(dx: 8, dy: 8).contains(place))
        #expect(!place.insetBy(dx: 0, dy: -7).intersects(tag.frame))
        seen[button.label] = place
      }
    }
    card.setHovered(false)
    #expect(tag.alphaValue == 1 && tag.frame.maxY == bottom)
    card.setHovered(true)
    card.clearMessage()
    #expect(tag.alphaValue == 0)
    card.setHovered(false)
    #expect(tag.alphaValue == 1 && tag.frame.maxY == bottom)
    let close = try #require(seen["Close"])
    let delete = try #require(seen["Delete"])
    #expect(close.minX == 8 && close.minY == 8)
    #expect(delete.maxX == card.bounds.maxX - 8 && delete.minY == 8)
    #expect(seen["Copy"]?.minX == 8 && seen["Copy"]?.maxY == bottom)
    #expect(seen["Save"]?.maxX == card.bounds.maxX - 8 && seen["Save"]?.maxY == bottom)
    let gaps = ["Copy", "Edit", "Save"].compactMap { seen[$0] }
    #expect(gaps[1].minX - gaps[0].maxX == 8 && gaps[2].minX - gaps[1].maxX == 8)
  }

  /// What is seen of the last button ends as far from the edge as the buttons of the window begin.
  @Test func copyEndsWhereEverythingBelowItEnds() throws {
    let editor = EditorWindow(
      title: "Screenshot",
      picture: try Pictures.desktop(size: CGSize(width: 900, height: 600), scale: 2),
      drawing: Drawing(), tool: .select, styles: [:], room: CGSize(width: 1400, height: 900),
      actions: .init(
        copy: { _ in false }, save: { _ in nil }, file: { _ in nil }, keep: { _ in },
        isKept: { true }, delete: {}, closed: { _, _ in }, remember: { _, _ in }))
    let root = try #require(editor.window.contentView?.above)
    root.layoutSubtreeIfNeeded()
    func find<Kind: NSView>(_ kind: Kind.Type, in view: NSView) -> [Kind] {
      (view as? Kind).map { [$0] } ?? view.subviews.flatMap { find(kind, in: $0) }
    }
    let margin = editor.window.buttonMargin
    let width = editor.window.frame.width
    let copy = try #require(find(ToolButton.self, in: root).first { $0.title == "Copy" })
    let zoom = try #require(find(ZoomButton.self, in: root).first)
    // The face of the button is two points smaller than the button on every side.
    #expect(copy.convert(copy.bounds, to: nil).maxX - 2 == width - margin)
    #expect(zoom.convert(zoom.bounds, to: nil).maxX == width - margin)
    // The picture is not made smaller by the margin.
    #expect(editor.canvas.zoom == 1)
  }
}

@MainActor
@Suite struct ShadowTests {
  /// The card has no line around it, so its shadow alone has to show where it ends.
  @Test func cardIsSeenOnItsOwnColour() throws {
    let size = PreviewSize.medium.card
    let around = CardShadow.frame(around: CGRect(origin: .zero, size: size))
    for ground in [CGFloat(0), 1] {
      let context = try Pictures.canvas(around.size, scale: 2, opaque: true)
      context.setFillColor(gray: ground, alpha: 1)
      context.fill(CGRect(origin: .zero, size: around.size))
      let shadow = CardShadow(frame: CGRect(origin: .zero, size: around.size))
      context.draw(
        try Pictures.render(shadow, scale: 2), in: CGRect(origin: .zero, size: around.size))
      let data = try #require(context.makeImage()?.dataProvider?.data as Data?)
      func gray(_ x: CGFloat, _ y: CGFloat) -> Int {
        Int(data[Int(y * 2) * context.bytesPerRow + Int(x * 2) * 4])
      }
      let room = Theme.Shadow.room
      let far = gray(1, 1)
      #expect(far == Int(ground * 255))
      let places = [
        (room - 1, around.height / 2), (around.width - room + 1, around.height / 2),
        (around.width / 2, room - 1), (around.width / 2, around.height - room + 1),
      ]
      for (x, y) in places { #expect(abs(gray(x, y) - far) >= (ground == 0 ? 12 : 30)) }
      // Nothing ends at the edge of the window that holds the shadow.
      #expect(abs(gray(around.width / 2, around.height - 1) - far) <= 1)
    }
  }
}

@MainActor
@Suite struct ColorTests {
  private static let accents: [NSColor] = [
    .systemBlue, .systemPurple, .systemPink, .systemRed, .systemOrange, .systemYellow, .systemGreen,
    .systemGray, .black, .white,
  ]

  /// Every step goes the same way, and the words can be read in each.
  @Test(arguments: [false, true]) func buttonsReactInOneDirection(darkWindow: Bool) {
    for accent in Self.accents {
      let states = CardButton.State.allCases.map {
        Theme.Accent.main($0, in: darkWindow, of: accent)
      }
      for (fill, text) in states { #expect(fill.contrast(to: text) >= 4.5) }
      let light = states.map(\.fill.luminance)
      if accent != .black {
        #expect(darkWindow ? light == light.sorted() : light == light.sorted(by: >))
        #expect(Set(light).count == 3)
      }
    }
    for isDangerous in [false, true] {
      let states = CardButton.State.allCases.map {
        CardButton.colors($0, isMain: false, isDangerous: isDangerous)
      }
      for ground in [NSColor.white, .black] {
        let light = states.map { $0.plate.over(ground).luminance }
        #expect(light == light.sorted(by: >) && Set(light).count == 3)
        for (plate, text) in states { #expect(plate.over(ground).contrast(to: text) >= 4.5) }
      }
    }
  }
}

@Suite struct TimeTests {
  private func time(_ text: String, _ locale: String) throws -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let now = try Date("2026-12-27T17:29:00Z", strategy: .iso8601)
    let entry = History.Entry(
      id: UUID(), date: try Date(text, strategy: .iso8601), application: nil)
    return entry.time(at: now, calendar, Locale(identifier: locale))
      .replacing("\u{202f}", with: " ")
  }

  @Test func dayAndYearAreNamedWhenTheyAreOthers() throws {
    let english = "en_US@rg=nlzzzz"
    #expect(try time("2026-12-27T05:49:00Z", english) == "05:49")
    #expect(try time("2026-12-26T23:59:00Z", english) == "Yesterday 23:59")
    #expect(try time("2026-12-25T00:05:00Z", english) == "25 Dec 00:05")
    #expect(try time("2025-12-31T09:00:00Z", english) == "31 Dec 2025 09:00")
    #expect(try time("2026-12-27T05:49:00Z", "en_US") == "5:49 AM")
    #expect(try time("2026-12-26T23:59:00Z", "en_US") == "Yesterday 11:59 PM")
  }
}
