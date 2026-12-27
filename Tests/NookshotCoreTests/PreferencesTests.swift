import CoreGraphics
import Foundation
import Testing

@testable import NookshotCore

/// Preferences that leave nothing on the machine.
@MainActor
final class MemoryStorage: PreferencesStorage {
  private var values: [String: Any] = [:]
  func object(forKey key: String) -> Any? { values[key] }
  func set(_ value: Any?, forKey key: String) { values[key] = value }
}

@MainActor
@Test func preferencesSurviveARestart() throws {
  let defaults = MemoryStorage()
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
    $0.historySize = 20
    $0.film.format = .gif
    $0.film.microphone = true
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

@MainActor
@Test func damagedPreferenceFallsBackAlone() throws {
  let defaults = MemoryStorage()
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

/// Whatever the picture is, the card has one size and nothing in it is transparent.
@Test(arguments: PreviewSize.allCases)
func everyPictureGivesTheSameCard(_ size: PreviewSize) throws {
  let shapes = [(1200, 750), (2000, 40), (40, 2000), (1, 1), (30, 30), (480, 300), (300, 480)]
  for (width, height) in shapes {
    let picture = try bitmap(width: width, height: height) { context in
      context.setFillColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    }
    let card = try picture.card(size.card, scale: 2)
    #expect(card.points == size.card && card.pixels.width == 2 * size.card.width)
    #expect(card.image.alphaInfo == .noneSkipFirst)
  }
}

/// The four corners and the middle of a card.
private func places(_ card: Bitmap) throws -> [[UInt8]] {
  let canvas = try Canvas(size: card.pixels, opaque: true)
  canvas.context.draw(card.image, in: CGRect(origin: .zero, size: card.pixels))
  let pixels = try canvas.pixels()
  let (right, bottom) = (pixels.width - 1, pixels.height - 1)
  return [(0, 0), (right, 0), (0, bottom), (right, bottom), (right / 2, bottom / 2)].map { x, y in
    let pixel = pixels[x, y]
    return [pixel.red, pixel.green, pixel.blue]
  }
}

/// A tall picture shows its top, a wide one its middle, and a small one fills the card too.
@Test func pictureFillsTheCard() throws {
  func striped(_ width: Int, _ height: Int, _ part: CGRect) throws -> [[UInt8]] {
    let picture = try bitmap(width: width, height: height) { context in
      context.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
      context.fill(CGRect(x: 0, y: 0, width: width, height: height))
      context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
      context.fill(part)
    }
    return try places(picture.card(PreviewSize.medium.card, scale: 2))
  }
  let red: [UInt8] = [255, 0, 0]
  // The origin of the pictures is at the lower left.
  #expect(
    try striped(200, 1000, CGRect(x: 0, y: 800, width: 200, height: 200)).allSatisfy { $0 == red })
  #expect(
    try striped(1000, 60, CGRect(x: 400, y: 0, width: 200, height: 60)).allSatisfy { $0 == red })
  #expect(try striped(16, 16, CGRect(x: 0, y: 0, width: 16, height: 16)).allSatisfy { $0 == red })
}

/// The shadow and the round corners of a window leave nothing dark in the card.
@Test func windowFillsTheCardWithoutItsShadow() throws {
  let picture = try bitmap(width: 1000, height: 700, opaque: false) { context in
    context.setShadow(
      offset: CGSize(width: 0, height: -10), blur: 60, color: CGColor(gray: 0, alpha: 0.6))
    context.setFillColor(gray: 1, alpha: 1)
    context.addPath(CGPath.round(CGRect(x: 100, y: 100, width: 800, height: 500), 40))
    context.fillPath()
  }
  let card = try picture.card(PreviewSize.medium.card, scale: 2)
  #expect(try places(card).allSatisfy { $0.allSatisfy { $0 > 250 } })
}
