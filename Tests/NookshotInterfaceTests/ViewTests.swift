import AppKit
import CoreGraphics
import NookshotCore
import NookshotInterface
import SwiftUI
import Testing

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

@MainActor
private func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
  try #require(
    NSEvent.mouseEvent(
      with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil,
      eventNumber: 0, clickCount: 1, pressure: 1))
}

@MainActor
@Suite struct OverlayTests {
  private static let display = Display(
    id: 1, frame: CGRect(x: 0, y: 0, width: 1200, height: 800), scale: 2)
  private static let window = WindowInfo(
    id: 5, application: "Mail", frame: CGRect(x: 96, y: 160, width: 600, height: 480), layer: 0,
    alpha: 1, process: 1)

  private func choose(_ mode: TargetSelector.Mode, _ body: (Overlay, OverlayView) throws -> Void)
    async throws
    -> TargetSelector.Outcome
  {
    let overlay = Overlay(place: { _ in })
    let picture = DisplayPicture(
      display: Self.display, picture: try Pictures.desktop(size: Self.display.frame.size, scale: 2))
    let answer = Task {
      await overlay.choose(
        mode, on: [picture], windows: [Self.window], pointer: CGPoint(x: 300, y: 300))
    }
    try await until { overlay.isOpen }
    try body(overlay, #require(overlay.openViews.first))
    return await answer.value
  }

  @Test func mouseAndKeysReachTheSelector() async throws {
    let outcome = try await choose(.area) { overlay, view in
      view.mouseMoved(with: try mouse(.mouseMoved, 100, 700))
      view.mouseDown(with: try mouse(.leftMouseDown, 100, 700))
      view.mouseDragged(with: try mouse(.leftMouseDragged, 200, 600))
      view.keyDown(with: try key(49, " "))
      view.mouseDragged(with: try mouse(.leftMouseDragged, 210, 590))
      view.keyUp(with: try key(49, " ", up: true))
      view.mouseUp(with: try mouse(.leftMouseUp, 210, 590))
      #expect(!overlay.isOpen)
    }
    #expect(
      outcome == .area(Area(display: 1, frame: CGRect(x: 110, y: 110, width: 100, height: 100))))
  }

  @Test func arrowsAndReturnTakeAnArea() async throws {
    let outcome = try await choose(.area) { _, view in
      view.keyDown(with: try key(36, "\r"))
      view.keyDown(with: try key(124, "", .shift))
      view.keyDown(with: try key(125, "", .shift))
      view.keyDown(with: try key(123))
      view.keyDown(with: try key(126))
      view.keyDown(with: try key(0, "a"))
      view.keyDown(with: try key(76, "\r"))
    }
    #expect(
      outcome == .area(Area(display: 1, frame: CGRect(x: 300, y: 300, width: 4.5, height: 4.5))))
  }

  @Test func escapeAndRightClickCancel() async throws {
    #expect(try await choose(.area) { _, view in view.keyDown(with: try key(53)) } == .cancelled)
    #expect(
      try await choose(.area) { _, view in
        view.rightMouseDown(with: try mouse(.rightMouseDown, 5, 5))
      } == .cancelled)
  }

  @Test func panelNeverBecomesTheMainWindowAndOtherKeysDoNotBeep() async throws {
    _ = try await choose(.area) { overlay, view in
      #expect(view.performKeyEquivalent(with: try key(12, "q", .command)))
      let panel = try #require(view.host as? NSPanel)
      #expect(
        panel.canBecomeKey && !panel.canBecomeMain && panel.styleMask.contains(.nonactivatingPanel))
      #expect(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
      overlay.handle(.cancel)
    }
  }

  @Test func overlayIsDrawn() async throws {
    _ = try await choose(.area) { overlay, view in
      overlay.handle(.move(CGPoint(x: 500, y: 320)))
      let aiming = try Pictures.draw(view, named: "overlay-aiming")
      overlay.handle(.press(CGPoint(x: 240, y: 200)))
      overlay.handle(.drag(CGPoint(x: 760, y: 520)))
      let selecting = try Pictures.draw(view, named: "overlay-selecting")
      #expect(try aiming.encoded(as: .png) != selecting.encoded(as: .png))
      overlay.handle(.cancel)
    }
    _ = try await choose(.window) { overlay, view in
      try Pictures.draw(view, named: "overlay-window")
      overlay.handle(.move(CGPoint(x: 1190, y: 790)))
      try Pictures.draw(view, named: "overlay-window-none")
      overlay.handle(.cancel)
    }
  }

  @Test func spacesAreConvertedBothWays() {
    let frame = CGRect(x: 10, y: 20, width: 100, height: 50)
    let turned = ScreenSpace.appKit(frame, mainHeight: 800)
    #expect(turned == CGRect(x: 10, y: 730, width: 100, height: 50))
    #expect(ScreenSpace.system(turned, mainHeight: 800) == frame)
  }
}

