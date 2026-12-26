import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import NookshotCore
import NookshotSystem
import Testing

private final class Anchor {}

@MainActor
@Test(arguments: [
  ("US", "e", UInt16(14)), ("French", "a", 12), ("Dvorak", "e", 2), ("German", "z", 16),
  ("Russian", "e", 14),
])
func lettersAreFoundOnRealLayouts(_ name: String, _ letter: String, _ keyCode: UInt16) throws {
  let layout = try #require(KeyboardMap.named("com.apple.keylayout.\(name)"))
  #expect(layout.keyCode(for: letter) == keyCode)
}

@MainActor
@Test func layoutInUseTypesLatinLetters() {
  #expect(KeyboardMap.current.keyCode(for: "e") != nil)
  #expect(KeyboardMap.current.character(for: 36) == nil)
  #expect(KeyboardMap.named("com.example.none") == nil)
}

@MainActor
@Test func shortcutsOfTheSystemAreRecognised() {
  let modifiers = CarbonHotKeys.carbon([.command, .shift])
  #expect(modifiers == 768)
  #expect(CarbonHotKeys.carbon([.control, .option]) == 6144)
  func entry(isOn: Bool) -> [String: Any] {
    [
      kHISymbolicHotKeyEnabled: isOn, kHISymbolicHotKeyCode: 21 as NSNumber,
      kHISymbolicHotKeyModifiers: 768 as NSNumber,
    ]
  }
  #expect(CarbonHotKeys.isListed(21, modifiers, in: [entry(isOn: true)]))
  #expect(!CarbonHotKeys.isListed(21, modifiers, in: [entry(isOn: false)]))
  #expect(!CarbonHotKeys.isListed(20, modifiers, in: [entry(isOn: true)]))
}

@Test func windowIsReadFromTheListOfTheSystem() {
  let bounds = ["X": 10, "Y": 20, "Width": 300, "Height": 200]
  let entry: [CFString: Any] = [
    kCGWindowNumber: 7 as NSNumber, kCGWindowOwnerName: "Mail", kCGWindowBounds: bounds,
    kCGWindowLayer: 3 as NSNumber, kCGWindowAlpha: 0.5 as NSNumber,
    kCGWindowOwnerPID: 42 as NSNumber,
  ]
  let expected = WindowInfo(
    id: 7, application: "Mail", frame: CGRect(x: 10, y: 20, width: 300, height: 200), layer: 3,
    alpha: 0.5, process: 42)
  #expect(WindowInfo(entry) == expected)
  #expect(WindowInfo([kCGWindowNumber: 7 as NSNumber]) == nil)
}

@MainActor
@Test func clipboardHoldsOnePictureInOneFormat() throws {
  let pasteboard = NSPasteboard.withUniqueName()
  defer { pasteboard.releaseGlobally() }
  let clipboard = SystemClipboard(pasteboard: pasteboard)
  #expect(clipboard.write(png: Data([1, 2, 3])))
  #expect(pasteboard.pasteboardItems?.count == 1)
  #expect(pasteboard.pasteboardItems?.first?.types.first == .png)
  #expect(pasteboard.data(forType: .png) == Data([1, 2, 3]))
}

private func run(_ arguments: String...) throws -> (
  status: Int32, output: String, diagnostics: String
) {
  let bundle = Bundle(for: Anchor.self).bundleURL
  let products = bundle.pathExtension == "xctest" ? bundle.deletingLastPathComponent() : bundle
  let process = Process()
  let output = Pipe()
  let diagnostics = Pipe()
  process.executableURL = products.appending(path: "nookshot")
  process.arguments = arguments
  process.standardOutput = output
  process.standardError = diagnostics
  try process.run()
  process.waitUntilExit()
  let read = { (pipe: Pipe) in
    String(decoding: try pipe.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
  }
  return (process.terminationStatus, try read(output), try read(diagnostics))
}

@Test func programPrintsItsVersionAndHelp() throws {
  let version = try run("--version")
  #expect(version.status == 0)
  #expect(version.output.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+\n/) != nil)
  #expect(try run("--help").output.hasPrefix("USAGE: nookshot"))
}

@Test func programRefusesWhatItDoesNotKnow() throws {
  let result = try run("--unknown")
  #expect(result.status == 2)
  #expect(result.output.isEmpty)
  #expect(result.diagnostics.contains("USAGE: nookshot"))
}
