import AppKit
import Foundation
import NookshotCore
import NookshotInterface
import Testing

/// The whole application on a made screen. Its windows are remembered instead of shown.
@MainActor
private final class Desk {
  let screen = FakeScreen()
  let camera = FakeCamera()
  let hotKeys = FakeHotKeys()
  let clipboard = FakeClipboard()
  let folder: URL
  let application: Application
  private(set) var presented: [NSWindow] = []
  private(set) var reopened = 0

  init(
    isAllowed: Bool = true, folder given: URL? = nil, defaults: MemoryStorage = MemoryStorage(),
    _ change: (inout Surroundings) -> Void = { _ in }
  ) throws {
    screen.isAllowed = isAllowed
    folder =
      given
      ?? FileManager.default.temporaryDirectory.appending(path: "nookshot-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let relay = Relay()
    var around = Surroundings(
      screen: screen, camera: camera, hotKeys: hotKeys, clipboard: clipboard, login: FakeLogin(),
      defaults: defaults,
      support: folder.appending(path: "Support"),
      caches: folder.appending(path: "Caches"), character: { _ in nil }, reopen: { relay.reopen() })
    around.place = { _ in }
    around.present = { relay.present($0) }
    change(&around)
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
    return menu.menu.item(withTitle: "Recent")?.submenu?.items.filter {
      !$0.isAlternate && $0.representedObject != nil
    }.map(\.title) ?? []
  }

  func tearDown() {
    try? FileManager.default.removeItem(at: folder)
  }
}

@MainActor
private func withDesk(isAllowed: Bool = true, _ body: (Desk) async throws -> Void) async throws {
  let desk = try Desk(isAllowed: isAllowed)
  defer { desk.tearDown() }
  await desk.application.start()
  await desk.application.recover()
  try await body(desk)
}

@MainActor
@Suite struct ApplicationTests {
  /// The window of the test never comes on the screen and never gets the keyboard.
  @Test func allCapturesAreThereWithoutTheKeyboard() async throws {
    let desk = try Desk()
    defer { desk.tearDown() }
    await desk.application.start()
    try desk.press(.screen)
    try await until { desk.application.library.entries.count == 1 }
    let window = desk.application.library.window
    let scroll = window.contentView?.subviews.lazy.compactMap { $0 as? NSScrollView }.first
    let grid = try #require(scroll?.documentView as? NSCollectionView)
    desk.application.menu.showAll()
    #expect(desk.presented.last === window)
    #expect(grid.numberOfItems(inSection: 0) == 1)
    window.close()
    #expect(grid.numberOfItems(inSection: 0) == 0)
    desk.application.menu.showAll()
    #expect(grid.numberOfItems(inSection: 0) == 1)
    await desk.application.settle()
  }

  @Test func allPreviewsAreClosedAtOnce() async throws {
    var asked: [Int] = []
    var answer = false
    let desk = try Desk {
      $0.askAboutClosing = {
        asked.append($0)
        return answer
      }
    }
    defer { desk.tearDown() }
    await desk.application.start()
    await desk.application.recover()
    func closeAll() -> NSMenuItem? {
      desk.application.menu.menuNeedsUpdate(desk.application.menu.menu)
      return desk.application.menu.menu.item(withTitle: "Close All")
    }
    func press() throws {
      let item = try #require(closeAll())
      let action = try #require(item.action)
      #expect(NSApplication.shared.sendAction(action, to: item.target, from: item))
    }
    #expect(closeAll()?.isEnabled == false)
    for count in 1...4 {
      try desk.press(.screen)
      try await until { desk.application.previews.entries.count == count }
    }
    #expect(closeAll()?.isEnabled == true)
    // With room for all of them nothing is lost, so nothing is asked.
    try press()
    try await until { desk.application.previews.entries.isEmpty }
    await desk.application.settle()
    #expect(asked.isEmpty)
    #expect(await desk.application.history.entries.count == 4)
    desk.application.store.update { $0.historyLimit = 0 }
    try desk.press(.screen)
    try await until { desk.application.previews.entries.count == 1 }
    try press()
    try await until { asked == [1] }
    #expect(desk.application.previews.entries.count == 1)
    answer = true
    try press()
    try await until { desk.application.previews.entries.isEmpty }
  }