@MainActor
@Suite struct PreviewTests {
  @Test func previewsStackAndTheOldestWaits() async throws {
    try await withBench { bench in
      for _ in 0..<6 { await bench.capturer.take(.screen) }
      let height = PreviewSize.medium.card.height
      #expect(bench.previews.entries.count == 6)
      #expect(
        bench.previews.entries.filter(\.isShown).count == Int((760 - 32 + 12) / (height + 12)))
      bench.store.update { $0.previewSide = .right }
      bench.previews.arrange()
      let newest = try #require(bench.previews.entries.first?.card.host)
      #expect(newest.frame.maxX == 1184)
      #expect(newest.frame.minY == 16)
      #expect(!newest.canBecomeKey)
      #expect(!newest.canHide)
    }
  }

  @Test func keysWorkOnlyWhileThePointerIsOnTheCard() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let card = try #require(bench.previews.entries.first?.card)
      #expect(bench.hotKeys.active.isEmpty)
      card.setHovered(true)
      #expect(Set(bench.hotKeys.active.map(\.shortcut)) == Set(CardAction.allCases.map(\.shortcut)))
      card.setHovered(false)
      #expect(bench.hotKeys.active.isEmpty)
      card.setHovered(true)
      bench.hotKeys.press(CardAction.close.shortcut)
      #expect(bench.previews.entries.isEmpty)
      #expect(bench.hotKeys.active.isEmpty)
    }
  }

  /// A copied card closes a moment later. By then the pointer may be on the next one, which has the keys.
  @Test func closingCardLeavesTheKeysOfAnother() async throws {
    try await withBench { bench in
      for _ in 0..<3 { await bench.capturer.take(.screen) }
      let (newer, older, oldest) = (
        bench.previews.entries[0], bench.previews.entries[1], bench.previews.entries[2]
      )
      older.card.setHovered(true)
      bench.hotKeys.press(CardAction.copy.shortcut)
      newer.card.setHovered(true)
      older.card.setHovered(false)
      #expect(bench.hotKeys.active.count == CardAction.allCases.count)
      try await until { bench.previews.entries.count == 2 }
      #expect(bench.hotKeys.active.count == CardAction.allCases.count)
      bench.hotKeys.press(CardAction.close.shortcut)
      #expect(bench.previews.entries.map(\.id) == [oldest.id])
      #expect(bench.hotKeys.active.isEmpty)
    }
  }

  @Test func keyOfACaptureStaysWithTheCapture() async throws {
    try await withBench { bench in
      bench.store.update { $0.shortcuts[.area] = CardAction.save.shortcut }
      await bench.capturer.take(.screen)
      let card = try #require(bench.previews.entries.first?.card)
      card.setHovered(true)
      #expect(!bench.hotKeys.active.map(\.shortcut).contains(CardAction.save.shortcut))
    }
  }

  @Test func clickOnAButtonCarriesItOut() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let card = try #require(bench.previews.entries.first?.card)
      let top = card.frame.height - 20
      card.mouseMoved(with: try mouse(.mouseMoved, 20, top))
      card.mouseDown(with: try mouse(.leftMouseDown, 20, top))
      card.mouseUp(with: try mouse(.leftMouseUp, 100, 5))
      #expect(bench.previews.entries.count == 1)
      card.mouseDown(with: try mouse(.leftMouseDown, 20, top))
      card.mouseUp(with: try mouse(.leftMouseUp, 20, top))
      #expect(bench.previews.entries.isEmpty)
    }
  }

  private func scroll(_ dx: Int32, _ dy: Int32, phase: Int64) throws -> NSEvent {
    let event = try #require(
      CGEvent(
        scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx,
        wheel3: 0))
    event.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
    event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
    return try #require(NSEvent(cgEvent: event))
  }

  private static let began: Int64 = 1
  private static let changed: Int64 = 2
  private static let ended: Int64 = 4

  @Test func swipeWithTwoFingersClosesAndASwipeBackDoesNot() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let card = try #require(bench.previews.entries.first?.card)
      let panel = try #require(card.host)
      card.scrollWheel(with: try scroll(-30, 0, phase: Self.began))
      card.scrollWheel(with: try scroll(-60, 0, phase: Self.changed))
      #expect(abs(panel.frame.minX + 74) < 0.5)
      card.scrollWheel(with: try scroll(80, 0, phase: Self.changed))
      card.scrollWheel(with: try scroll(0, 0, phase: Self.ended))
      #expect(abs(panel.frame.minX - 16) < 0.5)
      #expect(bench.previews.entries.count == 1)
      card.scrollWheel(with: try scroll(0, 40, phase: Self.began))
      card.scrollWheel(with: try scroll(0, 0, phase: Self.ended))
      #expect(bench.previews.entries.count == 1)
      card.scrollWheel(with: try scroll(-90, 5, phase: Self.began))
      card.scrollWheel(with: try scroll(0, 0, phase: Self.ended))
      #expect(bench.previews.entries.isEmpty)
    }
  }

  /// Has no file and does nothing.
  private final class Nobody: PreviewOwner {
    func act(_ action: CardAction, on id: UUID) {}
    func file(of id: UUID) -> URL? { nil }
    func previewClosed(_ id: UUID) {}
    func fileWasTaken(of id: UUID) {}
  }

  @Test func dragToTheEdgeClosesAndDragWithoutAFileDoesNothing() async throws {
    try await withBench { bench in
      let nobody = Nobody()
      bench.previews.show(
        id: UUID(),
        picture: try Pictures.desktop(size: CGSize(width: 240, height: 160), scale: 2),
        on: 1, owner: nobody)
      let card = try #require(bench.previews.entries.first?.card)
      card.mouseDown(with: try mouse(.leftMouseDown, 100, 20))
      card.mouseDragged(with: try mouse(.leftMouseDragged, 102, 20))
      card.mouseDragged(with: try mouse(.leftMouseDragged, 140, 60))
      card.mouseUp(with: try mouse(.leftMouseUp, 140, 60))
      #expect(bench.previews.entries.count == 1)
      card.mouseDown(with: try mouse(.leftMouseDown, 100, 20))
      card.mouseDragged(with: try mouse(.leftMouseDragged, 90, 20))
      #expect(card.host?.frame.minX == 6)
      card.mouseDragged(with: try mouse(.leftMouseDragged, 30, 20))
      card.mouseUp(with: try mouse(.leftMouseUp, 30, 20))
      #expect(bench.previews.entries.isEmpty)
    }
  }

  @Test func previewClosesOnlyAfterTheFileWasTaken() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let first = try #require(bench.previews.entries.first)
      first.card.ended(with: [])
      #expect(bench.previews.entries.count == 1)
      first.card.ended(with: .copy)
      #expect(bench.previews.entries.isEmpty)
      await bench.capturer.take(.screen)
      try await until { await bench.history.entries.count == 2 }
      bench.previews.entries.first?.card.ended(with: .delete)
      try await until { await bench.history.entries.count == 1 }
    }
  }

  @Test func buttonsArePressedByAssistiveTechnology() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let card = try #require(bench.previews.entries.first?.card)
      let buttons = try #require(card.accessibilityChildren() as? [NSView])
      #expect(
        Set(buttons.compactMap { $0.accessibilityLabel() }) == [
          "Copy", "Edit", "Save", "Close", "Delete",
        ])
      let close = try #require(buttons.first { $0.accessibilityLabel() == "Close" })
      #expect(close.accessibilityPerformPress())
      #expect(bench.previews.entries.isEmpty)
    }
  }
}

