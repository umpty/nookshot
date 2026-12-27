import CoreGraphics
import Foundation
import NookshotCore
import Testing

private func editor(_ tool: Tool, drawing: Drawing = Drawing(), scale: CGFloat = 1) -> Editor {
  Editor(
    size: CGSize(width: 400, height: 300), scale: scale, drawing: drawing, tool: tool, styles: [:])
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

extension Editor {
  fileprivate mutating func stroke(_ start: CGPoint, _ end: CGPoint, _ modifiers: Modifiers = []) {
    _ = press(at: start, modifiers: modifiers, reach: 6)
    drag(to: end, modifiers: modifiers)
    release(at: end, modifiers: modifiers, reach: 6)
  }

  fileprivate mutating func click(_ place: CGPoint, _ modifiers: Modifiers = []) {
    _ = press(at: place, modifiers: modifiers, reach: 6)
    release(at: place, modifiers: modifiers, reach: 6)
  }
}

@Test func dragDrawsAndHoldsTheMark() throws {
  var editor = editor(.arrow)
  editor.stroke(point(10, 10), point(100, 60))
  #expect(editor.drawing.marks.map(\.shape) == [.arrow(from: point(10, 10), to: point(100, 60))])
  #expect(editor.held?.handles == [.start, .end])
  #expect(editor.tool == .arrow)
}

@Test(arguments: Tool.allCases.filter { ![.select, .text, .crop].contains($0) })
func everyToolDrawsUndoesAndRedoes(_ tool: Tool) throws {
  var editor = editor(tool)
  editor.stroke(point(20, 20), point(120, 90))
  let mark = try #require(editor.drawing.marks.first)
  #expect(mark.tool == tool)
  let drawn = editor.drawing
  editor.undo()
  #expect(editor.drawing.isEmpty && editor.selection.isEmpty && !editor.canUndo)
  editor.redo()
  #expect(editor.drawing == drawn && !editor.canRedo)
}

@Test func shiftMakesStraightLinesAndSquares() {
  var line = editor(.line)
  line.stroke(point(10, 10), point(110, 14), .shift)
  #expect(line.drawing.marks.first?.shape == .line(from: point(10, 10), to: point(110, 10)))
  var square = editor(.rectangle)
  square.stroke(point(100, 100), point(60, 90), .shift)
  #expect(
    square.drawing.marks.first?.shape == .rectangle(CGRect(x: 60, y: 60, width: 40, height: 40)))
}

@Test func clickWithADrawingToolSelectsWhatIsThere() {
  var editor = editor(.arrow)
  editor.stroke(point(10, 10), point(100, 10))
  editor.click(point(200, 200))
  #expect(editor.drawing.marks.count == 1 && editor.selection.isEmpty)
  editor.click(point(50, 11))
  #expect(editor.held?.id == editor.drawing.marks.first?.id)
  editor.undo()
  #expect(editor.drawing.isEmpty)
}

@Test func heldMarkIsMovedAndResizedWithoutChangingTheTool() {
  var editor = editor(.rectangle)
  editor.stroke(point(10, 10), point(60, 60))
  editor.stroke(point(35, 35), point(45, 40))
  #expect(
    editor.drawing.marks.map(\.shape) == [.rectangle(CGRect(x: 20, y: 15, width: 50, height: 50))])
  editor.stroke(point(70, 65), point(90, 95))
  #expect(
    editor.drawing.marks.map(\.shape) == [.rectangle(CGRect(x: 20, y: 15, width: 70, height: 80))])
  editor.undo()
  editor.undo()
  #expect(
    editor.drawing.marks.map(\.shape) == [.rectangle(CGRect(x: 10, y: 10, width: 50, height: 50))])
}

@Test func selectionToolSelectsMovesAndPans() {
  var editor = editor(.line)
  editor.stroke(point(10, 10), point(100, 10))
  editor.stroke(point(10, 100), point(100, 100))
  editor.take(.select)
  let answer = editor.press(at: point(300, 250), reach: 6)
  #expect(answer == .pan)
  #expect(editor.selection.isEmpty)
  editor.click(point(50, 10))
  editor.click(point(50, 100), .shift)
  #expect(editor.selection.count == 2 && editor.held == nil)
  editor.stroke(point(50, 100), point(60, 120))
  #expect(
    editor.drawing.marks.map(\.shape) == [
      .line(from: point(20, 30), to: point(110, 30)),
      .line(from: point(20, 120), to: point(110, 120)),
    ])
  editor.click(point(50, 120), .shift)
  #expect(editor.selection.count == 1)
}

