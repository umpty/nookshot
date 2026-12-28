import AVFoundation
import AppKit
import Carbon.HIToolbox
import CoreAudio

// Records with the installed application, and looks into the files that come out.

let recordKeys = (code: kVK_ANSI_6, flags: otherKeys)
let recordScreenKeys = (code: kVK_ANSI_7, flags: otherKeys)
let historyFolder = URL.applicationSupportDirectory.appending(path: "Nookshot/History")
/// Where the program in use shows something that moves.
let filmed = CGRect(x: 320, y: 300, width: 401, height: 240)

/// A square that goes round, so that there is a new picture for each frame.
final class Runner: NSView {
  private var position: CGFloat = 0
  private var timer: Timer?

  func run() {
    timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        self?.position += 3
        self?.needsDisplay = true
      }
    }
  }

  func rest() {
    timer?.invalidate()
    timer = nil
  }

  override func draw(_ dirtyRect: NSRect) {
    NSColor.white.setFill()
    bounds.fill()
    NSColor.systemPurple.setFill()
    let x = position.truncatingRemainder(dividingBy: bounds.width)
    NSRect(x: x, y: 0, width: bounds.height, height: bounds.height).fill()
  }
}

/// A recording as it lies in the history.
struct Recorded {
  let folder: URL
  let size: CGSize
  let duration: Double
  let frames: Int
  let loudness: [Float]
  let asset: AVURLAsset

  static func folders() -> Set<String> {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: historyFolder.path)) ?? []
    return Set(names.filter { file(in: $0) != nil })
  }

  /// The file grows as one kind, and is another when it is complete.
  static func file(in name: String) -> URL? {
    ["recording.mp4", "recording.mov"].map { historyFolder.appending(path: "\(name)/\($0)") }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  init?(_ file: URL) {
    let asset = AVURLAsset(url: file)
    self.asset = asset
    folder = file.deletingLastPathComponent()
    guard let track = asset.tracks(withMediaType: .video).first else { return nil }
    size = track.naturalSize
    duration = asset.duration.seconds
    var count = 0
    Self.read(asset, track, nil) { count += $0.numSamples }
    frames = count
    loudness = asset.tracks(withMediaType: .audio).map { track in
      var loudest: Float = 0
      let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
      ]
      Self.read(asset, track, settings) { sample in
        guard let bytes = try? sample.dataBuffer?.dataBytes() else { return }
        bytes.withUnsafeBytes { raw in
          for value in raw.bindMemory(to: Float.self) { loudest = max(loudest, abs(value)) }
        }
      }
      return loudest
    }
  }

  private static func read(
    _ asset: AVAsset, _ track: AVAssetTrack, _ settings: [String: Any]?,
    _ body: (CMSampleBuffer) -> Void
  ) {
    guard let reader = try? AVAssetReader(asset: asset) else { return }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
    reader.add(output)
    reader.startReading()
    while let sample = output.copyNextSampleBuffer() { body(sample) }
  }

  func picture(at time: Double, named name: String) -> Pixels? {
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let image = try? generator.copyCGImage(
      at: CMTime(seconds: time, preferredTimescale: 600), actualTime: nil)
    if let image {
      let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
      try? data?.write(to: pictures.appending(path: "\(name).png"))
    }
    return Pixels(image)
  }

  var summary: String {
    "\(Int(size.width))x\(Int(size.height)), \(String(format: "%.2f", duration)) s, \(frames) frames, loudness \(loudness)"
  }
}

func outlines(_ area: CGRect) -> [Shown] {
  windows().filter {
    $0.layer == 25 && abs($0.frame.width - area.width) < 8 && $0.frame.minX < area.minX
  }
}

/// The previews, without the line around an area.
func cards() -> [Shown] { previews().filter { $0.frame.minX < 40 && $0.frame.width < 300 } }

func overlayForRecording() {
  mouse(.mouseMoved, CGPoint(x: 900, y: 300))
  press(recordKeys.code, recordKeys.flags)
  _ = waitFor { !overlays().isEmpty }
  wait(0.3)
}

func newest(besides known: Set<String>) -> Recorded? {
  Recorded.folders().subtracting(known).first.flatMap(Recorded.file).flatMap(Recorded.init)
}