@MainActor
@Suite struct ShortcutsTests {
  private let commandE = Shortcut(keyCode: 14, character: "e", modifiers: .command)

  @Test func everyActionGetsItsKeys() async throws {
    try await withBench { bench in
      let shortcuts = Shortcuts(hotKeys: bench.hotKeys, store: bench.store)
      var pressed: [Action] = []
      shortcuts.pressed = { pressed.append($0) }
      shortcuts.start()
      #expect(bench.hotKeys.active.count == Action.allCases.count)
      #expect(shortcuts.set(commandE, for: .area) == nil)
      bench.hotKeys.press(commandE)
      #expect(pressed == [.area])
      shortcuts.pause()
      #expect(bench.hotKeys.active.isEmpty)
      shortcuts.resume()
      #expect(bench.hotKeys.active.count == Action.allCases.count)
      #expect(shortcuts.set(nil, for: .area) == nil)
      #expect(bench.hotKeys.active.count == Action.allCases.count - 1)
    }
  }

  @Test func takenKeysAreNamedAndTheOldOnesStay() async throws {
    try await withBench { bench in
      let shortcuts = Shortcuts(hotKeys: bench.hotKeys, store: bench.store)
      shortcuts.start()
      bench.hotKeys.taken[commandE] = .usedByApplication
      let before = bench.store.current
      #expect(shortcuts.set(commandE, for: .area) == .usedByApplication)
      #expect(bench.store.current == before)
      let window = try #require(before.shortcuts[.window])
      #expect(shortcuts.set(window, for: .area) == .usedHere(.window))
      #expect(bench.hotKeys.active.count == Action.allCases.count)
    }
  }

