import AppKit
import CoreGraphics
import Foundation
import NookshotCore
import Testing

@testable import NookshotInterface

@MainActor
private func key(
  _ code: UInt16, _ characters: String = "", _ flags: NSEvent.ModifierFlags = [], up: Bool = false
) throws
  -> NSEvent
{
  try #require(
    NSEvent.keyEvent(
      with: up ? .keyUp : .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
      windowNumber: 0, context: nil,
      characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
      keyCode: code))
}

/// An editor whose window is never shown, with what it did.
@MainActor
private final class Table {
  let editor: EditorWindow
  private(set) var copied: [Drawing] = []
  private(set) var saved: [Drawing] = []
  private(set) var kept: [Drawing] = []
  private(set) var closed: [(drawing: Drawing, isDelivered: Bool)] = []
  private(set) var remembered: (Tool, [Tool: Style])?
  var copies = true
  var problem: String?
  var isKept = true
  var deleted = 0

  init(
    size: CGSize = CGSize(width: 900, height: 560), drawing: Drawing = Drawing(),
    tool: Tool = .arrow
  ) throws {
    let relay = Relay()
    editor = EditorWindow(
      title: "Screenshot", picture: try Pictures.desktop(size: size, scale: 2), drawing: drawing,
      tool: tool, styles: [:],
      room: CGSize(width: 1400, height: 900),
      actions: EditorWindow.Actions(
        copy: { relay.table?.copy($0) ?? false },
        save: { drawing in relay.table.map { $0.save(drawing) } ?? "gone" }, file: { _ in nil },
        keep: { relay.table?.kept.append($0) }, isKept: { relay.table?.isKept ?? false },
        delete: { relay.table?.deleted += 1 },
        closed: { relay.table?.closed.append(($0, $1)) },
        remember: { relay.table?.remembered = ($0, $1) }))
    relay.table = self
    canvas.layoutSubtreeIfNeeded()
    editor.window.contentView?.layoutSubtreeIfNeeded()
  }

  private final class Relay { weak var table: Table? }

  var canvas: Canvas { editor.canvas }
  var marks: [Mark] { canvas.editor.drawing.marks }

  private func copy(_ drawing: Drawing) -> Bool {
    if copies { copied.append(drawing) }
    return copies
  }

  private func save(_ drawing: Drawing) -> String? {
    if problem == nil { saved.append(drawing) }
    return problem
  }

  /// A mouse event at a pixel of the picture.
  func mouse(
    _ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ flags: NSEvent.ModifierFlags = [],
    clicks: Int = 1
  )
    throws -> NSEvent
  {
    let place = canvas.convert(canvas.onView(CGPoint(x: x, y: y)), to: nil)
    return try #require(
      NSEvent.mouseEvent(
        with: type, location: place, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil, eventNumber: 0,
        clickCount: clicks, pressure: 1))
  }

  func drag(
    _ start: (CGFloat, CGFloat), _ end: (CGFloat, CGFloat), _ flags: NSEvent.ModifierFlags = []
  ) throws {
    canvas.mouseDown(with: try mouse(.leftMouseDown, start.0, start.1, flags))
    canvas.mouseDragged(
      with: try mouse(.leftMouseDragged, (start.0 + end.0) / 2, (start.1 + end.1) / 2, flags))
    canvas.mouseDragged(with: try mouse(.leftMouseDragged, end.0, end.1, flags))
    canvas.mouseUp(with: try mouse(.leftMouseUp, end.0, end.1, flags))
  }

  func press(_ characters: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) throws {
    let event = try key(code, characters, flags)
    if flags.contains(.command) {
      _ = canvas.performKeyEquivalent(with: event)
    } else {
      canvas.keyDown(with: event)
    }
  }
}