func hoverCard() {
  // A card that is still coming in may slide away below a pointer that rests.
  wait(0.6)
  mouse(.mouseMoved, CGPoint(x: 600, y: 600))
  guard let card = cards().first?.frame else { return }
  // A hand comes in many small steps. After a single jump the system sometimes never told the card of the pointer.
  for step in 0..<8 {
    mouse(.mouseMoved, CGPoint(x: card.midX + CGFloat(step), y: card.maxY - 6 - CGFloat(step)))
    wait(0.04)
  }
  wait(0.2)
}

func closeCards() {
  while let card = cards().first {
    hoverCard()
    press(kVK_ANSI_W, .maskCommand)
    guard waitFor(3, { !cards().contains { $0.id == card.id } }) != nil else {
      // Left alone it would count in everything that follows.
      _ = reference(nil, named: "card-not-closed")
      return check("a card closes with its key", false, "\(cards().count) are there")
    }
  }
}

func copiedFile() -> URL? { NSURL(from: .general) as URL? }

func statusItem() -> AXUIElement? {
  guard
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first,
    let bar = attribute(
      AXUIElementCreateApplication(running.processIdentifier), "AXExtrasMenuBar")
  else { return nil }
  return
    (attribute(unsafeDowncast(bar, to: AXUIElement.self), kAXChildrenAttribute)
    as? [AXUIElement])?.first
}

func processorTime() -> Double {
  let pipe = Pipe()
  let tool = Process()
  tool.executableURL = URL(filePath: "/bin/bash")
  tool.arguments = ["-c", "ps -o time= -p $(pgrep -x nookshot)"]
  tool.standardOutput = pipe
  try? tool.run()
  tool.waitUntilExit()
  let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  return text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":").reduce(0) {
    $0 * 60 + (Double($1) ?? 0)
  }
}

func recording() {
  let runner = onMain { () -> Runner in
    let runner = Runner(frame: NSRect(x: 0, y: 200, width: 500, height: 40))
    Stage.shared.window.contentView?.addSubview(runner)
    runner.run()
    return runner
  }
  areaRecording()
  if hasSoundDevice(kAudioHardwarePropertyDefaultOutputDevice),
    hasSoundDevice(kAudioHardwarePropertyDefaultInputDevice)
  {
    soundRecording()
  } else {
    skip("recordings with sound", because: "this Mac has no device that plays and listens")
    recordingWithoutDevice()
  }
  onMain { runner.rest() }
  stillRecording()
  onMain { runner.run() }
  screenRecording()
  windowRecording()
  trimming()
  onMain { runner.rest() }
  fullDisk()
  onMain { runner.run() }
  cutOff()
  takenOver()
  onMain { runner.removeFromSuperview() }
}

func areaRecording() {
  let known = Recorded.folders()
  overlayForRecording()
  _ = reference(nil, named: "record-overlay")
  drag(from: filmed.origin, to: CGPoint(x: filmed.maxX, y: filmed.maxY))
  let started = waitFor { !outlines(filmed).isEmpty }
  check("a drag starts a recording", started != nil, "ms: \(started.map { Int($0) } ?? -1)")
  wait(1)
  let before = reference(filmed, named: "record-expected")
  for step in 0..<20 {
    mouse(.mouseMoved, CGPoint(x: 400 + step * 8, y: 400))
    wait(0.05)
  }
  mouse(.leftMouseDown, CGPoint(x: 560, y: 400))
  wait(0.3)
  mouse(.leftMouseUp, CGPoint(x: 560, y: 400))
  _ = reference(nil, named: "record-running")
  let title = statusItem().map { labels($0) } ?? []
  check("the menu bar shows the time", title.contains { $0.contains("0:0") }, "\(title)")
  check(
    "the program in use is still active",
    onMain { NSApp.isActive && Stage.shared.window.isKeyWindow })
  wait(1)
  press(recordKeys.code, recordKeys.flags)
  let shown = waitFor { !cards().isEmpty }
  check("the same keys stop it", shown != nil, "ms to the preview: \(shown.map { Int($0) } ?? -1)")
  check("nothing stays around the area", outlines(filmed).isEmpty)
  wait(0.5)
  _ = reference(nil, named: "record-preview")
  let film = newest(besides: known)
  let summary = film?.summary ?? "none"
  // The area is an odd number of points wide, which is an odd number of pixels only where a point has one.
  let size = CGSize(
    width: (filmed.width * density / 2).rounded(.down) * 2, height: filmed.height * density)
  check("the size is even", film?.size == size, summary)
  check("the length is right", (film?.duration ?? 0) > 3 && (film?.duration ?? 0) < 7, summary)
  check(
    "it moves", Double(film?.frames ?? 0) > 15 * (film?.duration ?? .infinity), summary)
  let picture = film?.picture(at: 1, named: "record-frame")
  let cropped = before.flatMap { $0.columns(Int(size.width)) }
  let difference = picture.flatMap { picture in
    cropped.map { picture.difference(to: $0, steps: 24) }
  }
  // The square is somewhere else, and colours next to each other share a pixel in every film.
  check(
    "it shows what was there, without the line around it", (difference ?? 1) < 0.25,
    "\(difference ?? 1)")
  let pointer = film?.picture(at: max(0, (film?.duration ?? 0) - 1.2), named: "record-pointer")
  check("a later picture is there too", pointer != nil)

  hoverCard()
  press(kVK_ANSI_C, .maskCommand)
  check("Command C copies the file", waitFor(20) { cards().isEmpty } != nil)
  let copy = copiedFile()
  let result = copy.flatMap(Recorded.init)
  check(
    "it is a movie of the same length",
    copy?.pathExtension == "mp4" && abs((result?.duration ?? 0) - (film?.duration ?? 9)) < 0.1,
    "\(copy?.lastPathComponent ?? "none"), \(result?.summary ?? "none"), \(bytes(copy)) bytes")
}