@Test func stepsCountByThemselves() throws {
  var editor = editor(.step)
  for x in [50, 100, 150] { editor.click(point(CGFloat(x), 50)) }
  let ids = editor.drawing.marks.map(\.id)
  #expect(ids.map(editor.drawing.number) == [1, 2, 3])
  editor.select([ids[0]])
  editor.deleteSelection()
  #expect(editor.drawing.number(of: ids[2]) == 2)
}

@Test func textIsOneStepAndAnEmptyOneIsNone() throws {
  var editor = editor(.text)
  guard case .editText(let id) = editor.press(at: point(50, 50), reach: 6) else {
    Issue.record("no text to edit")
    return
  }
  editor.release(at: point(50, 50), reach: 6)
  editor.setText("Hello", of: id)
  #expect(editor.drawing.marks.count == 1)
  let answer = editor.press(at: point(52, 50), reach: 6)
  #expect(answer == .done)
  editor.release(at: point(52, 50), reach: 6)
  editor.undo()
  #expect(editor.drawing.isEmpty && !editor.canUndo)
  if case .editText(let empty) = editor.press(at: point(90, 90), reach: 6) {
    editor.setText(" \n", of: empty)
  }
  #expect(editor.drawing.isEmpty && !editor.canUndo)
}

@Test func styleIsRememberedForEachTool() {
  var editor = editor(.arrow)
  editor.set(ink: .blue)
  editor.take(.rectangle)
  #expect(editor.style.ink == .red)
  editor.set(thickness: .heavy)
  editor.stroke(point(10, 10), point(60, 60))
  editor.take(.arrow)
  #expect(editor.style == Style(ink: .blue, thickness: .regular))
  #expect(editor.styles[.rectangle]?.thickness == .heavy)
}

@Test func styleOfASelectionIsChangedAndUndone() throws {
  var editor = editor(.step, scale: 2)
  editor.click(point(50, 50))
  editor.set(thickness: .heavy)
  editor.set(ink: .green)
  let mark = try #require(editor.drawing.marks.first)
  #expect(mark.style == Style(ink: .green, thickness: .heavy))
  #expect(mark.shape == .step(center: point(50, 50), radius: 48))
  editor.undo()
  editor.undo()
  #expect(editor.drawing.marks.first?.style == Style(ink: .red, thickness: .regular))
  #expect(editor.styles[.step]?.ink == .green)
}

@Test func keysMoveInOneStepToUndo() {
  var editor = editor(.rectangle)
  editor.stroke(point(10, 10), point(60, 60))
  for _ in 0..<5 { editor.nudge(by: CGVector(dx: 1, dy: 0)) }
  editor.stretch(by: CGVector(dx: 0, dy: 10))
  #expect(
    editor.drawing.marks.first?.shape == .rectangle(CGRect(x: 15, y: 10, width: 50, height: 60)))
  editor.undo()
  #expect(
    editor.drawing.marks.first?.shape == .rectangle(CGRect(x: 10, y: 10, width: 50, height: 50)))
}

@Test func duplicateLiesBesideAndIsHeld() {
  var editor = editor(.ellipse)
  editor.stroke(point(10, 10), point(60, 60))
  editor.duplicateSelection()
  #expect(editor.drawing.marks.count == 2)
  #expect(editor.held?.shape == .ellipse(CGRect(x: 22, y: 22, width: 50, height: 50)))
  editor.selectAll()
  editor.deleteSelection()
  #expect(editor.drawing.isEmpty)
}

@Test func keyboardAloneMakesAndFindsMarks() throws {
  var editor = editor(.arrow)
  let answer = editor.insert(in: editor.extent)
  #expect(answer == .done)
  editor.take(.pixelate)
  _ = editor.insert(in: editor.extent)
  editor.take(.text)
  guard case .editText(let id) = editor.insert(in: editor.extent) else {
    Issue.record("no text to edit")
    return
  }
  editor.setText("x", of: id)
  let ids = editor.drawing.marks.map(\.id)
  editor.selectNext()
  #expect(editor.selection == [ids[0]])
  editor.selectNext(backwards: true)
  #expect(editor.selection == [ids[2]])
}

@Test func cropIsChosenKeptAndUndone() {
  var editor = editor(.arrow)
  editor.take(.crop)
  editor.stroke(point(50, 40), point(250, 140))
  #expect(editor.pendingCrop == CGRect(x: 50, y: 40, width: 200, height: 100))
  editor.stroke(point(100, 100), point(120, 90))
  #expect(editor.pendingCrop == CGRect(x: 70, y: 30, width: 200, height: 100))
  editor.stroke(point(270, 130), point(500, 500))
  #expect(editor.pendingCrop == CGRect(x: 70, y: 30, width: 330, height: 270))
  editor.nudgeCrop(by: CGVector(dx: -10, dy: 0), isResizing: true)
  editor.nudgeCrop(by: CGVector(dx: -5, dy: 0), isResizing: false)
  editor.confirmCrop()
  #expect(editor.tool == .arrow && editor.pendingCrop == nil)
  #expect(editor.extent == CGRect(x: 65, y: 30, width: 320, height: 270))
  editor.undo()
  #expect(editor.extent == CGRect(x: 0, y: 0, width: 400, height: 300))
}