  /// Gives a file room on the disk without writing anything, which counts as its size.
  private static func reserve(_ bytes: Int64, in file: URL) throws {
    let handle = try FileHandle(forWritingTo: file)
    defer { try? handle.close() }
    var wish = fstore_t(
      fst_flags: UInt32(F_ALLOCATEALL), fst_posmode: F_PEOFPOSMODE, fst_offset: 0,
      fst_length: bytes, fst_bytesalloc: 0)
    // SAFETY: the call reads and fills the value and keeps nothing.
    try #require(unsafe fcntl(handle.fileDescriptor, F_PREALLOCATE, &wish) == 0)
  }

  /// The limit in GB came with an update. What was there before is only cut when the user says so.
  @Test(arguments: [true, false]) func longHistoryIsOnlyCutWhenWanted(keepsAll: Bool) async throws {
    let defaults = MemoryStorage()
    let folder = FileManager.default.temporaryDirectory.appending(
      path: "nookshot-\(UUID().uuidString)")
    let before = History(
      root: folder.appending(path: "Support/History"), limit: .init(count: 50))
    for index in 0..<3 {
      let id = UUID()
      try await before.add(
        .init(id: id, date: Date(timeIntervalSince1970: Double(index)), application: nil),
        png: Data())
      try Self.reserve(600_000_000, in: before.pictureFile(of: id))
    }
    defaults.set(1, forKey: "historySize")
    var asked: [Int] = []
    var history: History?
    let desk = try Desk(folder: folder, defaults: defaults) {
      $0.askAboutHistory = { size, limit in
        #expect(size > 1.7 && size < 2)
        asked.append(limit)
        // A capture that is taken while the question is open cuts nothing either.
        try? await history?.add(.init(id: UUID(), date: Date(), application: nil), png: Data())
        #expect(await history?.entries.count == 4)
        return keepsAll
      }
    }
    defer { desk.tearDown() }
    history = desk.application.history
    await desk.application.start()
    await desk.application.recover()
    #expect(asked == [1])
    #expect(await desk.application.history.entries.count == (keepsAll ? 4 : 2))
    #expect(desk.application.store.current.historySize == (keepsAll ? 0 : 1))
    await desk.application.recover()
    #expect(asked == [1])
  }

  @Test func shortcutLeadsToAPictureOnTheClipboard() async throws {
    try await withDesk { desk in
      #expect(desk.presented.isEmpty)
      #expect(desk.application.store.permittedBuild == "one")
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
      for entry in desk.application.previews.entries { desk.application.previews.close(entry.id) }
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

  /// The history is off, and the application ends in every way it can: the captures come back.
  @Test func whatWasInAPreviewIsBackAtTheNextStart() async throws {
    try await withDesk { desk in
      desk.application.store.update { $0.historyLimit = 0 }
      try desk.press(.screen)
      try await until { desk.application.previews.entries.count == 1 }
      try desk.press(.recordScreen)
      try await until { desk.camera.isRunning }
      try await desk.camera.film(1)
      await desk.application.recorder.stop()
      try desk.press(.recordScreen)
      try await until { desk.camera.isRunning }
      try await desk.camera.film(4)
      let ids = Set(await desk.application.history.entries.map(\.id))
      #expect(ids.count == 3)

      // Another copy starts while this one still records, as after an update.
      let next = try Desk(folder: desk.folder)
      next.application.store.update { $0.historyLimit = 0 }
      await next.application.start()
      #expect(Set(await desk.application.history.entries.map(\.id)) == ids)
      for id in ids {
        let folder = desk.application.history.folder(of: id).path(percentEncoded: false)
        #expect(FileManager.default.fileExists(atPath: folder))
      }
      await next.application.recover()
      #expect(Set(next.application.previews.entries.map(\.id)) == ids)
      let messages = next.application.previews.entries.compactMap(\.card.messageText)
      #expect(messages.contains("Recovered"))
      await desk.application.settle()
    }
  }

  @Test func endingWaitsForThePictureThatIsWritten() async throws {
    try await withDesk { desk in
      try desk.press(.screen)
      await desk.application.settle()
      let entry = try #require(await desk.application.history.entries.first)
      #expect(try await desk.application.history.picture(of: entry.id).pixels.width == 2400)
      try desk.press(.area)
      try await until { desk.application.overlay.isOpen }
      await desk.application.settle()
      #expect(!desk.application.overlay.isOpen)
    }
  }

  @Test func changeOfDisplaysIsFollowed() async throws {
    try await withDesk { desk in
      let before = desk.screen.lookedUp
      desk.application.displaysChanged()
      #expect(desk.screen.lookedUp == before + 1)
      try desk.press(.area)
      try await until { desk.application.overlay.isOpen }
      desk.application.displaysChanged()
      #expect(!desk.application.overlay.isOpen)
    }
  }
}