func bytes(_ file: URL?) -> Int {
  file.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
}

/// Clicks what a person would click when the system asks for the microphone.
func allowMicrophone() {
  func question() -> CGRect? {
    let list =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.lazy.compactMap { entry -> CGRect? in
      guard entry[kCGWindowOwnerName as String] as? String == "UserNotificationCenter",
        let bounds = entry[kCGWindowBounds as String] as? [String: Any]
      else { return nil }
      return CGRect(dictionaryRepresentation: bounds as CFDictionary)
    }.first { $0.width > 200 && $0.height > 150 }
  }
  // It grows when it comes, so its size is only right after a moment.
  guard waitFor(5, { question() != nil }) != nil else { return }
  wait(1.5)
  guard let area = question() else { return }
  _ = reference(nil, named: "record-question")
  // Some systems draw the window of a question larger than what is seen of it, so its button is asked for by name.
  let named = NSRunningApplication.runningApplications(
    withBundleIdentifier: "com.apple.UserNotificationCenter"
  ).first.flatMap { program in
    elements(AXUIElementCreateApplication(program.processIdentifier)).first {
      labels($0).contains("Allow") && attribute($0, kAXRoleAttribute) as? String == kAXButtonRole
    }.flatMap(frame)
  }
  let button =
    named.map(center)
    ?? CGPoint(x: area.minX + area.width * 0.73, y: area.maxY - area.height * 0.12)
  mouse(.mouseMoved, button)
  wait(0.2)
  mouse(.leftMouseDown, button)
  wait(0.1)
  mouse(.leftMouseUp, button)
  check(
    "the system asks once for the microphone", waitFor(5) { question() == nil } != nil,
    "\(area), button \(named.map { "\($0)" } ?? "without a name")")
}

func soundRecording() {
  let known = Recorded.folders()
  overlayForRecording()
  press(kVK_ANSI_S)
  press(kVK_ANSI_M)
  press(kVK_ANSI_C)
  wait(0.3)
  _ = reference(nil, named: "record-overlay-sound")
  drag(from: filmed.origin, to: CGPoint(x: filmed.maxX, y: filmed.maxY))
  allowMicrophone()
  _ = waitFor { !outlines(filmed).isEmpty }
  wait(1)
  let speech = try? Process.run(
    URL(filePath: "/usr/bin/afplay"), arguments: ["/System/Library/Sounds/Submarine.aiff"])
  wait(0.5)
  mouse(.mouseMoved, CGPoint(x: 500, y: 400))
  mouse(.leftMouseDown, CGPoint(x: 500, y: 400))
  wait(0.5)
  _ = reference(nil, named: "record-click")
  mouse(.leftMouseUp, CGPoint(x: 500, y: 400))
  speech?.waitUntilExit()
  let title = statusItem().map { labels($0) } ?? []
  check(
    "the menu bar shows that the microphone is on",
    title.contains { $0.contains("microphone is on") }, "\(title)")
  wait(1)
  press(recordKeys.code, recordKeys.flags)
  _ = waitFor { !cards().isEmpty }
  let film = newest(besides: known)
  check(
    "system sound and microphone have a track each", film?.loudness.count == 2,
    film?.summary ?? "none")
  check("the system sound is heard", (film?.loudness.max() ?? 0) > 0.01, "\(film?.loudness ?? [])")
  _ = film?.picture(at: 1.9, named: "record-click-frame")
  hoverCard()
  press(kVK_ANSI_C, .maskCommand)
  _ = waitFor(20) { cards().isEmpty }
  let result = copiedFile().flatMap(Recorded.init)
  check("the copy has both in one", result?.loudness.count == 1, result?.summary ?? "none")
}