  @Test func keysWorkAsSoonAsTheOtherProgramQuits() async throws {
    try await withBench { bench in
      bench.store.update { $0.shortcuts[.area] = commandE }
      bench.hotKeys.taken[commandE] = .usedByApplication
      let shortcuts = Shortcuts(hotKeys: bench.hotKeys, store: bench.store)
      shortcuts.start()
      #expect(shortcuts.problems == [.area: .usedByApplication])
      bench.hotKeys.taken = [:]
      bench.hotKeys.changed()
      #expect(shortcuts.problems.isEmpty)
      #expect(bench.hotKeys.active.count == Action.allCases.count)
    }
  }

  @Test func recorderTakesTheNextCombination() throws {
    let recorder = ShortcutRecorder(name: "Area")
    recorder.character = { $0 == 14 ? "e" : nil }
    var recorded: [Shortcut?] = []
    var recording: [Bool] = []
    recorder.recorded = { recorded.append($0) }
    recorder.recording = { recording.append($0) }
    #expect(!recorder.performKeyEquivalent(with: try key(14, "e", .command)))
    recorder.begin()
    #expect(recorder.title == "Type shortcut")
    recorder.keyDown(with: try key(14, "e", .shift))
    #expect(recorded.isEmpty)
    #expect(recorder.performKeyEquivalent(with: try key(14, "e", .command)))
    recorder.begin()
    recorder.keyDown(with: try key(53))
    recorder.begin()
    recorder.keyDown(with: try key(51))
    #expect(recorded == [commandE, nil])
    #expect(recording == [true, false, true, false, true, false])
    recorder.shortcut = commandE
    #expect(recorder.title == "⌘E")
  }

  private func flags(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(
      NSEvent.keyEvent(
        with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
        context: nil,
        characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55))
  }

  @Test func recorderHearsKeysThatAnotherProgramWouldGet() throws {
    let hotKeys = FakeHotKeys()
    let recorder = ShortcutRecorder(name: "Area")
    recorder.character = { _ in "e" }
    recorder.listen = { hotKeys.listen(with: $0, heard: $1) }
    var recorded: [Shortcut?] = []
    var refused: [Shortcut] = []
    recorder.recorded = { recorded.append($0) }
    recorder.refused = { shortcut, _ in refused.append(shortcut) }
    recorder.flagsChanged(with: try flags(.command))
    #expect(hotKeys.listening == nil)
    recorder.begin()
    recorder.flagsChanged(with: try flags(.shift))
    #expect(hotKeys.listening == nil)
    recorder.flagsChanged(with: try flags(.command))
    #expect(hotKeys.listening == .command)
    hotKeys.heard?(14, nil)
    #expect(recorded == [commandE])
    #expect(hotKeys.listening == nil)
    recorder.begin()
    recorder.flagsChanged(with: try flags(.command))
    hotKeys.heard?(14, .usedByApplication)
    #expect(refused == [commandE] && recorded.count == 1)
    recorder.begin()
    recorder.flagsChanged(with: try flags(.command))
    recorder.flagsChanged(with: try flags([]))
    #expect(hotKeys.listening == nil)
  }

  /// Whoever leaves the field must not leave the keys of all programs with it.
  @Test func recorderEndsWhenItsWindowLosesTheKeyboard() throws {
    let hotKeys = FakeHotKeys()
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .titled,
      backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let recorder = ShortcutRecorder(name: "Area")
    recorder.frame = NSRect(x: 10, y: 10, width: 100, height: 24)
    recorder.listen = { hotKeys.listen(with: $0, heard: $1) }
    var recording: [Bool] = []
    recorder.recording = { recording.append($0) }
    window.contentView?.addSubview(recorder)
    func begin() throws {
      recorder.begin()
      recorder.flagsChanged(with: try flags(.command))
      #expect(hotKeys.listening == .command && recording.last == true)
    }
    let center = NotificationCenter.default
    let ends: [() throws -> Void] = [
      { center.post(name: NSWindow.didResignKeyNotification, object: window) },
      { center.post(name: NSWindow.willCloseNotification, object: window) },
      { recorder.endForClick(try mouse(.leftMouseDown, 200, 80)) },
      { recorder.removeFromSuperview() },
    ]
    for end in ends {
      try begin()
      try end()
      #expect(hotKeys.listening == nil && recording.last == false)
    }
  }

