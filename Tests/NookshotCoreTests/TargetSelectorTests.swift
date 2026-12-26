import CoreGraphics
import NookshotCore
import Testing

private let left = Display(id: 1, frame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 2)
private let right = Display(
  id: 2, frame: CGRect(x: 1000, y: 100, width: 800, height: 600), scale: 1)
private let front = WindowInfo(
  id: 7, application: "Front", frame: CGRect(x: 100, y: 100, width: 300, height: 200), layer: 0,
  alpha: 1, process: 9)
private let back = WindowInfo(
  id: 8, application: "Back", frame: CGRect(x: 50, y: 50, width: 600, height: 500), layer: 0,
  alpha: 1, process: 9)

private func selector(_ mode: TargetSelector.Mode = .area, at x: CGFloat = 10, _ y: CGFloat = 10)
  throws -> TargetSelector
{
  try #require(
    TargetSelector(
      mode: mode, displays: [left, right], windows: [front, back], pointer: CGPoint(x: x, y: y)))
}

private func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

@Test func dragTakesAnArea() throws {
  var selector = try selector()
  #expect(selector.handle(.press(point(20, 30))) == nil)
  #expect(selector.handle(.drag(point(120, 90))) == nil)
  #expect(selector.selection == CGRect(x: 20, y: 30, width: 100, height: 60))
  let area = Area(display: 1, frame: CGRect(x: 20, y: 30, width: 100, height: 60))
  #expect(selector.handle(.release(point(120, 90))) == .area(area))
}

@Test func dragWorksInEveryDirection() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(200, 200)))
  _ = selector.handle(.drag(point(150, 120)))
  #expect(selector.selection == CGRect(x: 150, y: 120, width: 50, height: 80))
}

@Test func dragStaysOnTheDisplayWhereItBegan() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(900, 700)))
  _ = selector.handle(.drag(point(1500, 2000)))
  #expect(selector.selection == CGRect(x: 900, y: 700, width: 100, height: 100))
}

@Test func edgesLieBetweenPixels() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(10.3, 10.3)))
  _ = selector.handle(.drag(point(20.7, 20.8)))
  #expect(selector.selection == CGRect(x: 10.5, y: 10.5, width: 10, height: 10.5))
  #expect(
    left.pixels(of: selector.selection ?? .zero) == CGRect(x: 21, y: 21, width: 20, height: 21))
}

@Test func pixelsCountFromTheDisplay() {
  #expect(
    right.pixels(of: CGRect(x: 1010, y: 120, width: 5, height: 6))
      == CGRect(x: 10, y: 20, width: 5, height: 6))
}

@Test func spaceMovesTheAreaWhileDragging() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(100, 100)))
  _ = selector.handle(.drag(point(200, 150)))
  _ = selector.handle(.space(down: true))
  _ = selector.handle(.drag(point(230, 170)))
  #expect(selector.selection == CGRect(x: 130, y: 120, width: 100, height: 50))
  _ = selector.handle(.space(down: false))
  _ = selector.handle(.drag(point(240, 180)))
  #expect(selector.selection == CGRect(x: 130, y: 120, width: 110, height: 60))
}

@Test func movedAreaKeepsItsSizeAtTheEdge() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(100, 100)))
  _ = selector.handle(.drag(point(200, 150)))
  _ = selector.handle(.space(down: true))
  _ = selector.handle(.drag(point(0, 0)))
  #expect(selector.selection == CGRect(x: 0, y: 0, width: 100, height: 50))
  _ = selector.handle(.space(down: false))
  _ = selector.handle(.drag(point(10, 5)))
  #expect(selector.selection == CGRect(x: 0, y: 0, width: 110, height: 55))
}

@Test func clickTakesTheWindowInFront() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(150, 150)))
  #expect(selector.handle(.release(point(151, 150))) == .window(front))
}

@Test func clickOnTheDesktopTakesNothing() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(900, 700)))
  #expect(selector.handle(.release(point(900, 700))) == nil)
  _ = selector.handle(.press(point(20, 20)))
  _ = selector.handle(.drag(point(40, 40)))
  #expect(selector.selection != nil)
}

@Test func areaThatShrinksToNothingTakesNothing() throws {
  var selector = try selector()
  _ = selector.handle(.press(point(20, 20)))
  _ = selector.handle(.drag(point(200, 200)))
  #expect(selector.handle(.release(point(20, 200))) == nil)
}

@Test func spaceSwitchesBetweenAreaAndWindow() throws {
  var selector = try selector(at: 60, 60)
  _ = selector.handle(.space(down: true))
  _ = selector.handle(.space(down: false))
  #expect(selector.mode == .window)
  #expect(selector.window == back)
  _ = selector.handle(.space(down: true))
  #expect(selector.mode == .area)
}

@Test func dragInWindowModeTakesTheWindowUnderThePointer() throws {
  var selector = try selector(.window)
  _ = selector.handle(.press(point(20, 20)))
  _ = selector.handle(.drag(point(150, 150)))
  #expect(selector.handle(.release(point(150, 150))) == nil)
}

@Test func escapeCancelsAtAnyMoment() throws {
  var selector = try selector()
  #expect(selector.handle(.cancel) == .cancelled)
  _ = selector.handle(.press(point(20, 20)))
  _ = selector.handle(.drag(point(200, 200)))
  #expect(selector.handle(.cancel) == .cancelled)
}

@Test func keysAloneTakeAnArea() throws {
  var selector = try selector()
  _ = selector.handle(.confirm)
  _ = selector.handle(.nudge(CGVector(dx: 20, dy: 0)))
  _ = selector.handle(.nudge(CGVector(dx: 0, dy: 40)))
  let area = Area(display: 1, frame: CGRect(x: 10, y: 10, width: 10, height: 20))
  #expect(selector.handle(.confirm) == .area(area))
}

@Test func pointerMovesToTheOtherDisplay() throws {
  var selector = try selector()
  _ = selector.handle(.move(point(1200, 300)))
  #expect(selector.display == right)
  _ = selector.handle(.move(point(1200, 5000)))
  #expect(selector.pointer == point(1200, 700))
}

@Test func withoutDisplayThereIsNothingToSelect() {
  #expect(TargetSelector(mode: .area, displays: [], windows: [], pointer: .zero) == nil)
}

@Test func onlyWindowsOfPeopleCanBeTaken() {
  func window(
    _ id: UInt32, layer: Int = 0, alpha: Double = 1, size: CGFloat = 100, name: String = "App",
    process: Int32 = 1
  )
    -> WindowInfo
  {
    WindowInfo(
      id: id, application: name, frame: CGRect(x: 0, y: 0, width: size, height: size), layer: layer,
      alpha: alpha,
      process: process)
  }
  let windows = [
    window(1), window(2, layer: 3), window(3, layer: 25), window(4, layer: 101),
    window(5, alpha: 0), window(6, size: 10),
    window(7, name: "Dock"), window(8, layer: 25, process: 42), window(9, process: 42),
    window(10, layer: 3, process: 42),
  ]
  #expect(windows.selectable(own: 42).map(\.id) == [1, 2, 4, 9])
}