private let sampleMarks: [Mark] = [
  Mark(
    shape: .arrow(from: CGPoint(x: 1100, y: 200), to: CGPoint(x: 760, y: 330)),
    style: Tool.arrow.style),
  Mark(
    shape: .rectangle(CGRect(x: 170, y: 240, width: 480, height: 90)), style: Tool.rectangle.style),
  Mark(
    shape: .ellipse(CGRect(x: 1180, y: 520, width: 300, height: 160)),
    style: Style(ink: .green, thickness: .bold)),
  Mark(
    shape: .line(from: CGPoint(x: 170, y: 460), to: CGPoint(x: 600, y: 460)),
    style: Style(ink: .blue, thickness: .regular)),
  Mark(
    shape: .highlighter([CGPoint(x: 170, y: 390), CGPoint(x: 560, y: 390)]),
    style: Tool.highlighter.style),
  Mark(
    shape: .text(origin: CGPoint(x: 1120, y: 120), string: "Look here", size: 60),
    style: Style(ink: .red, thickness: .bold)),
  Mark(shape: .step(center: CGPoint(x: 120, y: 280), radius: 30), style: Tool.step.style),
  Mark(shape: .step(center: CGPoint(x: 120, y: 460), radius: 30), style: Tool.step.style),
  Mark(
    shape: .blur(CGRect(x: 880, y: 540, width: 260, height: 60), seed: 11), style: Tool.blur.style),
  Mark(
    shape: .pixelate(CGRect(x: 880, y: 640, width: 260, height: 60), seed: 12),
    style: Tool.pixelate.style),
  Mark(shape: .cover(CGRect(x: 880, y: 740, width: 260, height: 50)), style: Tool.cover.style),
  Mark(
    shape: .pen([
      CGPoint(x: 1300, y: 860), CGPoint(x: 1340, y: 800), CGPoint(x: 1400, y: 900),
      CGPoint(x: 1460, y: 800),
      CGPoint(x: 1530, y: 870),
    ]), style: Style(ink: .purple, thickness: .regular)),
]

@MainActor
@Suite struct EditorWindowTests {
  @Test func dragDrawsAtThePlaceOfThePointer() throws {
    let table = try Table()
    try table.drag((200, 200), (600, 400))
    guard case .arrow(let start, let end)? = table.marks.first?.shape else {
      Issue.record("no arrow")
      return
    }
    #expect(hypot(start.x - 200, start.y - 200) < 1 && hypot(end.x - 600, end.y - 400) < 1)
    #expect(table.kept.last?.marks.count == 1)
  }

  @Test func everyToolHasItsKey() throws {
    let table = try Table()
    #expect(Set(Tool.allCases.map(\.key)).count == Tool.allCases.count)
    for tool in Tool.allCases {
      try table.press(tool.key)
      #expect(table.canvas.editor.tool == tool)
    }
    try table.press("c")
    #expect(table.remembered?.0 == .select)
    try table.press("r")
    try table.press("5")
    try table.press("]")
    #expect(table.canvas.editor.style == Style(ink: .blue, thickness: .bold))
    #expect(table.remembered?.1[.rectangle] == Style(ink: .blue, thickness: .bold))
  }

  @Test func keysChangeWhatIsHeld() throws {
    let table = try Table(tool: .rectangle)
    try table.drag((200, 200), (400, 300))
    try table.press("", code: 124, .shift)
    try table.press("", code: 125)
    try table.press("", code: 124, .option)
    guard case .rectangle(let area)? = table.marks.first?.shape else { return }
    #expect(abs(area.minX - 210) < 1 && abs(area.minY - 201) < 1 && abs(area.width - 201) < 1)
    try table.press("d", .command)
    #expect(table.marks.count == 2)
    try table.press("\u{7f}", code: 51)
    #expect(table.marks.count == 1)
    try table.press("z", .command)
    #expect(table.marks.count == 2)
    try table.press("Z", [.command, .shift])
    #expect(table.marks.count == 1)
    try table.press("a", .command)
    #expect(table.canvas.editor.selection.count == 1 && table.canvas.editor.tool == .select)
  }

