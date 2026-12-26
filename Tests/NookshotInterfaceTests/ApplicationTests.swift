import AppKit
import Foundation
import NookshotCore
import NookshotInterface
import Testing

/// The whole application on a made screen. Its windows are remembered instead of shown.
@MainActor
private final class Desk {
  let screen = FakeScreen()
  let hotKeys = FakeHotKeys()
  let clipboard = FakeClipboard()
  let folder: URL
  let application: Application
  private(set) var presented: [NSWindow] = []
  private(set) var reopened = 0
  private let suite = "nookshot-tests-\(UUID().uuidString)"

  init(isAllowed: Bool = true) throws {
    screen.isAllowed = isAllowed
    folder = FileManager.default.temporaryDirectory.appending(path: suite)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    let relay = Relay()
    var around = Surroundings(
      screen: screen, hotKeys: hotKeys, clipboard: clipboard, login: FakeLogin(),
      defaults: try #require(UserDefaults(suiteName: suite)),
      support: folder.appending(path: "Support"),
      caches: folder.appending(path: "Caches"), character: { _ in nil }, reopen: { relay.reopen() })
    around.place = { _ in }
    around.present = { relay.present($0) }
    application = Application(around)
    application.previews.usableArea = { _ in CGRect(x: 0, y: 0, width: 1200, height: 760) }
    relay.present = { [weak self] in self?.presented.append($0) }
    relay.reopen = { [weak self] in self?.reopened += 1 }
  }

  private final class Relay {
    var present: (NSWindow) -> Void = { _ in }
    var reopen: () -> Void = {}
  }

  func press(_ action: Action) throws {
    hotKeys.press(try #require(application.store.current.shortcuts[action]))
  }

  func recentTitles() -> [String] {
    let menu = application.menu
    menu.menuNeedsUpdate(menu.menu)
    return menu.menu.item(withTitle: "Recent")?.submenu?.items.map(\.title) ?? []
  }

  func tearDown() {
    UserDefaults().removePersistentDomain(forName: suite)
    try? FileManager.default.removeItem(at: folder)
  }
}

@MainActor
private func withDesk(isAllowed: Bool = true, _ body: (Desk) async throws -> Void) async throws {
  let desk = try Desk(isAllowed: isAllowed)
  defer { desk.tearDown() }
  await desk.application.start()
  try await body(desk)
}

@MainActor
@Suite struct ApplicationTests {
  @Test func shortcutLeadsToAPictureOnTheClipboard() async throws {
    try await withDesk { desk in
      #expect(desk.presented.isEmpty)
      #expect(desk.application.store.hadPermission)
      try desk.press(.area)
      try await until { desk.application.overlay.isOpen }
      desk.application.overlay.handle(.press(CGPoint(x: 10, y: 10)))
      desk.application.overlay.handle(.drag(CGPoint(x: 60, y: 60)))
      desk.application.overlay.handle(.release(CGPoint(x: 60, y: 60)))
      try await until { desk.application.previews.entries.count == 1 }
      desk.application.previews.entries.first?.card.setHovered(true)
      desk.hotKeys.press(CardAction.copy.shortcut)
      try await until { desk.application.previews.entries.isEmpty }
      #expect(
        try Bitmap.decoded(#require(desk.clipboard.written.first)).pixels
          == CGSize(width: 100, height: 100))
    }
  }

  @Test func recentCapturesFollowTheHistory() async throws {
    try await withDesk { desk in
      try desk.press(.screen)
      try await until { await desk.application.history.entries.count == 1 }
      try await until { desk.application.previews.entries.count == 1 }
      try desk.press(.screen)
      try await until { desk.recentTitles().count == 2 }
      desk.application.store.update { $0.historyLimit = 0 }
      try await until { desk.recentTitles().isEmpty }
    }
  }

  @Test func missingPermissionIsAskedForAtTheStartAndAtACapture() async throws {
    try await withDesk(isAllowed: false) { desk in
      #expect(desk.presented.count == 1)
      try desk.press(.area)
      try await until { desk.presented.count == 2 }
      desk.application.openedAgain()
      #expect(desk.presented.count == 3)
      desk.screen.isAllowed = true
      desk.application.becameActive()
      desk.application.openedAgain()
      #expect(desk.presented.last === desk.application.settings.window)
      #expect(desk.application.isLast(desk.application.settings.window))
    }
  }

  @Test func changeOfDisplaysIsFollowed() async throws {
    try await withDesk { desk in
      let before = desk.screen.lookedUp
      desk.application.displaysChanged()
      #expect(desk.screen.lookedUp == before + 1)
    }
  }
}
