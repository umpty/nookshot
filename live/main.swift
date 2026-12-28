import AppKit
import Carbon.HIToolbox
import CoreAudio

// Uses the installed application the way a person does, and looks at the result from outside.
guard ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else {
  print("live tests take over the screen and the keyboard, so they only run on a worker of GitHub")
  exit(2)
}

if CommandLine.arguments[1] == "hold" {
  // Another program that keeps a combination to itself.
  var held: EventHotKeyRef?
  let status = RegisterEventHotKey(
    UInt32(kVK_ANSI_K), UInt32(cmdKey | optionKey), EventHotKeyID(signature: 1, id: 1),
    GetApplicationEventTarget(),
    OptionBits(
      CommandLine.arguments[2] == "exclusive" ? kEventHotKeyExclusive : kEventHotKeyNoOptions),
    &held)
  print("     another program holds Option Command K, \(CommandLine.arguments[2]): \(status)")
  fflush(stdout)
  NSApplication.shared.setActivationPolicy(.prohibited)
  NSApplication.shared.run()
}

let identifier = "io.github.umpty.nookshot"
let pictures = URL(filePath: CommandLine.arguments[1])
var failures = 0

func check(_ name: String, _ isRight: Bool, _ detail: @autoclosure () -> String = "") {
  print("\(isRight ? "ok  " : "FAIL") \(name) \(detail())")
  if !isRight { failures += 1 }
}

var skipped: [String] = []

/// Names what this Mac cannot show. A worker of GitHub can show everything, so there it is a failure.
func skip(_ name: String, because reason: String) {
  if ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted" {
    return check(name, false, reason)
  }
  print("SKIP \(name): \(reason)")
  skipped.append(name)
}

/// Whether there is a device that plays, or one that listens.
func hasSoundDevice(_ selector: AudioObjectPropertySelector) -> Bool {
  var address = AudioObjectPropertyAddress(
    mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
    mElement: kAudioObjectPropertyElementMain)
  var device = AudioDeviceID(kAudioObjectUnknown)
  var size = UInt32(MemoryLayout<AudioDeviceID>.size)
  let status = AudioObjectGetPropertyData(
    AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
  return status == noErr && device != kAudioObjectUnknown
}

func onMain<Value: Sendable>(_ body: @MainActor @Sendable () -> Value) -> Value {
  DispatchQueue.main.sync { MainActor.assumeIsolated(body) }
}

/// How many pixels a point has on this display: one on a worker of GitHub, two on most Macs.
let density =
  CGFloat(CGDisplayCopyDisplayMode(CGMainDisplayID())?.pixelWidth ?? 1)
  / max(1, CGDisplayBounds(CGMainDisplayID()).width)

func wait(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

func waitFor(_ limit: Double = 10, _ condition: () -> Bool) -> Double? {
  let start = ContinuousClock.now
  while !condition() {
    if ContinuousClock.now - start > .seconds(limit) { return nil }
    usleep(1000)
  }
  let time = ContinuousClock.now - start
  return Double(time.components.seconds) * 1000 + Double(time.components.attoseconds) / 1e15
}

// MARK: The program in use

final class Stage: NSObject, NSApplicationDelegate {
  static let shared = Stage()
  let window = NSWindow(
    contentRect: NSRect(x: 300, y: 250, width: 500, height: 350), styleMask: [.titled, .closable],
    backing: .buffered,
    defer: false)
  let text = NSTextView(frame: NSRect(x: 20, y: 20, width: 460, height: 60))
  let target = DropTarget(frame: NSRect(x: 0, y: 0, width: 160, height: 160))
  let targetWindow = NSWindow(
    contentRect: NSRect(x: 830, y: 100, width: 160, height: 160), styleMask: .borderless,
    backing: .buffered, defer: false)
  var ownShortcut = 0

  func applicationDidFinishLaunching(_ notification: Notification) {
    let menu = NSMenu()
    let item = NSMenuItem()
    let submenu = NSMenu(title: "Stage")
    let own = NSMenuItem(title: "Own Shortcut", action: #selector(pressed), keyEquivalent: "e")
    own.target = self
    submenu.addItem(own)
    item.submenu = submenu
    menu.addItem(item)
    NSApp.mainMenu = menu
    window.title = "Stage"
    let pattern = Pattern(frame: window.contentLayoutRect)
    text.insertionPointColor = .clear
    text.font = .systemFont(ofSize: 14)
    pattern.addSubview(text)
    window.contentView = pattern
    targetWindow.contentView = target
    targetWindow.orderFront(nil)
    window.makeKeyAndOrderFront(nil)
    window.makeFirstResponder(text)
    NSApp.activate(ignoringOtherApps: true)
    Thread.detachNewThread {
      wait(2)
      if let minutes = ProcessInfo.processInfo.environment["LONG"].flatMap(Double.init), minutes > 0
      {
        endurance(minutes: minutes)
      } else {
        scenario()
        endurance(minutes: 0)
        updated()
      }
      if !skipped.isEmpty { print("\(skipped.count) live tests skipped: \(skipped)") }
      print(
        failures > 0
          ? "\(failures) live tests failed"
          : skipped.isEmpty ? "all live tests passed" : "all other live tests passed")
      exit(failures == 0 ? 0 : 1)
    }
  }

  @objc func pressed() { ownShortcut += 1 }
}

/// A place in another program where files can be dropped.
final class DropTarget: NSView {
  var received: (name: String, pixels: Pixels?)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) { nil }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.gray.setFill()
    bounds.fill()
  }

  private(set) var isEntered = false

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    isEntered = true
    return .copy
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    guard let file = NSURL(from: sender.draggingPasteboard) as URL? else { return false }
    received = (file.lastPathComponent, Pixels(read(try? Data(contentsOf: file))))
    return true
  }
}