  @Test func keysAloneDrawFindAndDelete() throws {
    let table = try Table(tool: .ellipse)
    try table.press("\r", code: 36)
    #expect(table.marks.first?.tool == .ellipse)
    try table.press("", code: 53)
    try table.press("\t", code: 48)
    #expect(table.canvas.editor.held != nil)
    let children = try #require(table.canvas.accessibilityChildren() as? [NSAccessibilityElement])
    #expect(children.map { $0.accessibilityLabel() } == ["Ellipse, Red, selected"])
    try table.press("", code: 53)
    #expect(children.first?.accessibilityPerformPress() == true)
    #expect(table.canvas.editor.held != nil)
  }

  @Test func textIsTypedOnThePicture() throws {
    let table = try Table(tool: .text)
    table.canvas.mouseDown(with: try table.mouse(.leftMouseDown, 300, 300))
    #expect(table.canvas.isEditingText)
    let field = try #require(table.canvas.subviews.compactMap { $0 as? NSTextView }.first)
    field.insertText("日本 é", replacementRange: field.selectedRange())
    #expect(!table.canvas.performKeyEquivalent(with: try key(9, "v", .command)))
    table.canvas.mouseDown(with: try table.mouse(.leftMouseDown, 900, 900))
    table.canvas.mouseUp(with: try table.mouse(.leftMouseUp, 900, 900))
    #expect(!table.canvas.isEditingText)
    guard case .text(_, "日本 é", _)? = table.marks.first?.shape, table.marks.count == 1 else {
      Issue.record("\(table.marks)")
      return
    }
    try table.press("v")
    table.canvas.mouseDown(with: try table.mouse(.leftMouseDown, 320, 300, clicks: 2))
    #expect(table.canvas.isEditingText)
    table.canvas.endText()
    #expect(table.marks.count == 1)
  }

  @Test func zoomKeepsThePlaceUnderThePointer() throws {
    let table = try Table()
    #expect(table.canvas.zoom == 1)
    let place = CGPoint(x: 200, y: 150)
    let before = table.canvas.toPicture(place)
    table.canvas.zoom(to: 3, at: place)
    let after = table.canvas.toPicture(place)
    #expect(hypot(before.x - after.x, before.y - after.y) < 0.01)
    try table.press("0", .command)
    #expect(table.canvas.zoom == 1)
    try table.press("=", .command)
    #expect(table.canvas.zoom == 1.25)
    try table.press("1", .command)
    #expect(table.canvas.zoom == 1)
  }

  @Test func windowKeepsItsSizeWhateverTheScreen() throws {
    let table = try Table(size: CGSize(width: 1300, height: 800))
    // The picture, the distance of the buttons of the window above and below it, and the bar.
    let wanted = 800 + 2 * table.editor.window.buttonMargin + 40
    #expect(table.editor.window.contentLayoutRect.height == wanted)
    #expect(table.editor.window.contentLayoutRect.width == 1300 + wanted - 840)
    #expect(table.canvas.zoom == 1)
    let huge = try Table(size: CGSize(width: 5000, height: 3000))
    #expect(huge.editor.window.contentLayoutRect.width == 1400)
  }

  @Test func largePictureIsFittedAndPanned() throws {
    let table = try Table(size: CGSize(width: 3000, height: 1600), tool: .select)
    #expect(table.canvas.zoom < 0.5)
    table.canvas.zoom(to: 1)
    let place = CGPoint(x: 100, y: 100)
    let before = table.canvas.toPicture(place)
    let start = table.canvas.toPicture(CGPoint(x: 300, y: 300))
    table.canvas.mouseDown(with: try table.mouse(.leftMouseDown, start.x, start.y))
    let end = table.canvas.toPicture(CGPoint(x: 340, y: 310))
    table.canvas.mouseDragged(with: try table.mouse(.leftMouseDragged, end.x, end.y))
    table.canvas.mouseUp(with: try table.mouse(.leftMouseUp, end.x, end.y))
    let after = table.canvas.toPicture(place)
    #expect(abs(before.x - after.x - 80) < 1 && abs(before.y - after.y - 20) < 1)
  }

