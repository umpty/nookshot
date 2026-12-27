import AppKit
import NookshotCore
import NookshotFilm
import SwiftUI
import Testing

@testable import NookshotInterface

/// Pictures side by side with their names, so that they can be compared.
@MainActor
private struct Sheet {
  private static let gap: CGFloat = 24
  private static let name: CGFloat = 20
  let scale: CGFloat
  let ground: NSColor
  private var rows: [[(name: String, image: CGImage)]] = []

  init(scale: CGFloat, ground: NSColor = NSColor(white: 0.55, alpha: 1)) {
    self.scale = scale
    self.ground = ground
  }

  mutating func row(_ pictures: [(String, CGImage)]) { rows.append(pictures.map { ($0.0, $0.1) }) }

  /// The width of a picture, or that of its name when it is wider.
  private func width(of picture: (name: String, image: CGImage)) -> CGFloat {
    let name = (picture.name as NSString).size(withAttributes: [
      .font: NSFont.systemFont(ofSize: 11)
    ])
    return max(CGFloat(picture.image.width) / scale, name.width.rounded(.up))
  }

  func write(_ name: String, to folder: URL) throws {
    let widths = rows.map { row in
      row.reduce(Self.gap) { $0 + width(of: $1) + Self.gap }
    }
    let heights = rows.map { row in
      (row.map { CGFloat($0.image.height) / scale }.max() ?? 0) + Self.name + Self.gap
    }
    let size = CGSize(width: widths.max() ?? 0, height: heights.reduce(Self.gap, +))
    let context = try Pictures.canvas(size, scale: scale, opaque: true)
    context.setFillColor(ground.cgColor)
    context.fill(CGRect(origin: .zero, size: size))
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    var top = size.height - Self.gap
    for (row, height) in zip(rows, heights) {
      var x = Self.gap
      for (name, image) in row {
        let area = CGSize(
          width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        (name as NSString).draw(
          at: CGPoint(x: x, y: top - Self.name + 4),
          withAttributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: ground.luminance > 0.18 ? NSColor.black : .white,
          ])
        context.interpolationQuality = .none
        context.draw(
          image,
          in: CGRect(
            x: x, y: top - Self.name - area.height, width: area.width, height: area.height))
        x += width(of: (name, image)) + Self.gap
      }
      top -= height
    }
    let image = try #require(context.makeImage())
    try Bitmap(image: image, scale: scale).encoded(as: .png).write(
      to: folder.appending(path: "\(name).png"))
  }
}