final class Pattern: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let colors: [NSColor] = [.red, .green, .blue, .white, .black, .orange]
    for row in 0..<20 {
      for column in 0..<25 {
        colors[(row * 7 + column * 3) % colors.count].setFill()
        NSRect(x: column * 20, y: row * 20, width: 20, height: 20).fill()
      }
    }
  }
}

// MARK: Keys and mouse

func key(_ code: Int, _ flags: CGEventFlags = [], down: Bool) {
  let event = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(code), keyDown: down)
  event?.flags = flags
  event?.post(tap: .cghidEventTap)
}

func press(_ code: Int, _ flags: CGEventFlags = []) {
  key(code, flags, down: true)
  wait(0.02)
  key(code, flags, down: false)
}

func mouse(_ type: CGEventType, _ point: CGPoint) {
  CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
    .post(tap: .cghidEventTap)
  wait(0.02)
}

func drag(from start: CGPoint, to end: CGPoint, steps: Int = 12, release: Bool = true) {
  mouse(.mouseMoved, start)
  mouse(.leftMouseDown, start)
  for step in 1...steps {
    let part = CGFloat(step) / CGFloat(steps)
    mouse(
      .leftMouseDragged,
      CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
  }
  if release { mouse(.leftMouseUp, end) }
}

// MARK: What the application shows

struct Shown {
  let id: Int
  let layer: Int
  let frame: CGRect
}

func windows() -> [Shown] {
  let list =
    CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
  return list.compactMap { entry in
    guard entry[kCGWindowOwnerName as String] as? String == "nookshot",
      let bounds = entry[kCGWindowBounds as String] as? [String: Any],
      let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
    else { return nil }
    return Shown(
      id: entry[kCGWindowNumber as String] as? Int ?? 0,
      layer: entry[kCGWindowLayer as String] as? Int ?? 0, frame: frame)
  }
}

func overlays() -> [Shown] { windows().filter { $0.layer == 1000 } }
/// The cards. Each lies on a window with its shadow, which is larger on every side.
func previews() -> [Shown] {
  let all = windows().filter { $0.layer == 25 && $0.frame.height > 60 }
  return all.filter { one in
    !all.contains { $0.id != one.id && one.frame.insetBy(dx: 1, dy: 1).contains($0.frame) }
  }
}

struct Pixels: Equatable {
  let width: Int
  let height: Int
  let bytes: [UInt8]

  init?(_ image: CGImage?) {
    guard let image, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    width = image.width
    height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let isDrawn = bytes.withUnsafeMutableBytes { buffer in
      guard
        let context = CGContext(
          data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
          bytesPerRow: image.width * 4, space: space,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
      return true
    }
    guard isDrawn else { return nil }
    self.bytes = bytes
  }

  /// The first columns only.
  func columns(_ count: Int) -> Pixels? {
    guard count <= width else { return nil }
    let rows = (0..<height).flatMap { row in
      bytes[(row * width * 4)..<((row * width + count) * 4)]
    }
    return Pixels(width: count, height: height, bytes: rows)
  }

  /// What lies in `area`, in points from the upper left of the display.
  func part(_ area: CGRect) -> Pixels? {
    let (left, top) = (Int(area.minX * density), Int(area.minY * density))
    let (across, down) = (Int(area.width * density), Int(area.height * density))
    guard left + across <= width, top + down <= height else { return nil }
    var rows: [UInt8] = []
    for row in top..<(top + down) {
      let start: Int = (row * width + left) * 4
      let end: Int = start + across * 4
      rows.append(contentsOf: bytes[start..<end])
    }
    return Pixels(width: across, height: down, bytes: rows)
  }

  private init(width: Int, height: Int, bytes: [UInt8]) {
    self.width = width
    self.height = height
    self.bytes = bytes
  }

  /// The share of pixels that differ by more than `steps`, below the first `skip` rows.
  func difference(to other: Pixels, skippingRows skip: Int = 0, steps: Int = 2) -> Double {
    guard width == other.width, height == other.height else { return 1 }
    var different = 0
    for pixel in (skip * width)..<(width * height) {
      let isSame = (0..<3).allSatisfy {
        abs(Int(bytes[pixel * 4 + $0]) - Int(other.bytes[pixel * 4 + $0])) <= steps
      }
      if !isSame { different += 1 }
    }
    return Double(different) / Double(width * height)
  }
}

func read(_ data: Data?) -> CGImage? {
  guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
  return CGImageSourceCreateImageAtIndex(source, 0, nil)
}

/// What the tool of the system sees.
func reference(_ area: CGRect?, named name: String) -> Pixels? {
  let file = pictures.appending(path: "\(name).png")
  var arguments = ["-x"]
  if let area { arguments += ["-R", "\(area.minX),\(area.minY),\(area.width),\(area.height)"] }
  let tool = try? Process.run(
    URL(filePath: "/usr/sbin/screencapture"), arguments: arguments + [file.path])
  tool?.waitUntilExit()
  return Pixels(read(try? Data(contentsOf: file)))
}

func copied(named name: String) -> Pixels? {
  let data = NSPasteboard.general.data(forType: .png)
  try? data?.write(to: pictures.appending(path: "\(name).png"))
  return Pixels(read(data))
}

func center(_ frame: CGRect) -> CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

func closePreviews() {
  while let preview = previews().first {
    mouse(.mouseMoved, CGPoint(x: preview.frame.midX, y: preview.frame.minY + 20))
    mouse(.mouseMoved, CGPoint(x: preview.frame.midX + 2, y: preview.frame.minY + 22))
    wait(0.2)
    press(kVK_ANSI_W, .maskCommand)
    guard waitFor(3, { !previews().contains { $0.id == preview.id } }) != nil else { return }
  }
}

func copyPreview() {
  guard let preview = previews().first else { return }
  mouse(.mouseMoved, CGPoint(x: preview.frame.midX, y: preview.frame.maxY - 8))
  mouse(.mouseMoved, CGPoint(x: preview.frame.midX + 2, y: preview.frame.maxY - 10))
  wait(0.2)
  press(kVK_ANSI_C, .maskCommand)
}

// MARK: What assistive technology finds in the application

func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
  var value: AnyObject?
  AXUIElementCopyAttributeValue(element, name as CFString, &value)
  return value
}

func labels(_ element: AXUIElement) -> [String] {
  [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute].compactMap {
    attribute(element, $0) as? String
  }
}

func elements(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
  guard depth < 20 else { return [] }
  let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
  return [element] + children.flatMap { elements($0, depth: depth + 1) }
}

func settingsElements() -> [AXUIElement] {
  guard
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
  else { return [] }
  let windows = attribute(
    AXUIElementCreateApplication(running.processIdentifier), kAXWindowsAttribute)
  return (windows as? [AXUIElement] ?? []).flatMap { elements($0) }
}

func pressControl(_ label: String) -> Bool {
  guard let control = settingsElements().first(where: { labels($0).contains(label) }) else {
    return false
  }
  return AXUIElementPerformAction(control, kAXPressAction as CFString) == .success
}

func storedShortcuts() -> String {
  let data = UserDefaults(suiteName: identifier)?.data(forKey: "shortcuts") ?? Data()
  return String(decoding: data, as: UTF8.self)
}

/// The editors, which are the only ordinary windows with a toolbar this wide.
func editors() -> [Shown] { windows().filter { $0.layer == 0 && $0.frame.width >= 900 } }

/// The middle of the picture in an editor.
func canvasCenter(_ editor: CGRect) -> CGPoint {
  CGPoint(x: editor.midX, y: editor.minY + 52 + (editor.height - 52 - 40) / 2)
}

func type(_ code: Int) {
  press(code)
  wait(0.1)
}

/// Marks a picture from the preview, copies it, and opens it again.
func editing(_ area: CGRect) {
  func takeArea() {
    press(areaKeys.code, areaKeys.flags)
    _ = waitFor { !overlays().isEmpty }
    drag(from: area.origin, to: CGPoint(x: area.maxX, y: area.maxY))
    _ = waitFor { !previews().isEmpty }
    guard let preview = previews().first else { return }
    mouse(.mouseMoved, CGPoint(x: preview.frame.midX, y: preview.frame.maxY - 8))
    mouse(.mouseMoved, CGPoint(x: preview.frame.midX + 2, y: preview.frame.maxY - 10))
    wait(0.2)
  }
  let plain = reference(area, named: "edit-expected")
  takeArea()
  wait(1)
  // Command E takes an area here, so the editor has its other key.
  key(kVK_Return, .maskCommand, down: true)
  let opened = waitFor { !editors().isEmpty }
  key(kVK_Return, .maskCommand, down: false)
  check("the editor opens from the preview", opened != nil, "ms: \(opened.map { Int($0) } ?? -1)")
  wait(1)
  guard let editor = editors().first?.frame else { return }
  let middle = canvasCenter(editor)
  func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: middle.x + x, y: middle.y + y) }
  type(kVK_ANSI_A)
  drag(from: place(-90, 50), to: place(-40, 10))
  type(kVK_ANSI_R)
  drag(from: place(-90, -50), to: place(-30, -20))
  type(kVK_ANSI_L)
  drag(from: place(-20, 50), to: place(30, 50))
  type(kVK_ANSI_B)
  drag(from: place(20, -50), to: place(90, -10))
  type(kVK_ANSI_X)
  drag(from: place(20, 0), to: place(90, 35))
  type(kVK_ANSI_T)
  mouse(.leftMouseDown, place(-15, -5))
  mouse(.leftMouseUp, place(-15, -5))
  wait(0.3)
  for code in [kVK_ANSI_O, kVK_ANSI_K] { type(code) }
  wait(0.3)
  _ = reference(nil, named: "editor-text")
  type(kVK_Escape)
  wait(0.3)
  _ = reference(nil, named: "editor-light")
  press(kVK_ANSI_C, .maskCommand)
  check("Command C copies and closes the editor", waitFor { editors().isEmpty } != nil)
  check(
    "the program in use has the keyboard again", waitFor(3) { onMain { NSApp.isActive } } != nil)
  wait(0.5)
  let marked = copied(named: "marked")
  let change = marked.flatMap { marked in plain.map { marked.difference(to: $0) } } ?? 0
  check("the marks are in the copy", change > 0.1 && change < 0.9, "differs \(change)")
  check("no preview comes back after a copy", previews().isEmpty)

  // The same picture from the history, with marks that are still objects.
  if openRecent() {
    check("a capture opens again from Recent", waitFor(5) { !editors().isEmpty } != nil)
    wait(1)
    let names = settingsElements().flatMap { labels($0) }
    check(
      "its marks are objects with names",
      names.contains("Arrow, Red") && names.contains("Rectangle, Red")
        && names.contains("Text, ok, Red"),
      "\(names.filter { $0.contains(", ") })")
    press(kVK_ANSI_A, .maskCommand)
    wait(0.2)
    press(kVK_Delete)
    wait(0.3)
    press(kVK_ANSI_C, .maskCommand)
    _ = waitFor { editors().isEmpty }
    wait(0.3)
    check("without them it is the picture that was taken", copied(named: "unmarked") == plain)
  } else {
    check("a capture opens again from Recent", false, "the menu was not found")
  }

  // The first one counts too, and one that is slow because the worker is busy does not decide alone.
  var times = [opened].compactMap(\.self)
  for _ in 0..<6 {
    takeArea()
    wait(0.5)
    key(kVK_Return, .maskCommand, down: true)
    let time = waitFor { !editors().isEmpty }
    key(kVK_Return, .maskCommand, down: false)
    if let time { times.append(time) }
    wait(0.5)
    type(kVK_Escape)
    _ = waitFor(5) { editors().isEmpty && !previews().isEmpty }
    wait(0.5)
    closePreviews()
  }
  let median = times.sorted().dropFirst(times.count / 2).first ?? .infinity
  check(
    "the editor opens within its budget", times.count == 7 && median < 400,
    "ms: \(times.map { Int($0) })")

  // Dark, and closing without a copy brings the preview back.
  appearance(isDark: true)
  takeArea()
  press(kVK_Return, .maskCommand)
  _ = waitFor { !editors().isEmpty }
  wait(1)
  if let editor = editors().first?.frame {
    let middle = canvasCenter(editor)
    type(kVK_ANSI_O)
    drag(
      from: CGPoint(x: middle.x - 60, y: middle.y - 30),
      to: CGPoint(x: middle.x + 60, y: middle.y + 30))
    wait(0.3)
    _ = reference(nil, named: "editor-dark")
    type(kVK_ANSI_C)
    wait(0.3)
    _ = reference(nil, named: "editor-crop-dark")
    type(kVK_Escape)
    type(kVK_Escape)
    type(kVK_Escape)
  }
  check("Escape closes the editor without a question", waitFor(3) { editors().isEmpty } != nil)
  check("and the preview comes back", waitFor(3) { !previews().isEmpty } != nil)
  wait(0.5)
  _ = reference(nil, named: "preview-marked")
  appearance(isDark: false)
  closePreviews()
}