/// Sound and microphone are on, and the Mac has no device for them. That is no reason to lose the picture.
func recordingWithoutDevice() {
  let known = Recorded.folders()
  overlayForRecording()
  press(kVK_ANSI_S)
  press(kVK_ANSI_M)
  wait(0.3)
  drag(from: filmed.origin, to: CGPoint(x: filmed.maxX, y: filmed.maxY))
  allowMicrophone()
  let started = waitFor(5) { !outlines(filmed).isEmpty }
  wait(3)
  _ = reference(nil, named: "record-no-device")
  press(recordKeys.code, recordKeys.flags)
  let shown = waitFor(10) { !cards().isEmpty }
  let film = newest(besides: known)
  check(
    "without a sound device there is still a recording",
    started != nil && shown != nil && (film?.duration ?? 0) > 2, film?.summary ?? "none")
  closeCards()
}

/// Where nothing moves there may be one frame only.
func stillRecording() {
  let known = Recorded.folders()
  let still = CGRect(x: 40, y: 200, width: 200, height: 160)
  overlayForRecording()
  drag(from: still.origin, to: CGPoint(x: still.maxX, y: still.maxY))
  mouse(.mouseMoved, CGPoint(x: 900, y: 500))
  wait(4)
  let title = statusItem().map { labels($0) } ?? []
  check("the microphone is off again", !title.contains { $0.contains("microphone") }, "\(title)")
  press(recordKeys.code, recordKeys.flags)
  check("an area where nothing moves is recorded", waitFor { !cards().isEmpty } != nil)
  let film = newest(besides: known)
  check("for as long as it took", (film?.duration ?? 0) > 3, film?.summary ?? "none")
  closeCards()
}

func footprint() -> Double {
  let pipe = Pipe()
  let tool = Process()
  tool.executableURL = URL(filePath: "/bin/bash")
  tool.arguments = [
    "-c", "footprint $(pgrep -x nookshot) 2> /dev/null | grep -m 1 -o 'Footprint: [0-9]* [KMG]B'",
  ]
  tool.standardOutput = pipe
  try? tool.run()
  tool.waitUntilExit()
  let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  let parts = text.split(separator: " ")
  guard parts.count == 3, let value = Double(parts[1]) else { return .infinity }
  return parts[2].hasPrefix("G") ? value * 1000 : parts[2].hasPrefix("K") ? value / 1000 : value
}

func openFiles() -> Int {
  let pipe = Pipe()
  let tool = Process()
  tool.executableURL = URL(filePath: "/bin/bash")
  tool.arguments = ["-c", "lsof -p $(pgrep -x nookshot) 2> /dev/null | wc -l"]
  tool.standardOutput = pipe
  try? tool.run()
  tool.waitUntilExit()
  let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
  return Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? .max
}

/// Puts 500 captures into the history, which is more than most people ever have.
func fillHistory() {
  // With the usual shortcuts, because the key for Edit on a card is another one when Command E takes an area.
  run(
    """
    pkill -x nookshot; sleep 2
    defaults write \(identifier) historyLimit -int 1000; defaults delete \(identifier) shortcuts
    """)
  _ = reference(nil, named: "history-picture")
  let picture = try? Data(contentsOf: pictures.appending(path: "history-picture.png"))
  for index in 0..<500 {
    let id = UUID().uuidString
    let folder = historyFolder.appending(path: id)
    let date = Date(timeIntervalSinceNow: -Double(index + 1) * 3600).timeIntervalSinceReferenceDate
    let record =
      "{\"version\":1,\"entry\":{\"id\":\"\(id)\",\"date\":\(date),\"application\":\"Notes\",\"isOpen\":false}}"
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? picture?.write(to: folder.appending(path: "picture.png"))
    try? Data(record.utf8).write(to: folder.appending(path: "capture.json"))
  }
  run("open /Applications/nookshot.app; sleep 5")
}

