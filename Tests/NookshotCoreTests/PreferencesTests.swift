import CoreGraphics
import Foundation
import NookshotCore
import Testing

@MainActor
private func withDefaults(_ body: (UserDefaults) throws -> Void) throws {
  let name = "nookshot-tests-\(UUID().uuidString)"
  let defaults = try #require(UserDefaults(suiteName: name))
  defer { defaults.removePersistentDomain(forName: name) }
  try body(defaults)
}

@MainActor
@Test func preferencesSurviveARestart() throws {
  try withDefaults { defaults in
    let store = PreferencesStore(defaults: defaults)
    #expect(store.current == Preferences())
    var seen = 0
    store.changed = { _ in seen += 1 }
    store.update {
      $0.shortcuts[.area] = Shortcut(keyCode: 14, character: "e", modifiers: .command)
      $0.shortcuts[.window] = nil
      $0.afterCapture = [.copy, .save]
      $0.previewSide = .right
      $0.previewSize = .large
      $0.folder = URL(filePath: "/tmp/a b/", directoryHint: .isDirectory)
      $0.namePattern = "{app}"
      $0.format = .jpg
      $0.quality = 0.5
      $0.density = .single
      $0.windowShadow = false
      $0.sound = true
      $0.historyLimit = 10
    }
    store.update { _ in }
    #expect(seen == 1)
    let area = Area(display: 3, frame: CGRect(x: 1, y: 2, width: 3, height: 4))
    store.lastArea = area
    store.hadPermission = true
    let again = PreferencesStore(defaults: defaults)
    #expect(again.current == store.current)
    #expect(again.lastArea == area)
    #expect(again.hadPermission)
  }
}

@MainActor
@Test func damagedPreferenceFallsBackAlone() throws {
  try withDefaults { defaults in
    defaults.set(Data("nonsense".utf8), forKey: "shortcuts")
    defaults.set("tiff", forKey: "format")
    defaults.set(40.0, forKey: "quality")
    defaults.set("relative", forKey: "folder")
    defaults.set(-5, forKey: "historyLimit")
    defaults.set(255, forKey: "afterCapture")
    defaults.set("right", forKey: "previewSide")
    let store = PreferencesStore(defaults: defaults)
    var expected = Preferences()
    expected.previewSide = .right
    expected.afterCapture = [.preview, .copy, .save]
    #expect(store.current == expected)
  }
}

@Test func previewsStackFromTheCorner() {
  let area = CGRect(x: 100, y: 50, width: 1000, height: 400)
  let sizes = Array(repeating: CGSize(width: 200, height: 150), count: 5)
  let left = PreviewStack(side: .left).frames(for: sizes, in: area)
  #expect(
    left == [
      CGRect(x: 116, y: 66, width: 200, height: 150),
      CGRect(x: 116, y: 228, width: 200, height: 150),
    ])
  #expect(PreviewStack(side: .right).frames(for: sizes, in: area).first?.maxX == 1084)
  #expect(PreviewStack(side: .left).frames(for: sizes, in: .zero).count == 1)
}

@Test func swipeOutClosesAndSwipeInDoesNot() {
  let left = PreviewStack(side: .left)
  #expect(left.leaves(CGVector(dx: -10, dy: 3)))
  #expect(!left.leaves(CGVector(dx: 10, dy: 3)))
  #expect(!left.leaves(CGVector(dx: -3, dy: 10)))
  #expect(PreviewStack(side: .right).leaves(CGVector(dx: 10, dy: 3)))
}

@Test(arguments: PreviewSize.allCases)
func cardStaysWithinItsLimits(_ size: PreviewSize) {
  let (largest, smallest) = size.limits
  #expect(size.card(for: CGSize(width: 5000, height: 10)) == smallest)
  #expect(size.card(for: CGSize(width: 10, height: 5000)) == largest)
  #expect(size.card(for: .zero) == smallest)
}