func appearance(isDark: Bool) {
  let script =
    "tell application \"System Events\" to tell appearance preferences to set dark mode to \(isDark)"
  let tool = try? Process.run(URL(filePath: "/usr/bin/osascript"), arguments: ["-e", script])
  tool?.waitUntilExit()
  wait(1.5)
}

func frame(_ element: AXUIElement) -> CGRect? {
  guard let value = attribute(element, "AXFrame") else { return nil }
  var area = CGRect.zero
  // The cast is to a type of Core Foundation, which cannot be checked.
  return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgRect, &area) ? area : nil
}

func hover(_ element: AXUIElement) {
  guard let area = frame(element) else { return }
  print("     \(labels(element)) at \(area)")
  mouse(.mouseMoved, CGPoint(x: area.midX - 4, y: area.midY))
  mouse(.mouseMoved, center(area))
  wait(0.3)
}

func click(_ element: AXUIElement) {
  guard let area = frame(element) else { return }
  hover(element)
  mouse(.leftMouseDown, center(area))
  mouse(.leftMouseUp, center(area))
}

/// Clicks through the menu in the menu bar to the newest capture.
func openRecent() -> Bool {
  guard
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first
  else { return false }
  let program = AXUIElementCreateApplication(running.processIdentifier)
  guard let bar = attribute(program, "AXExtrasMenuBar"),
    let item =
      (attribute(unsafeDowncast(bar, to: AXUIElement.self), kAXChildrenAttribute) as? [AXUIElement])?
      .first
  else { return false }
  // The first made click on the menu bar is lost, also on the symbols of the system. So that one goes to them.
  let control = CGPoint(x: 842, y: 15)
  mouse(.mouseMoved, control)
  mouse(.leftMouseDown, control)
  wait(0.15)
  mouse(.leftMouseUp, control)
  wait(1)
  press(kVK_Escape)
  wait(0.5)
  hover(item)
  if let area = frame(item) {
    mouse(.leftMouseDown, center(area))
    wait(0.15)
    mouse(.leftMouseUp, center(area))
  }
  wait(1)
  _ = reference(nil, named: "menu-clicked")
  let isOpen = elements(item).contains {
    labels($0).contains("Recent") && (frame($0)?.width ?? 0) > 0
  }
  check("a click on the symbol in the menu bar opens the menu", isOpen)
  if !isOpen {
    // The press only returns when the menu is closed again.
    Thread.detachNewThread { AXUIElementPerformAction(item, kAXPressAction as CFString) }
    wait(1)
  }
  guard let recent = elements(item).first(where: { labels($0).contains("Recent") }) else {
    return false
  }
  hover(recent)
  wait(1)
  _ = reference(nil, named: "menu-bar")
  let captures = elements(recent).filter {
    attribute($0, kAXRoleAttribute) as? String == kAXMenuItemRole
  }
  guard captures.count > 1 else { return false }
  click(captures[1])
  return true
}