  @Test func copyDeliversAndCloses() async throws {
    let table = try Table()
    try table.drag((200, 200), (600, 400))
    try table.press("c", .command)
    try await until { table.closed.count == 1 }
    #expect(table.copied.map(\.marks.count) == [1])
    #expect(table.closed.first?.isDelivered == true)
  }

  @Test func failedCopyStaysOpenAndSaysSo() async throws {
    let table = try Table()
    table.copies = false
    try table.press("c", .command)
    try await until { table.editor.notice == "Not copied" }
    #expect(table.closed.isEmpty)
  }

  @Test func saveStaysOpenAndEscapeThenCloses() async throws {
    let table = try Table()
    table.problem = "Disk full"
    try table.drag((200, 200), (600, 400))
    try table.press("s", .command)
    try await until { table.editor.notice == "Disk full" }
    table.problem = nil
    try table.press("s", .command)
    try await until { table.editor.notice == "Saved" }
    #expect(table.saved.count == 1 && table.closed.isEmpty)
    try table.press("", code: 53)
    #expect(table.closed.isEmpty)
    try table.press("", code: 53)
    #expect(table.closed.first?.isDelivered == true)
  }

  @Test func closingAsksOnlyWhenSomethingWouldBeLost() async throws {
    let untouched = try Table()
    untouched.isKept = false
    try untouched.press("", code: 53)
    #expect(untouched.closed.count == 1)

    let kept = try Table()
    try kept.drag((200, 200), (600, 400))
    kept.editor.close()
    #expect(kept.closed.first?.isDelivered == false)

    let table = try Table()
    table.isKept = false
    var asked = 0
    var choice = EditorWindow.Choice.stay
    table.editor.ask = { _ in
      asked += 1
      return choice
    }
    try table.drag((200, 200), (600, 400))
    table.editor.close()
    try await until { asked == 1 }
    #expect(table.closed.isEmpty)
    choice = .discard
    table.editor.close()
    try await until { table.closed.count == 1 }
    #expect(table.closed.first?.drawing.isEmpty == true)

    let saving = try Table()
    saving.isKept = false
    saving.editor.ask = { _ in .save }
    try saving.drag((200, 200), (600, 400))
    saving.editor.close()
    try await until { saving.closed.count == 1 }
    #expect(saving.saved.count == 1 && saving.closed.first?.isDelivered == true)
  }

  @Test func cropShowsOnlyWhatIsKept() async throws {
    let table = try Table(tool: .crop)
    try table.press("c")
    try table.drag((400, 300), (1200, 800))
    #expect(table.canvas.editor.pendingCrop?.width ?? 0 > 700)
    try table.press("\r", code: 36)
    #expect(abs(table.canvas.editor.extent.width - 800) < 3)
    try table.press("c", .command)
    try await until { table.closed.count == 1 }
    #expect(table.copied.first?.crop != nil)
  }

  @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
  func editorIsDrawn(_ appearance: NSAppearance.Name) throws {
    let suffix = appearance == .aqua ? "light" : "dark"
    let table = try Table(drawing: Drawing(marks: sampleMarks), tool: .select)
    try table.press("\t", code: 48)
    try Pictures.drawWindow(table.editor.window, named: "editor-\(suffix)", appearance: appearance)
    try table.press("c")
    try table.drag((300, 200), (1500, 900))
    try Pictures.drawWindow(
      table.editor.window, named: "editor-crop-\(suffix)", appearance: appearance)
    try table.press("", code: 53)
    let light = Mark(
      shape: .spotlight(CGRect(x: 160, y: 220, width: 520, height: 140)),
      style: Tool.spotlight.style)
    let small = try Table(
      size: CGSize(width: 220, height: 90), drawing: Drawing(marks: [light]), tool: .pen)
    try Pictures.drawWindow(
      small.editor.window, named: "editor-small-\(suffix)", appearance: appearance)
  }