@Test func escapeGoesBackOneThingAtATime() {
  var editor = editor(.arrow)
  editor.stroke(point(10, 10), point(100, 10))
  _ = editor.press(at: point(200, 200), reach: 6)
  editor.drag(to: point(250, 250))
  let endsLine = editor.cancel()
  #expect(endsLine && editor.drawing.marks.count == 1)
  editor.take(.crop)
  editor.stroke(point(50, 40), point(250, 140))
  let endsCrop = editor.cancel()
  #expect(endsCrop && editor.tool == .arrow && editor.drawing.crop == nil)
  editor.selectAll()
  let endsSelection = editor.cancel()
  #expect(endsSelection && editor.selection.isEmpty)
  let endsNothing = editor.cancel()
  #expect(!endsNothing)
}

@Test func undoRestoresEveryStateOfARandomSession() {
  var random = SeededGenerator(state: 42)
  for _ in 0..<40 {
    var editor = editor(.arrow)
    var states = [editor.drawing]
    for _ in 0..<60 {
      let before = editor.drawing
      func place() -> CGPoint {
        point(
          CGFloat(Int.random(in: 0...400, using: &random)),
          CGFloat(Int.random(in: 0...300, using: &random)))
      }
      switch Int.random(in: 0..<9, using: &random) {
      case 0: editor.take(Tool.allCases.randomElement(using: &random) ?? .arrow)
      case 1: editor.set(ink: Ink.allCases.randomElement(using: &random) ?? .red)
      case 2: editor.set(thickness: Thickness.allCases.randomElement(using: &random) ?? .bold)
      case 3: editor.deleteSelection()
      case 4: editor.duplicateSelection()
      case 5: editor.selectNext()
      default:
        let start = place()
        if case .editText(let id) = editor.press(at: start, reach: 6) {
          editor.setText("text", of: id)
        } else {
          editor.drag(to: place())
          editor.release(at: place(), reach: 6)
        }
      }
      if editor.drawing != before { states.append(editor.drawing) }
    }
    if editor.tool == .crop {
      let before = editor.drawing
      editor.confirmCrop()
      if editor.drawing != before { states.append(editor.drawing) }
    }
    for state in states.dropLast().reversed() {
      editor.undo()
      #expect(editor.drawing == state)
    }
    #expect(!editor.canUndo)
    for state in states.dropFirst() {
      editor.redo()
      #expect(editor.drawing == state)
    }
  }
}

struct SeededGenerator: RandomNumberGenerator {
  var state: UInt64
  mutating func next() -> UInt64 {
    state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
    return state ^ (state >> 33)
  }
}

// MARK: Files and forms

private let samples: [Mark.Shape] = [
  .arrow(from: point(20, 80), to: point(140, 20)), .line(from: point(20, 100), to: point(140, 100)),
  .rectangle(CGRect(x: 160, y: 20, width: 90, height: 60)),
  .ellipse(CGRect(x: 270, y: 20, width: 90, height: 60)),
  .pen([point(20, 130), point(50, 120), point(80, 150), point(140, 130)]),
  .highlighter([point(160, 120), point(250, 120)]),
  .text(origin: point(270, 100), string: "Two\nlines", size: 28),
  .step(center: point(40, 200), radius: 20),
  .blur(CGRect(x: 80, y: 180, width: 80, height: 40), seed: 1),
  .pixelate(CGRect(x: 180, y: 180, width: 80, height: 40), seed: 2),
  .cover(CGRect(x: 280, y: 180, width: 80, height: 40)),
  .spotlight(CGRect(x: 10, y: 10, width: 380, height: 230)),
]

@Test func drawingSurvivesItsFile() throws {
  let marks = samples.map { Mark(shape: $0, style: Style(ink: .green, thickness: .bold)) }
  let drawing = Drawing(marks: marks, crop: CGRect(x: 5, y: 5, width: 300, height: 200))
  #expect(try Drawing.decoded(drawing.encoded()) == drawing)
}