/// Goes through the menu in the menu bar, one name after the other. Says whether all of them were there.
func chooseInMenu(_ names: String...) -> Bool {
  guard let item = statusItem() else { return false }
  // A made click on the menu bar gets lost at times, and a press by assistive technology does not. It only returns
  // when the menu is closed again.
  Thread.detachNewThread { AXUIElementPerformAction(item, kAXPressAction as CFString) }
  var place = item
  for name in names {
    func find() -> AXUIElement? {
      elements(place).first { labels($0).contains(name) && (frame($0)?.width ?? 0) > 0 }
    }
    guard waitFor(5, { find() != nil }) != nil, let next = find() else {
      for _ in names { press(kVK_Escape) }
      return false
    }
    place = next
    if name != names.last { hover(next) }
    wait(0.5)
  }
  click(place)
  return true
}

/// Whether the keyboard went from this program to a window of the application.
func hasKeyboard() -> Bool { onMain { !NSApp.isActive } }

/// Closes the window of the application that is in front, without the keyboard.
func closeInFront() {
  guard
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first,
    let windows = attribute(
      AXUIElementCreateApplication(running.processIdentifier), kAXWindowsAttribute)
      as? [AXUIElement],
    let button = windows.lazy.compactMap({ attribute($0, kAXCloseButtonAttribute) }).first
  else { return }
  AXUIElementPerformAction(
    unsafeDowncast(button, to: AXUIElement.self), kAXPressAction as CFString)
  _ = waitFor(5) { filmWindows().isEmpty }
}

/// Opens the window with all captures through the menu, and closes it. Says what went wrong.
func showLibrary() -> String? {
  guard chooseInMenu("Recent", "All Captures…") else { return "the menu item of all captures" }
  guard waitFor(5, { !filmWindows().isEmpty }) != nil else { return "the window of all captures" }
  guard waitFor(5, hasKeyboard) != nil else {
    _ = reference(nil, named: "captures-without-keyboard")
    let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "nothing"
    // Left open it would count as the editor and the recording of the next round.
    closeInFront()
    return "the keyboard for all captures, which \(front) has"
  }
  wait(1)
  _ = reference(nil, named: "captures")
  for _ in 0..<4 { press(kVK_PageDown) }
  wait(0.5)
  press(kVK_ANSI_W, .maskCommand)
  return waitFor(5) { filmWindows().isEmpty } == nil ? "the end of all captures" : nil
}

/// Opens the window of the newest preview with its key, once it has come in and the pointer has moved onto it.
func openCard() -> Bool {
  guard waitFor(10, { !cards().isEmpty }) != nil else { return false }
  hoverCard()
  press(kVK_ANSI_E, .maskCommand)
  if let time = waitFor(5, { !filmWindows().isEmpty }) {
    print("     a card opened after \(Int(time)) ms")
    return true
  }
  // Whether the card shows its buttons says whether it noticed the pointer.
  _ = reference(nil, named: "card-not-opened")
  print("     a card did not open, \(cards().count) are there")
  let late = waitFor(15) { !filmWindows().isEmpty }
  print("     and \(late.map { "came \(Int($0)) ms later" } ?? "never came")")
  return false
}

/// One round of what people do all day: captures that stack and go, the editor, a recording with its window, all
/// captures. Says what did not open or close.
func useEverything() -> [String] {
  var missing: [String] = []
  for _ in 0..<6 {
    press(kVK_ANSI_3, otherKeys)
    wait(0.6)
  }
  if cards().count < 2 { missing.append("previews") }
  closeCards()
  press(kVK_ANSI_3, otherKeys)
  if !openCard() { missing.append("editor") }
  wait(0.5)
  type(kVK_Escape)
  type(kVK_Escape)
  if waitFor(5, { filmWindows().isEmpty }) == nil { missing.append("end of the editor") }
  wait(0.5)
  closeCards()
  press(recordScreenKeys.code, recordScreenKeys.flags)
  wait(3)
  press(recordScreenKeys.code, recordScreenKeys.flags)
  if !openCard() { missing.append("window of the recording") }
  wait(1)
  type(kVK_Escape)
  if waitFor(5, { filmWindows().isEmpty }) == nil { missing.append("end of the recording") }
  wait(0.5)
  closeCards()
  if let problem = showLibrary() { missing.append(problem) }
  if !cards().isEmpty { missing.append("end of the previews") }
  return missing
}