  @Test func modifiersSurviveBothWays() {
    let all: Shortcut.Modifiers = [.control, .option, .shift, .command]
    #expect(Shortcut.Modifiers(all.flags) == all)
    #expect(Shortcut.Modifiers(.capsLock).isEmpty)
  }
}

@MainActor
@Suite struct WindowTests {
  private func model(_ bench: Bench, login: FakeLogin = FakeLogin()) -> SettingsModel {
    let shortcuts = Shortcuts(hotKeys: bench.hotKeys, store: bench.store)
    shortcuts.start()
    return SettingsModel(
      store: bench.store, shortcuts: shortcuts, login: login, character: { _ in "e" })
  }

  @Test func settingsAreDrawn() async throws {
    try await withBench { bench in
      bench.hotKeys.taken[Shortcut(keyCode: 14, character: "e", modifiers: .command)] =
        .usedByApplication
      let model = model(bench)
      model.setShortcut(Shortcut(keyCode: 14, character: "e", modifiers: .command), for: .area)
      #expect(model.problem(of: .area) == "⌘E used by another application")
      #expect(model.problem(of: .screen) == nil)
      model.update { $0.format = .jpg }
      #expect(bench.store.current.format == .jpg)
      #expect(model.exampleName.hasSuffix(".jpg"))
      let window = SettingsWindow(model: model)
      #expect(!window.window.isVisible)
      for page in SettingsPage.allCases {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
          let view = window.pageView(page)
          view.setFrameSize(view.fittingSize)
          let suffix = appearance == .aqua ? "light" : "dark"
          try Pictures.draw(
            view, named: "settings-\(page.rawValue)-\(suffix)", appearance: appearance)
        }
      }
    }
  }

  @Test func controlsChangeThePreferences() async throws {
    try await withBench { bench in
      let model = model(bench)
      let copies = model.contains(.copy)
      #expect(!copies.wrappedValue)
      copies.wrappedValue = true
      model.contains(.preview).wrappedValue = false
      #expect(bench.store.current.afterCapture == .copy)
      let side = model.binding(\.previewSide)
      side.wrappedValue = .right
      #expect(side.wrappedValue == .right)
      #expect(bench.store.current.previewSide == .right)
    }
  }

  @Test func firstClickOnACardCounts() async throws {
    try await withBench { bench in
      await bench.capturer.take(.screen)
      let card = try #require(bench.previews.entries.first?.card)
      #expect(card.acceptsFirstMouse(for: nil))
      card.setHovered(true)
      card.mouseExited(with: try mouse(.mouseMoved, 0, 0))
      #expect(bench.hotKeys.active.isEmpty)
      let picture = DisplayPicture(
        display: bench.screen.displays[0],
        picture: try Pictures.desktop(size: CGSize(width: 40, height: 30), scale: 2))
      #expect(
        OverlayView(display: picture.display, picture: picture.picture).acceptsFirstMouse(for: nil))
    }
  }

  @Test func refusedLoginItemIsShown() async throws {
    try await withBench { bench in
      let login = FakeLogin()
      let model = model(bench, login: login)
      model.setOpensAtLogin(true)
      #expect(model.opensAtLogin && login.isEnabled)
      login.refuses = true
      model.setOpensAtLogin(false)
      #expect(model.opensAtLogin)
      #expect(model.loginProblem == "Refused by macOS")
      model.openLoginItems()
      #expect(login.openedSettings == 1)
      try Pictures.draw(
        SettingsWindow(model: model).pageView(.general), named: "settings-login-refused")
      login.refuses = false
      model.setOpensAtLogin(true)
      #expect(model.loginProblem == nil)
    }
  }

  @Test func permissionLeadsFromMissingToAllowed() async throws {
    let screen = FakeScreen()
    screen.isAllowed = false
    let model = PermissionModel(
      screen: screen, store: PreferencesStore(defaults: MemoryStorage()))
    var reopened = 0
    model.reopen = { reopened += 1 }
    #expect(model.state == .missing)
    try Pictures.draw(PermissionWindow(model: model).content, named: "permission-missing")
    await model.proceed()
    #expect(screen.askedForAccess == 1 && screen.forgotAccess == 0 && model.button == "Reopen")
    model.refresh()
    #expect(model.state == .asked)
    screen.isAllowed = true
    model.refresh()
    #expect(model.state == .allowed)
    try Pictures.draw(
      PermissionWindow(model: model).content, named: "permission-allowed", appearance: .darkAqua)
    await model.proceed()
    #expect(reopened == 1)
  }

  @Test func permissionOfAnEarlierVersionIsForgottenFirst() async throws {
    let screen = FakeScreen()
    screen.isAllowed = false
    let store = PreferencesStore(defaults: MemoryStorage())
    store.permittedBuild = "another"
    let model = PermissionModel(screen: screen, store: store)
    #expect(model.state == .outdated)
    try Pictures.draw(PermissionWindow(model: model).content, named: "permission-outdated")
    await model.proceed()
    #expect(screen.forgotAccess == 1 && screen.askedForAccess == 1)
  }

  @Test func refusedPermissionLeadsToTheSystemSettings() async throws {
    let screen = FakeScreen()
    screen.isAllowed = false
    let store = PreferencesStore(defaults: MemoryStorage())
    await PermissionModel(screen: screen, store: store).proceed()
    #expect(screen.askedForAccess == 1 && store.wasAsked)
    // The next start, after the user said no.
    let model = PermissionModel(screen: screen, store: store)
    #expect(model.state == .refused && model.button == "Open Settings")
    await model.proceed()
    #expect(screen.openedSettings == 1 && screen.askedForAccess == 1)
    // Switched off by the user, in the same build.
    store.permittedBuild = "one"
    let later = PermissionModel(screen: screen, store: store)
    #expect(later.state == .refused && later.title == "Screen Recording is off")
    try Pictures.draw(PermissionWindow(model: later).content, named: "permission-refused")
  }

  private func choose(_ item: NSMenuItem?) throws {
    let item = try #require(item)
    #expect(NSApplication.shared.sendAction(try #require(item.action), to: item.target, from: item))
  }

  @Test func menuOffersEverythingAndNamesTakenKeys() async throws {
    try await withBench { bench in
      let area = try #require(bench.store.current.shortcuts[.area])
      bench.hotKeys.taken[area] = .usedByApplication
      let shortcuts = Shortcuts(hotKeys: bench.hotKeys, store: bench.store)
      shortcuts.start()
      let menu = MainMenu(store: bench.store, shortcuts: shortcuts)
      let entry = History.Entry(
        id: UUID(), date: Date(timeIntervalSince1970: 0), application: "Notes")
      menu.setRecent([entry])
      menu.menuNeedsUpdate(menu.menu)
      var taken: [Action] = []
      var reopened: [History.Entry] = []
      var pages: [SettingsPage] = []
      menu.take = { taken.append($0) }
      menu.reopen = { reopened.append($0) }
      menu.showSettings = { pages.append($0) }
      #expect(menu.menu.item(at: 0)?.subtitle == "Used by another application")
      #expect(menu.menu.item(at: 1)?.keyEquivalent == "5")
      for action in Action.allCases { try choose(menu.menu.item(withTitle: action.label)) }
      #expect(taken == Action.allCases)
      let recent = try #require(menu.menu.item(withTitle: "Recent")?.submenu)
      try choose(recent.item(at: 0))
      #expect(reopened == [entry])
      try choose(menu.menu.item(withTitle: "Settings…"))
      #expect(pages == [.general])
      #expect(menu.menu.item(withTitle: "Quit nookshot")?.keyEquivalent == "q")
    }
  }

  @Test func windowsHaveTheirUsualKeys() {
    let items = WindowMenus.make().items.flatMap { $0.submenu?.items ?? [] }
    #expect(items.map(\.keyEquivalent) == ["q", "z", "Z", "x", "c", "v", "a", "w", "m"])
    #expect(items.allSatisfy { $0.action != nil })
  }

  @Test func menuBarIconFollowsTheMenuBar() throws {
    let icon = StatusIcon.menuBarIcon()
    #expect(icon.isTemplate)
    let view = NSImageView(image: icon)
    view.setFrameSize(NSSize(width: 18, height: 18))
    try Pictures.draw(view, named: "menu-bar-icon", padding: 8)
  }
}