@Test func fileOfANewerVersionIsNotGuessedAt() throws {
  #expect(throws: DrawingError.newerVersion) {
    try Drawing.decoded(Data(#"{"version":2,"more":[]}"#.utf8))
  }
  #expect(throws: DrawingError.notValid) { try Drawing.decoded(Data("{".utf8)) }
  #expect(throws: DrawingError.notValid) {
    try Drawing.decoded(Data(#"{"version":1,"drawing":{"marks":[{}]}}"#.utf8))
  }
  let far = Drawing(marks: [
    Mark(shape: .cover(CGRect(x: 1e300, y: 0, width: 10, height: 10)), style: Tool.cover.style)
  ])
  #expect(throws: DrawingError.notValid) { try Drawing.decoded(far.encoded()) }
  let huge = Drawing(marks: [Mark(shape: .step(center: .zero, radius: 1e5), style: Tool.step.style)]
  )
  #expect(throws: DrawingError.notValid) { try Drawing.decoded(huge.encoded()) }
  let empty = Drawing(marks: [Mark(shape: .pen([]), style: Tool.pen.style)])
  #expect(throws: DrawingError.notValid) { try Drawing.decoded(empty.encoded()) }
}

@Test(arguments: samples)
func everyMarkMovesResizesAndIsHit(_ shape: Mark.Shape) throws {
  let mark = Mark(shape: shape, style: Style(ink: .red, thickness: .regular))
  let moved = mark.moved(by: CGVector(dx: 10, dy: 5))
  #expect(moved.frame(scale: 1).origin == mark.frame(scale: 1).offsetBy(dx: 10, dy: 5).origin)
  let handle = try #require(mark.handles.last { $0 == .end || $0 == .bottomRight })
  let corner = mark.position(of: handle, scale: 1)
  let larger = mark.resized(
    by: handle, to: point(corner.x + 20, corner.y + 20), isEven: false, scale: 1)
  #expect(larger.frame(scale: 1) != mark.frame(scale: 1))
  let isShape = mark.tool == .rectangle || mark.tool == .ellipse
  let frame = mark.frame(scale: 1)
  let place = isShape ? point(frame.midX, frame.minY) : point(frame.midX, frame.midY)
  if mark.tool != .pen { #expect(mark.isHit(at: place, tolerance: 6, scale: 1)) }
  #expect(!mark.isHit(at: point(-50, -50), tolerance: 6, scale: 1))
}

@Test func cornerOfATextKeepsTheOppositeOne() throws {
  let mark = Mark(
    shape: .text(origin: point(100, 100), string: "Text", size: 20), style: Tool.text.style)
  let old = mark.frame(scale: 1)
  let larger = mark.resized(by: .topLeft, to: point(60, 80), isEven: false, scale: 1).frame(
    scale: 1)
  #expect(larger.width > old.width)
  #expect(abs(larger.maxX - old.maxX) < 0.01 && abs(larger.maxY - old.maxY) < 0.01)
}

@Test(arguments: [Handle.topLeft, .topRight, .bottomRight, .bottomLeft])
func evenCornerKeepsProportions(_ handle: Handle) {
  let area = CGRect(x: 100, y: 100, width: 80, height: 40)
  let corner = handle.position(on: area)
  let resized = handle.resize(area, to: point(corner.x + 13, corner.y - 9), isEven: true)
  #expect(abs(resized.width / resized.height - 2) < 0.001)
}

@Test func resultIsCroppedAndHoldsItsMarks() throws {
  let picture = try bitmap(width: 100, height: 80) { context in
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
  }
  let line = Mark(
    shape: .line(from: point(0, 40), to: point(100, 40)),
    style: Style(ink: .blue, thickness: .regular))
  let result = try picture.drawn(
    Drawing(marks: [line], crop: CGRect(x: 10, y: 20, width: 50, height: 40)))
  #expect(result.pixels == CGSize(width: 50, height: 40) && result.scale == 2)
  #expect(try color(of: result, x: 25, y: 20) == [26, 115, 240, 255])
  #expect(try color(of: result, x: 25, y: 2) == [255, 255, 255, 255])
  #expect(
    try picture.drawn(Drawing(crop: CGRect(x: 500, y: 500, width: 10, height: 10))).pixels
      == picture.pixels)
}

@Test func spotlightDarkensOnlyWhatIsAround() throws {
  let picture = try bitmap(width: 100, height: 80) { context in
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
  }
  let light = Mark(
    shape: .spotlight(CGRect(x: 20, y: 20, width: 40, height: 40)), style: Tool.spotlight.style)
  let result = try picture.drawn(Drawing(marks: [light]))
  #expect(try color(of: result, x: 40, y: 40) == [255, 255, 255, 255])
  #expect(try color(of: result, x: 5, y: 5)[0] < 130)
}