  @Test func canvasShowsWhatIsExported() throws {
    let table = try Table(drawing: Drawing(marks: sampleMarks), tool: .select)
    let picture = try Pictures.desktop(size: CGSize(width: 900, height: 560), scale: 2)
    try picture.drawn(Drawing(marks: sampleMarks)).encoded(as: .png).writeIfWanted("editor-result")
    let shown = try Pictures.drawWindow(
      table.editor.window, named: "editor-plain", appearance: .aqua)
    let origin = table.canvas.convert(table.canvas.onView(.zero), to: nil)
    let height = table.editor.window.frame.height
    let area = CGRect(x: origin.x * 2, y: (height - origin.y) * 2, width: 1800, height: 1120)
    let difference = try Pictures.difference(
      shown.cropped(to: area), picture.drawn(Drawing(marks: sampleMarks)))
    #expect(difference < 0.02, "\(difference)")
  }
}

@MainActor
@Suite struct EditingTests {
  /// Takes the screen, and opens the editor from its preview.
  private func edit(_ bench: Bench) async throws -> (id: UUID, editor: EditorWindow) {
    await bench.capturer.take(.screen)
    let entry = try #require(bench.previews.entries.first)
    return (entry.id, try await openEditor(bench, entry.id))
  }

  private func openEditor(_ bench: Bench, _ id: UUID) async throws -> EditorWindow {
    bench.captures.act(.edit, on: id)
    try await until { bench.captures.editors[id] != nil }
    return try #require(bench.captures.editors[id])
  }

  private func draw(_ editor: EditorWindow, _ tool: Tool = .cover) {
    editor.canvas.change { canvas in
      canvas.take(tool)
      _ = canvas.press(at: CGPoint(x: 100, y: 100), reach: 5)
      canvas.drag(to: CGPoint(x: 900, y: 700))
      canvas.release(at: CGPoint(x: 900, y: 700), reach: 5)
    }
  }