/// Every view in every state, as sheets for the eye. `make gallery` writes them.
@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NOOKSHOT_GALLERY"] != nil), .serialized)
struct Gallery {
  /// Both, or the one in `NOOKSHOT_GALLERY_SCALE`.
  nonisolated private static let scales: [CGFloat] =
    ProcessInfo.processInfo.environment["NOOKSHOT_GALLERY_SCALE"].flatMap(Double.init).map {
      [CGFloat($0)]
    } ?? [1, 2]
  private static let looks = [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")]

  private func folder(_ scale: CGFloat) throws -> URL {
    let place = ProcessInfo.processInfo.environment["NOOKSHOT_GALLERY"] ?? ""
    let folder = URL(filePath: place).appending(path: "\(Int(scale))x")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
  }

  private func card(
    _ scene: Scene, _ size: PreviewSize = .medium, duration: Double? = nil,
    message: (String, Bool)? = nil, hover: (CardAction, CardButton.State)? = nil,
    isHovered: Bool = false
  ) throws -> PreviewCard {
    let card = PreviewCard(
      picture: try scene.picture().asCard(size.card), duration: duration,
      stack: PreviewStack(side: .left))
    if let message { card.show(message: message.0, isProblem: message.1) }
    if isHovered || hover != nil { card.setHovered(true) }
    if let hover { card.show(hover.1, of: hover.0) }
    return card
  }

  /// Cards with their shadows, one above the other, on a desktop. The first is the newest and lies on top.
  private func desk(_ cards: [PreviewCard], _ ground: NSColor, scale: CGFloat) throws -> CGImage {
    let size = try #require(cards.first?.frame.size)
    let step = size.height + PreviewStack.gap
    let room = Theme.Space.huge
    let whole = CGSize(
      width: size.width + 2 * room,
      height: CGFloat(cards.count) * step - PreviewStack.gap + 2 * room)
    let context = try Pictures.canvas(whole, scale: scale, opaque: true)
    context.setFillColor(ground.cgColor)
    context.fill(CGRect(origin: .zero, size: whole))
    for (index, card) in cards.enumerated().reversed() {
      let area = CGRect(
        origin: CGPoint(x: room, y: room + CGFloat(index) * step), size: size)
      let around = CardShadow.frame(around: area)
      let shadow = CardShadow(frame: CGRect(origin: .zero, size: around.size))
      context.draw(try Pictures.render(shadow, scale: scale), in: around)
      context.draw(try Pictures.render(card, scale: scale), in: area)
    }
    return try #require(context.makeImage())
  }

  @Test(arguments: scales) func previews(scale: CGFloat) throws {
    let folder = try folder(scale)
    let grounds: [(String, NSColor)] = [
      ("white", .white), ("black", .black),
      ("blue", NSColor(srgbRed: 0.3, green: 0.45, blue: 0.6, alpha: 1)),
    ]
    var sheet = Sheet(scale: scale)
    for part in [Scene.allCases[0..<5], Scene.allCases[5...]] {
      for (name, ground) in grounds {
        sheet.row(
          try part.map { ("\($0.rawValue) on \(name)", try desk([card($0)], ground, scale: scale)) }
        )
      }
    }
    try sheet.write("previews", to: folder)

    var sizes = Sheet(scale: scale)
    for scene in [Scene.web, .wide, .icon] {
      sizes.row(
        try PreviewSize.allCases.map {
          ("\(scene.rawValue) \($0.rawValue)", try desk([card(scene, $0)], .white, scale: scale))
        })
    }
    try sizes.write("preview-sizes", to: folder)

    var stack = Sheet(scale: scale)
    let cards = try [Scene.web, .tall, .code, .wide, .photo].map { try card($0) }
    let films = try [Scene.icon, .chat, .white, .black, .photo].map {
      try card($0, duration: 74)
    }
    stack.row([
      ("stack", try desk(cards, grounds[2].1, scale: scale)),
      ("recordings", try desk(films, .white, scale: scale)),
    ])
    try stack.write("stack", to: folder)
  }

  @Test(arguments: scales) func buttonsAndTags(scale: CGFloat) throws {
    let folder = try folder(scale)
    let ground = NSColor(srgbRed: 0.3, green: 0.45, blue: 0.6, alpha: 1)
    var buttons = Sheet(scale: scale)
    for scene in [Scene.white, .black, .web] {
      let states: [(String, (CardAction, CardButton.State)?)] = [
        ("pointer on it", nil), ("Copy hovered", (.copy, .hovered)),
        ("Copy pressed", (.copy, .pressed)), ("Edit hovered", (.edit, .hovered)),
        ("Edit pressed", (.edit, .pressed)), ("Delete hovered", (.delete, .hovered)),
      ]
      buttons.row(
        try states.map { name, state in
          (
            "\(scene.rawValue), \(name)",
            try desk([card(scene, hover: state, isHovered: true)], ground, scale: scale)
          )
        })
    }
    buttons.row(
      try PreviewSize.allCases.map {
        (
          "\($0.rawValue), recording",
          try desk([card(.photo, $0, duration: 12, isHovered: true)], ground, scale: scale)
        )
      })
    try buttons.write("buttons", to: folder)

    var tags = Sheet(scale: scale)
    let says: [(String, Bool)] = [
      ("Copied", false), ("Saved", false), ("Recovered", false), ("Preparing 40 %", false),
      ("No access to Pictures", true), ("Not saved in A folder with a long name", true),
    ]
    for scene in [Scene.white, .black] {
      tags.row([
        ("duration", try desk([card(scene, duration: 12)], ground, scale: scale)),
        ("an hour", try desk([card(scene, duration: 4325)], ground, scale: scale)),
      ])
      for part in [says[0..<3], says[3...]] {
        tags.row(
          try part.map { text, isProblem in
            (text, try desk([card(scene, message: (text, isProblem))], ground, scale: scale))
          })
      }
    }
    tags.row(
      try PreviewSize.allCases.map {
        (
          "\($0.rawValue), all at once",
          try desk(
            [card(.web, $0, message: ("Not saved in Pictures", true), isHovered: true)], ground,
            scale: scale)
        )
      })
    try tags.write("tags", to: folder)
  }

  private func icon(_ icon: Icon, _ scale: CGFloat, zoom: CGFloat, dark: Bool, grid: Bool) throws
    -> CGImage
  {
    let side = Icon.side
    let small = try Pictures.canvas(CGSize(width: side, height: side), scale: scale, opaque: true)
    small.setFillColor(gray: dark ? 0.13 : 0.97, alpha: 1)
    small.fill(CGRect(x: 0, y: 0, width: side, height: side))
    small.translateBy(x: 0, y: side)
    small.scaleBy(x: 1, y: -1)
    icon.draw(
      in: small, CGRect(x: 0, y: 0, width: side, height: side),
      color: dark ? .white : NSColor(white: 0.12, alpha: 1))
    let image = try #require(small.makeImage())
    let large = try Pictures.canvas(
      CGSize(width: side * zoom, height: side * zoom), scale: scale, opaque: true)
    large.interpolationQuality = .none
    large.draw(image, in: CGRect(x: 0, y: 0, width: side * zoom, height: side * zoom))
    if grid {
      large.setStrokeColor(red: 1, green: 0.2, blue: 0.2, alpha: 0.5)
      large.setLineWidth(0.5)
      large.strokeLineSegments(between: [
        CGPoint(x: 0, y: side * zoom / 2), CGPoint(x: side * zoom, y: side * zoom / 2),
        CGPoint(x: side * zoom / 2, y: 0), CGPoint(x: side * zoom / 2, y: side * zoom),
      ])
    }
    return try #require(large.makeImage())
  }

  @Test(arguments: scales) func symbols(scale: CGFloat) throws {
    var sheet = Sheet(scale: scale, ground: NSColor(white: 0.97, alpha: 1))
    for group in Icon.groups {
      sheet.row(
        try group.map { ($0.rawValue, try icon($0, scale, zoom: 1, dark: false, grid: false)) })
      sheet.row(
        try group.map { ($0.rawValue, try icon($0, scale, zoom: 6, dark: false, grid: true)) })
    }
    try sheet.write("symbols", to: folder(scale))

    // The menu bar beside symbols of the system, larger than they are.
    var bar = Sheet(scale: scale)
    for dark in [false, true] {
      let ink: NSColor = dark ? .white : .black
      let system = ["magnifyingglass", "switch.2", "wifi", "battery.100percent"].compactMap {
        NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
          .withSymbolConfiguration(.init(pointSize: 14, weight: .medium))
      }
      let icons =
        [StatusIcon.menuBarIcon()] + system + [
          StatusIcon.recordingIcon(), StatusIcon.recordingIcon(hasMicrophone: true),
        ]
      let size = CGSize(width: CGFloat(icons.count) * 40 + 24, height: 24)
      let context = try Pictures.canvas(size, scale: scale, opaque: true)
      NSGraphicsContext.saveGraphicsState()
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
      context.setFillColor(gray: dark ? 0.12 : 0.88, alpha: 1)
      context.fill(CGRect(origin: .zero, size: size))
      let look = NSAppearance(named: dark ? .darkAqua : .aqua)
      look?.performAsCurrentDrawingAppearance {
        var x: CGFloat = 12
        for icon in icons {
          let area = CGRect(
            x: x, y: ((24 - icon.size.height) / 2).rounded(), width: icon.size.width,
            height: icon.size.height)
          let tinted = NSImage(size: icon.size, flipped: false) { bounds in
            icon.draw(in: bounds)
            if icon.isTemplate {
              ink.set()
              bounds.fill(using: .sourceAtop)
            }
            return true
          }
          tinted.draw(in: area)
          x += 40
        }
      }
      NSGraphicsContext.restoreGraphicsState()
      let image = try #require(context.makeImage())
      let large = try Pictures.canvas(
        CGSize(width: size.width * 4, height: size.height * 4), scale: scale, opaque: true)
      large.interpolationQuality = .none
      large.draw(image, in: CGRect(x: 0, y: 0, width: size.width * 4, height: size.height * 4))
      bar.row([("menu bar", image)])
      bar.row([("four times", try #require(large.makeImage()))])
    }
    try bar.write("menu-bar", to: folder(scale))
  }

  private func editor(
    _ scene: Scene, tool: Tool, marks: [Mark] = [], size: CGSize = CGSize(width: 1200, height: 800)
  ) throws -> EditorWindow {
    EditorWindow(
      title: "Screenshot", picture: try scene.picture(), drawing: Drawing(marks: marks), tool: tool,
      styles: [:], room: size,
      actions: .init(
        copy: { _ in false }, save: { _ in nil }, file: { _ in nil }, keep: { _ in },
        isKept: { true }, delete: {}, closed: { _, _ in }, remember: { _, _ in }))
  }

  private var marks: [Mark] {
    [
      Mark(
        shape: .arrow(from: CGPoint(x: 1100, y: 760), to: CGPoint(x: 420, y: 660)),
        style: Tool.arrow.style),
      Mark(
        shape: .rectangle(CGRect(x: 60, y: 600, width: 320, height: 120)),
        style: Tool.rectangle.style),
      Mark(shape: .step(center: CGPoint(x: 80, y: 220), radius: 28), style: Tool.step.style),
      Mark(
        shape: .blur(CGRect(x: 1420, y: 30, width: 420, height: 56), seed: 4),
        style: Tool.blur.style),
    ]
  }

  @Test(arguments: scales) func editors(scale: CGFloat) throws {
    var sheet = Sheet(scale: scale)
    for (appearance, name) in Self.looks {
      let selecting = try editor(.web, tool: .select, marks: marks)
      selecting.canvas.change { $0.selectNext(backwards: false) }
      let drawing = try editor(.icon, tool: .pen)
      drawing.say("No access to Pictures", isProblem: true)
      let cropping = try editor(.photo, tool: .select)
      cropping.canvas.take(.crop)
      cropping.canvas.change { editor in
        _ = editor.press(at: CGPoint(x: 200, y: 200), reach: 12)
        editor.drag(to: CGPoint(x: 1500, y: 1000))
        editor.release(at: CGPoint(x: 1500, y: 1000), reach: 12)
      }
      for (state, window) in [("select", selecting), ("pen", drawing), ("crop", cropping)] {
        let view = try #require(window.window.contentView?.above)
        sheet.row([
          ("\(state), \(name)", try Pictures.render(view, scale: scale, appearance: appearance))
        ])
      }
    }
    try sheet.write("editor", to: folder(scale))
  }

  @Test(arguments: scales) func trimming(scale: CGFloat) async throws {
    try await withBench { bench in
      var sheet = Sheet(scale: scale)
      let id = try await bench.record(3)
      bench.films.act(.edit, on: id)
      let window = try #require(bench.films.windows[id])
      try await until { window.isDrawn }
      let view = try #require(window.window.contentView?.above)
      for (appearance, name) in Self.looks {
        @MainActor func take(_ state: String) throws -> (String, CGImage) {
          ("\(state), \(name)", try Pictures.render(view, scale: scale, appearance: appearance))
        }
        window.press(.whole)
        window.press(.first)
        window.choose(.mp4, width: 800)
        let first = try take("all of it, at the start")
        window.press(.step(0.8))
        window.press(.start)
        window.press(.step(1.2))
        window.press(.end)
        window.press(.step(-0.6))
        window.choose(.gif, width: 800)
        sheet.row([first, try take("a part as GIF")])
        window.press(.last)
        sheet.row([try take("at the end")])
      }
      window.window.close()
      try sheet.write("trimming", to: folder(scale))
    }
  }

  @Test(arguments: scales) func overlays(scale: CGFloat) async throws {
    var sheet = Sheet(scale: scale)
    let display = Display(
      id: 1, frame: CGRect(x: 0, y: 0, width: 900, height: 600), scale: scale)
    let window = WindowInfo(
      id: 5, application: "Tides", frame: CGRect(x: 120, y: 90, width: 420, height: 300), layer: 0,
      alpha: 1, process: 1)
    func show(
      _ mode: TargetSelector.Mode, film: FilmOptions? = nil, _ scene: Scene,
      _ inputs: [TargetSelector.Input]
    ) async throws -> CGImage {
      let overlay = Overlay(place: { _ in })
      let picture = DisplayPicture(display: display, picture: try scene.picture(scale: scale))
      let answer = Task {
        await overlay.choose(
          mode, on: [picture], windows: [window], pointer: CGPoint(x: 300, y: 200), film: film)
      }
      try await until { overlay.isOpen }
      for input in inputs { overlay.handle(input) }
      let view = try #require(overlay.openViews.first)
      let image = try Pictures.draw(view, named: "gallery-overlay", scale: scale).image
      overlay.handle(.cancel)
      _ = await answer.value
      return image
    }
    let drag: [TargetSelector.Input] = [
      .press(CGPoint(x: 200, y: 120)), .drag(CGPoint(x: 640, y: 420)),
    ]
    for scene in [Scene.photo, .code] {
      sheet.row([
        ("aiming", try await show(.area, scene, [])),
        ("selecting", try await show(.area, scene, drag)),
      ])
      var film = FilmOptions()
      film.systemSound = true
      var gif = film
      gif.format = .gif
      sheet.row([
        ("a window", try await show(.window, scene, [])),
        ("near the corner", try await show(.area, scene, [.move(CGPoint(x: 895, y: 595))])),
      ])
      sheet.row([
        ("recording", try await show(.area, film: film, scene, [])),
        ("recording as GIF", try await show(.area, film: gif, scene, [])),
      ])
    }
    try sheet.write("overlay", to: folder(scale))
  }

  @Test(arguments: scales) func settings(scale: CGFloat) async throws {
    try await withBench { bench in
      let shortcuts = Shortcuts(hotKeys: bench.hotKeys, store: bench.store)
      let taken = Shortcut(keyCode: 14, character: "e", modifiers: .command)
      bench.hotKeys.taken[taken] = .usedByApplication
      let model = SettingsModel(
        store: bench.store, shortcuts: shortcuts, login: FakeLogin(), character: { _ in "e" })
      model.update { $0.folder = URL(filePath: "/Users/someone/Pictures/Captures") }
      model.setShortcut(taken, for: .area)
      var sheet = Sheet(scale: scale)
      for (appearance, name) in Self.looks {
        var pages: [(String, CGImage)] = []
        for page in SettingsPage.allCases {
          let window = SettingsWindow(model: model)
          window.select(page)
          window.window.layoutIfNeeded()
          let view = try #require(window.window.contentView?.above)
          pages.append(
            (
              "\(page.rawValue), \(name)",
              try Pictures.render(view, scale: scale, appearance: appearance)
            ))
        }
        sheet.row(Array(pages[0..<2]))
        sheet.row(Array(pages[2...]))
      }
      try sheet.write("settings", to: folder(scale))

      var first = Sheet(scale: scale)
      for (appearance, name) in Self.looks {
        var states: [(String, CGImage)] = []
        for state in ["missing", "outdated", "asked", "allowed"] {
          let screen = FakeScreen()
          screen.isAllowed = state == "allowed"
          let store = PreferencesStore(defaults: MemoryStorage())
          if state == "outdated" { store.permittedBuild = "another" }
          let model = PermissionModel(screen: screen, store: store)
          if state == "asked" { await model.proceed() }
          let window = PermissionWindow(model: model).window
          window.layoutIfNeeded()
          let view = try #require(window.contentView?.above)
          states.append(
            (
              "\(state), \(name)", try Pictures.render(view, scale: scale, appearance: appearance)
            ))
        }
        first.row(states)
      }
      try first.write("first-start", to: folder(scale))
    }
  }

  @Test(arguments: scales) func lists(scale: CGFloat) async throws {
    try await withBench { bench in
      for (index, scene) in Scene.allCases.enumerated() {
        let id = UUID()
        try await bench.history.add(
          History.Entry(
            id: id, date: Date(timeIntervalSinceNow: -Double(index) * 21_000),
            application: ["Safari", "Xcode", "Messages"][index % 3]),
          png: scene.picture().encoded(as: .png))
        if scene == .black {
          try Data("broken".utf8).write(
            to: bench.history.folder(of: id).appending(path: "capture.json"))
        }
      }
      await bench.history.begin()
      let entries = await bench.history.entries
      let thumbnails = Thumbnails(history: bench.history)
      let library = Library(thumbnails: thumbnails)
      var sheet = Sheet(scale: scale)
      for (appearance, name) in Self.looks {
        library.show(entries)
        library.select([entries[1].id])
        library.window.contentView?.layoutSubtreeIfNeeded()
        try await until { library.isDrawn }
        let view = try #require(library.window.contentView?.above)
        sheet.row([
          ("captures, \(name)", try Pictures.render(view, scale: scale, appearance: appearance))
        ])
      }
      try sheet.write("captures", to: folder(scale))

      var pictures: [UUID: CGImage] = [:]
      for entry in entries {
        pictures[entry.id] = await thumbnails.picture(of: entry, Theme.Size.recent)
      }
      let menu = MainMenu(
        store: bench.store, shortcuts: Shortcuts(hotKeys: bench.hotKeys, store: bench.store))
      menu.setRecent(entries)
      menu.setPictures(pictures)
      menu.menuNeedsUpdate(menu.menu)
      let items =
        menu.menu.item(withTitle: "Recent")?.submenu?.items.filter { !$0.isAlternate } ?? []
      var recent = Sheet(scale: scale, ground: NSColor(white: 0.96, alpha: 1))
      for item in items.prefix(9) {
        guard let image = item.image else { continue }
        let context = try Pictures.canvas(image.size, scale: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance {
          image.draw(in: CGRect(origin: .zero, size: image.size))
        }
        NSGraphicsContext.restoreGraphicsState()
        recent.row([("\(item.title), \(item.subtitle ?? "")", try #require(context.makeImage()))])
      }
      try recent.write("recent", to: folder(scale))
    }
  }
}