let areaKeys = (code: kVK_ANSI_E, flags: CGEventFlags.maskCommand)
let otherKeys: CGEventFlags = [.maskControl, .maskCommand]

func scenario() {
  let area = CGRect(x: 320, y: 300, width: 200, height: 120)
  NSPasteboard.general.clearContents()
  mouse(.mouseMoved, CGPoint(x: 900, y: 300))
  wait(0.5)
  // The capture that made the system ask was never closed before the application was killed.
  let names = (try? FileManager.default.contentsOfDirectory(atPath: historyFolder.path)) ?? []
  let kept = names.filter { UUID(uuidString: $0) != nil }.count
  check(
    "what nobody closed is there again after a start", previews().count == kept,
    "\(previews().count) of \(kept)")
  closePreviews()

  // The first picture of a session is slower, so measure from the second on.
  var times: [Double] = []
  for _ in 0..<10 {
    key(areaKeys.code, areaKeys.flags, down: true)
    guard let time = waitFor(10, { !overlays().isEmpty }) else { break }
    times.append(time)
    key(areaKeys.code, areaKeys.flags, down: false)
    wait(0.2)
    press(kVK_Escape)
    _ = waitFor { overlays().isEmpty }
    wait(0.2)
  }
  check("Command E opens the overlay", times.count == 10, "ms: \(times.map { Int($0) })")
  let median = times.sorted().dropFirst(times.count / 2).first ?? .infinity
  check("within its budget", median < 150, "median \(Int(median.isFinite ? median : -1)) ms")
  check("Escape closes it and leaves nothing", overlays().isEmpty && previews().isEmpty)
  check("the program in use does not get Command E", onMain { Stage.shared.ownShortcut } == 0)
  check(
    "the program in use stays active", onMain { NSApp.isActive && Stage.shared.window.isKeyWindow })

  let expected = reference(area, named: "area-expected")
  press(areaKeys.code, areaKeys.flags)
  _ = waitFor { !overlays().isEmpty }
  wait(0.3)
  drag(from: area.origin, to: CGPoint(x: area.maxX, y: area.maxY), release: false)
  _ = reference(nil, named: "overlay")
  mouse(.leftMouseUp, CGPoint(x: area.maxX, y: area.maxY))
  let appeared = waitFor { previews().count == 1 }
  check("a drag gives a preview", appeared != nil, "ms: \(appeared.map { Int($0) } ?? -1)")
  wait(0.5)
  _ = reference(nil, named: "preview")
  let preview = previews().first?.frame ?? .zero
  let screen = CGDisplayBounds(CGMainDisplayID())
  check(
    "it sits at the lower left", preview.minX < 40 && preview.maxY > screen.height / 2, "\(preview)"
  )
  check("nothing is copied by itself", NSPasteboard.general.data(forType: .png) == nil)
  check(
    "the program in use is still active",
    onMain { NSApp.isActive && Stage.shared.window.isKeyWindow })
  press(kVK_ANSI_X)
  wait(0.3)
  check("typing goes to the program in use", onMain { Stage.shared.text.string } == "x")

  mouse(.mouseMoved, center(preview))
  mouse(.mouseMoved, CGPoint(x: center(preview).x + 2, y: center(preview).y))
  wait(0.3)
  _ = reference(nil, named: "preview-hover")
  copyPreview()
  check("Command C on the preview closes it", waitFor { previews().isEmpty } != nil)
  let result = copied(named: "area")
  let difference = result.flatMap { result in expected.map { result.difference(to: $0) } } ?? 1
  check(
    "the copy equals the screen", difference == 0,
    "\(result?.width ?? 0)x\(result?.height ?? 0) differs \(difference)")
  check("the clipboard has one item", NSPasteboard.general.pasteboardItems?.count == 1)

  editing(area)
  recording()

  // The preview stays out of the next picture.
  press(areaKeys.code, areaKeys.flags)
  _ = waitFor { !overlays().isEmpty }
  drag(from: area.origin, to: CGPoint(x: area.maxX, y: area.maxY))
  _ = waitFor { previews().count == 1 }
  mouse(.mouseMoved, CGPoint(x: 900, y: 300))
  wait(0.5)
  let hidden = previews().first?.frame ?? .zero
  press(kVK_ANSI_3, otherKeys)
  check("a second preview stacks", waitFor { previews().count == 2 } != nil)
  wait(0.5)
  let stacked = previews().map(\.frame).sorted { $0.minY < $1.minY }
  check(
    "previews do not overlap", stacked.count == 2 && stacked[0].maxY <= stacked[1].minY,
    "\(stacked)")
  let bottom = previews().max { $0.frame.minY < $1.frame.minY }
  if let bottom {
    mouse(.mouseMoved, CGPoint(x: bottom.frame.midX, y: bottom.frame.maxY - 8))
    mouse(.mouseMoved, CGPoint(x: bottom.frame.midX + 2, y: bottom.frame.maxY - 10))
    wait(0.2)
    press(kVK_ANSI_C, .maskCommand)
    _ = waitFor { previews().count == 1 }
  }
  let whole = copied(named: "screen")
  closePreviews()
  wait(0.5)
  mouse(.mouseMoved, CGPoint(x: 900, y: 300))
  let clean = reference(nil, named: "screen-expected")
  let menuBar = Int(40 * density)
  let left =
    whole.flatMap { whole in clean.map { whole.difference(to: $0, skippingRows: menuBar) } } ?? 1
  check(
    "a picture of the screen has no preview in it", left < 0.001,
    "differs \(left), preview was at \(hidden)")

  // Space moves the area.
  press(areaKeys.code, areaKeys.flags)
  _ = waitFor { !overlays().isEmpty }
  drag(from: CGPoint(x: 340, y: 320), to: CGPoint(x: 540, y: 440), release: false)
  key(kVK_Space, down: true)
  wait(0.1)
  mouse(.leftMouseDragged, CGPoint(x: 520, y: 420))
  key(kVK_Space, down: false)
  wait(0.1)
  mouse(.leftMouseUp, CGPoint(x: 520, y: 420))
  _ = waitFor { !previews().isEmpty }
  copyPreview()
  _ = waitFor { previews().isEmpty }
  let moved = copied(named: "moved")
  let movedDifference = moved.flatMap { moved in expected.map { moved.difference(to: $0) } } ?? 1
  check("space moves the area", movedDifference == 0, "differs \(movedDifference)")

  // The last area again, without asking.
  press(kVK_ANSI_2, otherKeys)
  check("repeat needs no overlay", waitFor { !previews().isEmpty } != nil && overlays().isEmpty)
  copyPreview()
  _ = waitFor { previews().isEmpty }
  check("repeat takes the same area", copied(named: "repeated") == moved)

  // A window with its shadow, by a click.
  press(kVK_ANSI_5, otherKeys)
  _ = waitFor { !overlays().isEmpty }
  mouse(.mouseMoved, CGPoint(x: 500, y: 350))
  mouse(.mouseMoved, CGPoint(x: 502, y: 350))
  wait(0.2)
  _ = reference(nil, named: "overlay-window")
  mouse(.leftMouseDown, CGPoint(x: 502, y: 350))
  mouse(.leftMouseUp, CGPoint(x: 502, y: 350))
  check("a click takes a window", waitFor { !previews().isEmpty } != nil)
  copyPreview()
  _ = waitFor { previews().isEmpty }
  let window = copied(named: "window")
  let size = onMain { Stage.shared.window.frame.size }
  check(
    "the window has its size and a shadow around it",
    (window?.width ?? 0) > Int(size.width * density)
      && (window?.width ?? 0) < Int((size.width + 240) * density)
      && window?.bytes[3] ?? 255 < 128,
    "\(window?.width ?? 0)x\(window?.height ?? 0) for \(size)")

  // An open menu is in the picture, with its shadow. The system draws a shadow with noise of up to five steps.
  let shadowNoise = 6
  DispatchQueue.main.async {
    MainActor.assumeIsolated {
      let menu = NSMenu()
      for number in 1...5 {
        menu.addItem(NSMenuItem(title: "Choice \(number)", action: nil, keyEquivalent: ""))
      }
      menu.popUp(positioning: nil, at: NSPoint(x: 100, y: 200), in: Stage.shared.window.contentView)
    }
  }
  wait(1)
  let menuArea = CGRect(x: 380, y: 280, width: 200, height: 200)
  // The glass of a menu mirrors what is around it, so a picture of the area alone would be another one.
  let open = reference(nil, named: "menu-expected")?.part(menuArea)
  press(areaKeys.code, areaKeys.flags)
  let opened = waitFor(3) { !overlays().isEmpty }
  check("the shortcut works while a menu is open", opened != nil)
  if opened != nil {
    drag(from: menuArea.origin, to: CGPoint(x: menuArea.maxX, y: menuArea.maxY))
    _ = waitFor { !previews().isEmpty }
    copyPreview()
    _ = waitFor { previews().isEmpty }
    let menu = copied(named: "menu")
    let menuDifference =
      menu.flatMap { menu in open.map { menu.difference(to: $0, steps: shadowNoise) } } ?? 1
    check("an open menu is in the picture", menuDifference < 0.01, "differs \(menuDifference)")
  }
  press(kVK_Escape)
  wait(0.5)

  // The mouse closes, saves and drags out.
  func takeOne() -> CGRect {
    press(kVK_ANSI_2, otherKeys)
    _ = waitFor { !previews().isEmpty }
    wait(0.6)
    return previews().first?.frame ?? .zero
  }
  var card = takeOne()
  drag(from: center(card), to: CGPoint(x: 2, y: center(card).y))
  check("a swipe to the edge closes the preview", waitFor(3) { previews().isEmpty } != nil)

  card = takeOne()
  let shown = reference(menuArea, named: "drop-expected")
  // Below the place where notifications come.
  let target = CGPoint(x: 910, y: CGDisplayBounds(CGMainDisplayID()).height - 180)
  drag(from: center(card), to: target, steps: 40, release: false)
  // A person lets go when the other program shows that it takes the file.
  var step: CGFloat = 0
  let isAccepted = waitFor(8) {
    step += 1
    mouse(
      .leftMouseDragged, CGPoint(x: target.x + step.truncatingRemainder(dividingBy: 8), y: target.y)
    )
    return onMain { Stage.shared.target.isEntered }
  }
  check(
    "another program is offered the file", isAccepted != nil,
    "ms: \(isAccepted.map { Int($0) } ?? -1)")
  wait(0.3)
  _ = reference(nil, named: "dragging")
  mouse(.leftMouseDragged, target)
  wait(0.1)
  mouse(.leftMouseUp, target)
  let isDropped = waitFor(8) { onMain { Stage.shared.target.received != nil } } != nil
  let received = onMain { Stage.shared.target.received }
  check(
    "dragging out gives the file", isDropped && received?.pixels == shown,
    "\(received?.name ?? "nothing arrived")")
  check("the preview closes after the drop", waitFor(3) { previews().isEmpty } != nil)
  closePreviews()

  // Settings open when the application is opened again, and give the keyboard back when they close.
  func settings() -> Shown? { windows().first { $0.layer == 0 && $0.frame.width > 300 } }
  _ = try? Process.run(URL(filePath: "/usr/bin/open"), arguments: ["/Applications/nookshot.app"])
  check("opening it again shows the settings", waitFor { settings() != nil } != nil)
  wait(1.5)
  _ = reference(nil, named: "settings")
  check("the page with the shortcuts opens", pressControl("Shortcuts"))
  wait(1)
  check("a shortcut can be recorded", pressControl("Shortcut for Area"))
  wait(0.5)
  _ = reference(nil, named: "settings-recording")
  press(kVK_ANSI_J, .maskCommand)
  check(
    "the new shortcut is stored", waitFor(5) { storedShortcuts().contains("\"j\"") } != nil,
    storedShortcuts())
  func record(against kind: String, _ condition: () -> Bool) -> Bool {
    let holder = try? Process.run(
      URL(filePath: CommandLine.arguments[0]), arguments: ["hold", kind])
    wait(1.5)
    _ = pressControl("Shortcut for Area")
    wait(0.3)
    key(kVK_Command, .maskCommand, down: true)
    key(kVK_Option, [.maskCommand, .maskAlternate], down: true)
    wait(0.2)
    press(kVK_ANSI_K, [.maskCommand, .maskAlternate])
    key(kVK_Option, .maskCommand, down: false)
    key(kVK_Command, down: false)
    let isRight = waitFor(5, condition) != nil
    holder?.terminate()
    return isRight
  }
  let isNamed = record(against: "exclusive") {
    settingsElements().contains {
      labels($0).contains { $0.contains("used by another application") }
    }
  }
  check("a combination that cannot be had is named", isNamed)
  check("and the old one stays", storedShortcuts().contains("\"j\""))
  _ = reference(nil, named: "settings-taken")
  let isTaken = record(against: "ordinary") { storedShortcuts().contains("\"k\"") }
  check("a combination of another program can be taken over", isTaken, storedShortcuts())
  _ = reference(nil, named: "settings-after")
  press(kVK_ANSI_W, .maskCommand)
  check("Command W closes them", waitFor(3) { settings() == nil } != nil)
  check("the program in use has the keyboard back", waitFor(3) { onMain { NSApp.isActive } } != nil)
  // A choice in the menu is another way to the keyboard than opening the application.
  let isChosen = chooseInMenu("Settings…") && waitFor(5) { settings() != nil } != nil
  check("the settings from the menu have the keyboard", isChosen && waitFor(5, hasKeyboard) != nil)
  _ = reference(nil, named: "settings-from-menu")
  press(kVK_ANSI_W, .maskCommand)
  check(
    "Command W closes them too",
    waitFor(3) { settings() == nil } != nil && waitFor(3) { onMain { NSApp.isActive } } != nil)
  press(kVK_ANSI_K, [.maskCommand, .maskAlternate])
  check("the shortcut works after that", waitFor(5) { !overlays().isEmpty } != nil)
  drag(from: area.origin, to: CGPoint(x: area.maxX, y: area.maxY))
  check("and takes an area", waitFor(5) { !previews().isEmpty } != nil)
  closePreviews()

  check(
    "the program in use never lost the keyboard",
    onMain { NSApp.isActive && Stage.shared.window.isKeyWindow })
  check("the program in use never got Command E", onMain { Stage.shared.ownShortcut } == 0)
}

let application = NSApplication.shared
application.setActivationPolicy(.regular)
application.delegate = Stage.shared
setvbuf(stdout, nil, _IOLBF, 0)
application.run()