/// The same things again and again must not add up, and between them there is nothing to do. `minutes` is the least time.
func endurance(minutes: Double) {
  fillHistory()
  let begin = Date()
  var used: [(memory: Double, files: Int)] = []
  var missing: [String] = []
  var idle: [Double] = []
  repeat {
    let round = used.count + 1
    missing += useEverything().map { "\($0) in round \(round)" }
    wait(3)
    let before = processorTime()
    wait(10)
    idle.append(processorTime() - before)
    used.append((footprint(), openFiles()))
    let (memory, files) = used[used.count - 1]
    let time = Int(-begin.timeIntervalSinceNow)
    let rest = String(format: "%.2f", idle[idle.count - 1])
    print(
      "     round \(used.count) at \(time) s: \(Int(memory)) MB, \(files) files,", terminator: " ")
    print("\(processorTime()) s of processor time, \(rest) s of it in 10 idle seconds")
    fflush(stdout)
  } while -begin.timeIntervalSinceNow < minutes * 60 || used.count < 4
  let (first, last) = (used[1], used[used.count - 1])
  check("everything opens and closes in every round", missing.isEmpty, "\(missing)")
  check(
    "the rounds leave no memory behind", last.memory < first.memory + 30,
    "\(first.memory) MB, then \(last.memory) MB")
  check(
    "and no open files", last.files <= first.files + 8, "\(first.files), then \(last.files)")
  let middle = idle.sorted()[idle.count / 2]
  check("between them it is idle", middle < 0.2, String(format: "%.2f s in 10 s", middle))
}

/// It opens at login, and the Finder puts the next version in its place. That one has no permission yet, so this comes
/// last.
func updated() {
  run("open /Applications/nookshot.app; sleep 2")
  /// The switch, not the words beside it.
  func loginSwitch() -> AXUIElement? {
    settingsElements().first {
      labels($0).contains("Open at login")
        && attribute($0, kAXRoleAttribute) as? String != kAXStaticTextRole
    }
  }
  func opensAtLogin() -> Bool? {
    _ = pressControl("General")
    wait(1)
    return (loginSwitch().flatMap { attribute($0, kAXValueAttribute) } as? NSNumber)?.boolValue
  }
  let before = opensAtLogin()
  let isPressed =
    loginSwitch().map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success }
    ?? false
  wait(2)
  check(
    "opening at login can be switched on", before == false && opensAtLogin() == true,
    "\(String(describing: before)), pressed \(isPressed), then \(String(describing: opensAtLogin()))"
  )
  _ = reference(nil, named: "login-on")
  // Another version has another signature, and so another fingerprint.
  run(
    """
    pkill -x nookshot; sleep 2
    rm -rf "$RUNNER_TEMP/next" && mkdir "$RUNNER_TEMP/next"
    ditto /Applications/nookshot.app "$RUNNER_TEMP/next/nookshot.app"
    plutil -replace CFBundleShortVersionString -string 99.0.0 "$RUNNER_TEMP/next/nookshot.app/Contents/Info.plist"
    codesign --force --options runtime --entitlements packaging/entitlements.plist --sign - "$RUNNER_TEMP/next/nookshot.app"
    osascript -e "tell application \\"Finder\\" to duplicate (POSIX file \\"$RUNNER_TEMP/next/nookshot.app\\" as alias) to (path to applications folder) with replacing"
    codesign --verify --strict /Applications/nookshot.app && open /Applications/nookshot.app; sleep 4
    """)
  let version = Bundle(path: "/Applications/nookshot.app")?.infoDictionary?[
    "CFBundleShortVersionString"]
  check("the new version is in the place of the old one", version as? String == "99.0.0")
  // The window that asks for the permission again is in front, so the settings come from the menu.
  let isThere = chooseInMenu("Settings…")
  wait(1.5)
  check("it still opens at login", isThere && opensAtLogin() == true, "menu \(isThere)")
  _ = reference(nil, named: "login-after")
}