  @Test func editFromThePreviewCopiesTheResult() async throws {
    try await withBench { bench in
      let (id, editor) = try await edit(bench)
      #expect(bench.previews.entries.isEmpty)
      #expect(bench.presented == [editor.window])
      draw(editor)
      editor.perform(.copy)
      try await until { bench.captures.editors.isEmpty }
      let copied = try Bitmap.decoded(#require(bench.clipboard.written.first))
      let plain = try Pictures.desktop(size: CGSize(width: 1200, height: 800), scale: 2)
      #expect(try Pictures.difference(copied, plain) > 0.05)
      #expect(bench.previews.entries.isEmpty)
      await bench.captures.settle()
      #expect(try await bench.history.drawing(of: id).marks.count == 1)
      #expect(try await Pictures.difference(bench.history.picture(of: id), plain) == 0)
      #expect(bench.store.current.tool == .cover)
    }
  }

  @Test func fileOfTheHiddenStateDoesNotStayBehind() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let id = try #require(bench.previews.entries.first?.id)
      let folder = bench.folder.appending(path: "Files/\(id.uuidString)").path(
        percentEncoded: false)
      try await until { bench.captures.file(of: id) != nil }
      let editor = try await openEditor(bench, id)
      draw(editor)
      editor.perform(.copy)
      try await until {
        bench.captures.editors.isEmpty && !FileManager.default.fileExists(atPath: folder)
      }
    }
  }

  @Test func previewComesBackWithItsMarksAfterEscape() async throws {
    try await withBench { bench in
      let (id, editor) = try await edit(bench)
      draw(editor)
      editor.close()
      try await until { bench.previews.entries.map(\.id) == [id] }
      try await until { bench.captures.file(of: id) != nil }
      let file = try #require(bench.captures.file(of: id))
      let dragged = try Bitmap.decoded(Data(contentsOf: file))
      let plain = try Pictures.desktop(size: CGSize(width: 1200, height: 800), scale: 2)
      #expect(try Pictures.difference(dragged, plain) > 0.05)
      let folder = file.deletingLastPathComponent().path(percentEncoded: false)
      #expect(try FileManager.default.contentsOfDirectory(atPath: folder).count == 1)
      #expect(try await openEditor(bench, id).canvas.editor.drawing.marks.count == 1)
    }
  }

  @Test func recentOpensWithObjectsThatCanBeChanged() async throws {
    try await withBench { bench in
      let (id, editor) = try await edit(bench)
      draw(editor, .arrow)
      editor.perform(.copy)
      try await until { bench.captures.editors.isEmpty }
      await bench.captures.settle()
      let entry = try #require(await bench.history.entries.first)
      await bench.captures.open(entry, on: 1)
      let again = try #require(bench.captures.editors[id])
      #expect(again.canvas.editor.drawing.marks.map(\.tool) == [.arrow])
      await bench.captures.open(entry, on: 1)
      #expect(bench.captures.editors.count == 1 && bench.presented.count == 3)
      again.canvas.change { editor in
        editor.selectAll()
        editor.deleteSelection()
      }
      again.close()
      await bench.captures.settle()
      #expect(try await bench.history.drawing(of: id).isEmpty)
      #expect(bench.previews.entries.isEmpty)
    }
  }

  @Test func marksThatCannotBeReadAreLeftAlone() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      try await until { await bench.history.entries.count == 1 }
      let entry = try #require(await bench.history.entries.first)
      bench.previews.close(entry.id)
      let file = bench.folder.appending(path: "History/\(entry.id.uuidString)/drawing.json")
      let newer = Data(#"{"version":9}"#.utf8)
      try newer.write(to: file)
      await bench.captures.open(entry, on: 1)
      let (id, editor) = try #require(bench.captures.editors.first)
      #expect(id != entry.id && editor.notice == "Marks could not be read")
      draw(editor)
      editor.close()
      await bench.captures.settle()
      #expect(try Data(contentsOf: file) == newer)
      #expect(await bench.history.entries.count == 2)
    }
  }

  @Test func marksThatCannotBeStoredAskBeforeTheEnd() async throws {
    try await withBench { bench in
      try Data().write(to: bench.folder.appending(path: "History"))
      let (_, editor) = try await edit(bench)
      var asked = 0
      editor.ask = { _ in
        asked += 1
        return .stay
      }
      #expect(bench.captures.mayEnd())
      draw(editor)
      try await until { editor.notice == "Not kept in Recent" }
      #expect(!bench.captures.mayEnd())
      try await until { asked == 1 }
      #expect(bench.captures.editors.count == 1)
    }
  }

  @Test func saveWritesTheResultUnderTheUsualName() async throws {
    try await withBench { bench in
      bench.store.update { $0.format = .jpg }
      let (_, editor) = try await edit(bench)
      draw(editor)
      editor.perform(.save)
      try await until { editor.notice == "Saved" }
      #expect(bench.savedFiles().map { $0.hasSuffix(".jpg") } == [true])
      bench.store.update { $0.folder = bench.folder.appending(path: "gone/deep") }
      editor.perform(.save)
      try await until { editor.notice == "No folder deep" }
    }
  }

  @Test func editKeyGivesWayToTheKeyOfACapture() async throws {
    try await withBench { bench in
      let commandE = Shortcut(keyCode: 14, character: "e", modifiers: .command)
      bench.store.update { $0.shortcuts[.area] = commandE }
      await bench.capturer.take(.screen)
      let entry = try #require(bench.previews.entries.first)
      entry.card.setHovered(true)
      #expect(!bench.hotKeys.active.map(\.shortcut).contains(commandE))
      bench.hotKeys.press(Shortcut(keyCode: 36, character: nil, modifiers: .command))
      try await until { bench.captures.editors.count == 1 }
    }
  }

  @Test func missingPictureIsHeard() async throws {
    try await withBench { bench in
      var asked = 0
      bench.captures.askAboutDamage = {
        asked += 1
        return false
      }
      await bench.captures.open(History.Entry(id: UUID(), date: Date(), application: nil), on: 1)
      #expect(asked == 1 && bench.captures.editors.isEmpty)
    }
  }
}

extension Data {
  @MainActor
  fileprivate func writeIfWanted(_ name: String) throws {
    if let folder = ProcessInfo.processInfo.environment["NOOKSHOT_PICTURES"] {
      try write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }
  }
}