/// The history is off, and another copy opens in the middle of a recording, as after an update.
func takenOver() {
  run(
    """
    pkill -x nookshot; sleep 2
    defaults write \(identifier) historyLimit -int 0
    open /Applications/nookshot.app; sleep 4
    """)
  press(kVK_ANSI_3, otherKeys)
  _ = waitFor { !cards().isEmpty }
  press(recordScreenKeys.code, recordScreenKeys.flags)
  wait(5)
  run("open -n /Applications/nookshot.app")
  wait(8)
  _ = reference(nil, named: "taken-over")
  check("a second copy brings back the picture and the recording", cards().count == 2)
  let film = newest(besides: [])
  check("the recording is whole", (film?.duration ?? 0) > 3.5, film?.summary ?? "none")
  run("pkill -9 -x nookshot; sleep 1; open /Applications/nookshot.app; sleep 5")
  check("both survive a crash", cards().count == 2)
  // Without a history they would be gone for good.
  func isAsking() -> Bool { settingsElements().contains { labels($0).contains("Cancel") } }
  let isAsked = chooseInMenu("Close All") && waitFor(5, isAsking) != nil
  check("closing them all is asked about", isAsked)
  check("a question from the menu has the keyboard", isAsked && waitFor(5, hasKeyboard) != nil)
  wait(0.5)
  _ = reference(nil, named: "close-all-question")
  press(kVK_Escape)
  wait(1)
  check(
    "Escape keeps them all", !isAsking() && cards().count == 2, "\(cards().count) are there")
  closeCards()
  wait(2)
  let left = (try? FileManager.default.contentsOfDirectory(atPath: historyFolder.path)) ?? []
  check(
    "nothing stays after they are closed", left.filter { !$0.hasPrefix(".") }.isEmpty, "\(left)")
  let cache = URL.cachesDirectory.appending(path: "\(identifier)/Files").path
  let files = (try? FileManager.default.subpathsOfDirectory(atPath: cache)) ?? []
  print("     files that were taken before: \(files.filter { $0.contains(".") }.count)")
  run(
    """
    pkill -x nookshot; sleep 2
    defaults delete \(identifier) historyLimit
    open /Applications/nookshot.app; sleep 4
    """)
}

func screenRecording() {
  let known = Recorded.folders()
  mouse(.mouseMoved, CGPoint(x: 900, y: 300))
  press(recordScreenKeys.code, recordScreenKeys.flags)
  wait(2)
  let before = processorTime()
  wait(10)
  let used = processorTime() - before
  print("     processor for 10 s of the whole screen: \(used) s")
  guard let item = statusItem(), let area = frame(item) else {
    return check("the menu bar has the symbol", false)
  }
  // The first made click on the menu bar is lost, also on the symbols of the system.
  for _ in 0..<3 where cards().isEmpty {
    mouse(.mouseMoved, CGPoint(x: area.midX - 4, y: area.midY))
    mouse(.leftMouseDown, center(area))
    wait(0.15)
    mouse(.leftMouseUp, center(area))
    _ = waitFor(2) { !cards().isEmpty }
  }
  check("a click in the menu bar stops it", !cards().isEmpty)
  if cards().isEmpty {
    _ = reference(nil, named: "record-not-stopped")
    print("     \(labels(item)) at \(area), now \(statusItem().flatMap(frame) ?? .zero)")
    AXUIElementPerformAction(item, kAXPressAction as CFString)
    print(
      "     a press by assistive technology stops it: \(waitFor(3) { !cards().isEmpty } != nil)")
    if cards().isEmpty { press(recordKeys.code, recordKeys.flags) }
    _ = waitFor(3) { !cards().isEmpty }
  }
  wait(0.5)
  let film = newest(besides: known)
  let screen = CGDisplayBounds(CGMainDisplayID())
  check(
    "it is the whole screen", film?.size.width == screen.width * density, film?.summary ?? "none")
  _ = film?.picture(at: 3, named: "record-screen-frame")
  closeCards()
}

func windowRecording() {
  let known = Recorded.folders()
  overlayForRecording()
  let point = CGPoint(x: 502, y: 350)
  mouse(.mouseMoved, point)
  wait(0.2)
  mouse(.leftMouseDown, point)
  mouse(.leftMouseUp, point)
  wait(3)
  press(recordKeys.code, recordKeys.flags)
  check("a click records a window", waitFor { !cards().isEmpty } != nil)
  let film = newest(besides: known)
  let size = onMain { Stage.shared.window.frame.size }
  check(
    "in its size", abs((film?.size.width ?? 0) - size.width * density) < 2 * density,
    "\(film?.summary ?? "none") for \(size)")
  _ = film?.picture(at: 1, named: "record-window-frame")
}

/// The windows with a recording, which have a toolbar and are not as wide as an editor.
func filmWindows() -> [Shown] {
  windows().filter { $0.layer == 0 && $0.frame.width >= 600 && $0.frame.height > 300 }
}

func trimming() {
  guard !cards().isEmpty else { return check("there is a recording to trim", false) }
  hoverCard()
  key(kVK_Return, .maskCommand, down: true)
  let opened = waitFor { !filmWindows().isEmpty }
  key(kVK_Return, .maskCommand, down: false)
  check("a recording opens to trim it", opened != nil, "ms: \(opened.map { Int($0) } ?? -1)")
  wait(1.5)
  _ = reference(nil, named: "trim-light")
  press(kVK_RightArrow, .maskShift)
  wait(0.3)
  press(kVK_ANSI_I)
  wait(0.3)
  press(kVK_Space)
  wait(0.7)
  press(kVK_Space)
  wait(0.3)
  press(kVK_ANSI_O)
  wait(0.5)
  check("GIF can be chosen", pressControl("GIF"))
  wait(0.5)
  _ = reference(nil, named: "trim-gif")
  appearance(isDark: true)
  _ = reference(nil, named: "trim-dark")
  appearance(isDark: false)
  let begin = ContinuousClock.now
  press(kVK_ANSI_C, .maskCommand)
  check("Command C copies and closes", waitFor(60) { filmWindows().isEmpty } != nil)
  let file = copiedFile()
  let source = (file as CFURL?).flatMap { CGImageSourceCreateWithURL($0, nil) }
  let count = source.map(CGImageSourceGetCount) ?? 0
  check(
    "the part is a GIF", file?.pathExtension == "gif" && count > 3 && count < 30,
    "\(count) pictures, \(bytes(file)) bytes after \(ContinuousClock.now - begin)")
  if let file {
    try? FileManager.default.copyItem(at: file, to: pictures.appending(path: "part.gif"))
  }
  check(
    "the program in use has the keyboard again", waitFor(3) { onMain { NSApp.isActive } } != nil)
}

func run(_ command: String) {
  let tool = try? Process.run(URL(filePath: "/bin/bash"), arguments: ["-c", command])
  tool?.waitUntilExit()
}

/// The program is killed in the middle, as in a crash.
func cutOff() {
  let known = Recorded.folders()
  overlayForRecording()
  drag(from: filmed.origin, to: CGPoint(x: filmed.maxX, y: filmed.maxY))
  _ = waitFor { !outlines(filmed).isEmpty }
  wait(10)
  run("pkill -9 -x nookshot")
  wait(1)
  let left = newest(besides: known)?.duration ?? 0
  run("open /Applications/nookshot.app")
  check("a recording that was cut off comes back", waitFor(15) { !cards().isEmpty } != nil)
  wait(1)
  _ = reference(nil, named: "recovered")
  check("up to its last seconds", left > 7, "\(left) of 10 s")
  hoverCard()
  press(kVK_ANSI_C, .maskCommand)
  _ = waitFor(5) { cards().isEmpty }
  _ = reference(nil, named: "recovered-copied")
  let copy = copiedFile().flatMap(Recorded.init)
  check(
    "and can be used", abs((copy?.duration ?? 0) - left) < 0.2,
    "\(copy?.summary ?? "none"), \(copiedFile()?.path ?? "no file"), \(NSPasteboard.general.types ?? [])"
  )
}

/// The history lies on a small disk that gets full in the middle.
func fullDisk() {
  let folder = historyFolder.path
  run(
    """
    pkill -x nookshot; sleep 2
    mv "\(folder)" "\(folder).aside" && mkdir "\(folder)"
    hdiutil create -quiet -size 900m -fs APFS -volname small "$RUNNER_TEMP/small.dmg"
    hdiutil attach -quiet -nobrowse -mountpoint "\(folder)" "$RUNNER_TEMP/small.dmg"
    df -m "\(folder)" | tail -1
    open /Applications/nookshot.app; sleep 4
    """)
  press(recordScreenKeys.code, recordScreenKeys.flags)
  wait(4)
  check("a recording runs on the small disk", cards().isEmpty && !Recorded.folders().isEmpty)
  run(
    "dd if=/dev/zero of=\"\(folder)/filler\" bs=1m count=450 2> /dev/null; df -m \"\(folder)\" | tail -1"
  )
  check("it ends before the disk is full", waitFor(10) { !cards().isEmpty } != nil)
  wait(0.5)
  _ = reference(nil, named: "disk-full")
  let film = newest(besides: [])
  check("and keeps everything", (film?.duration ?? 0) > 3, film?.summary ?? "none")
  closeCards()
  run(
    """
    pkill -x nookshot; sleep 2
    hdiutil detach -quiet -force "\(folder)"; rmdir "\(folder)"
    mv "\(folder).aside" "\(folder)"
    open /Applications/nookshot.app; sleep 4
    """)
}
