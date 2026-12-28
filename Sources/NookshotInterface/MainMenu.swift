package import AppKit
package import NookshotCore

/// The menu behind the icon in the menu bar.
@MainActor
package final class MainMenu: NSObject, NSMenuDelegate {
  private static let recentCount = 10

  package let menu = NSMenu()
  private let recent = NSMenu()
  private let store: PreferencesStore
  private let shortcuts: Shortcuts
  private var pictures: [UUID: CGImage] = [:]
  package private(set) var entries: [History.Entry] = []

  package var take: (Action) -> Void = { _ in }
  package var reopen: (History.Entry) -> Void = { _ in }
  package var delete: (History.Entry) -> Void = { _ in }
  package var showAll: () -> Void = {}
  package var closeAll: () -> Void = {}
  /// How many previews there are.
  package var previewCount: () -> Int = { 0 }
  package var showSettings: (SettingsPage) -> Void = { _ in }

  package init(store: PreferencesStore, shortcuts: Shortcuts) {
    self.store = store
    self.shortcuts = shortcuts
    super.init()
    menu.autoenablesItems = false
    menu.delegate = self
    build()
  }

  package func menuNeedsUpdate(_ menu: NSMenu) { if menu === self.menu { build() } }

  package func setRecent(_ entries: [History.Entry]) {
    let complete = entries.filter { !$0.isUnfinished }
    self.entries = Array(complete.prefix(Self.recentCount))
  }

  private func build() {
    menu.removeAllItems()
    for action in Action.allCases {
      if action == .record { menu.addItem(.separator()) }
      let item = item(action.label, #selector(takeItem))
      item.representedObject = action.rawValue
      if let shortcut = store.current.shortcuts[action], let character = shortcut.character {
        item.keyEquivalent = character
        item.keyEquivalentModifierMask = shortcut.modifiers.flags
      }
      if let problem = shortcuts.problems[action] { item.subtitle = problem.label }
      menu.addItem(item)
    }
    menu.addItem(.separator())
    let recentItem = item("Recent", nil)
    recentItem.isEnabled = !entries.isEmpty
    recent.removeAllItems()
    for entry in entries {
      let picture = pictures[entry.id].map { Self.image($0) }
      let item = item(entry.time, #selector(reopenItem))
      item.subtitle = entry.kind
      item.image = picture
      item.representedObject = entry.id
      recent.addItem(item)
      let other = self.item("Delete", #selector(deleteItem))
      other.subtitle = entry.kind
      other.image = picture
      other.representedObject = entry.id
      other.isAlternate = true
      other.keyEquivalentModifierMask = .option
      recent.addItem(other)
    }
    if !entries.isEmpty {
      recent.addItem(.separator())
      recent.addItem(item("All Captures…", #selector(allItem)))
    }
    recentItem.submenu = recent
    menu.addItem(recentItem)
    let closeAll = item("Close All", #selector(closeAllItem))
    closeAll.isEnabled = previewCount() > 0
    menu.addItem(closeAll)
    menu.addItem(.separator())
    let settings = item("Settings…", #selector(settingsItem))
    settings.keyEquivalent = ","
    menu.addItem(settings)
    let quit = item("Quit nookshot", #selector(NSApplication.terminate))
    quit.target = nil
    quit.keyEquivalent = "q"
    menu.addItem(quit)
  }

  /// The small pictures of the entries, which come a moment later.
  package func setPictures(_ pictures: [UUID: CGImage]) { self.pictures = pictures }

  private static func image(_ picture: CGImage) -> NSImage {
    let room = Theme.Shadow.inList
    let size = Theme.Size.recent
    let whole = CGSize(width: size.width + 2 * room, height: size.height + 2 * room)
    return NSImage(size: whole, flipped: true) { area in
      NSGraphicsContext.current?.cgContext.drawCard(
        picture, in: area.insetBy(dx: room, dy: room), radius: Theme.Radius.inner,
        shadow: Theme.Window.cardShadow)
      return true
    }
  }

  private func item(_ title: String, _ action: Selector?) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
    item.target = self
    return item
  }

  @objc private func takeItem(_ sender: NSMenuItem) {
    if let action = (sender.representedObject as? String).flatMap(Action.init) { take(action) }
  }

  @objc private func reopenItem(_ sender: NSMenuItem) {
    if let entry = entries.first(where: { $0.id == sender.representedObject as? UUID }) {
      reopen(entry)
    }
  }

  @objc private func deleteItem(_ sender: NSMenuItem) {
    if let entry = entries.first(where: { $0.id == sender.representedObject as? UUID }) {
      delete(entry)
    }
  }

  @objc private func allItem() { showAll() }

  @objc private func closeAllItem() { closeAll() }

  @objc private func settingsItem() { showSettings(.general) }
}

extension History.Entry {
  /// When it was taken. The day is only named when it is not this one, and the year when it is another.
  package var time: String { time(at: Date(), .current, .current) }

  package func time(at now: Date, _ calendar: Calendar, _ locale: Locale) -> String {
    var style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    let hasHalves = [.oneToTwelve, .zeroToEleven].contains(locale.hourCycle)
    // Of 24 hours each has two figures, so that the times of a list are equally wide.
    let time = date.formatted(
      style.hour(hasHalves ? .defaultDigits(amPM: .abbreviated) : .twoDigits(amPM: .omitted))
        .minute(.twoDigits))
    if calendar.isDate(date, inSameDayAs: now) { return time }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
      calendar.isDate(date, inSameDayAs: yesterday)
    {
      return "Yesterday \(time)"
    }
    style = style.day().month(.abbreviated)
    if !calendar.isDate(date, equalTo: now, toGranularity: .year) { style = style.year() }
    return "\(date.formatted(style)) \(time)"
  }

  /// What it is, and where it is from.
  package var kind: String {
    if isDamaged { return "Not readable" }
    let place = application.map { " from \($0)" } ?? ""
    guard let duration = film?.duration else { return "Screenshot\(place)" }
    return "Recording\(place), \(duration.clock)"
  }
}

/// The menus that give the windows of the application their usual keys. They are never seen.
@MainActor
package enum WindowMenus {
  package static func make() -> NSMenu {
    let menu = NSMenu()
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
    let window = NSMenu(title: "Window")
    window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
    window.addItem(
      withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")
    let application = NSMenu()
    application.addItem(
      withTitle: "Quit nookshot", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    for submenu in [application, edit, window] {
      let item = NSMenuItem()
      item.submenu = submenu
      menu.addItem(item)
    }
    return menu
  }
}

/// The mark of the application in its colours.
@MainActor
enum Logo {
  static func image(side: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: side, height: side), flipped: true) { bounds in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.scaleBy(x: bounds.width / 512, y: bounds.height / 512)
      context.addPath(.round(CGRect(x: 0, y: 0, width: 512, height: 512), 96))
      context.setFillColor(CGColor(srgbRed: 0x4f / 255, green: 0x9d / 255, blue: 1, alpha: 1))
      context.fillPath()
      context.setFillColor(gray: 0x11 / 255, alpha: 1)
      context.setStrokeColor(gray: 0x11 / 255, alpha: 1)
      context.setLineWidth(36)
      context.strokeEllipse(in: CGRect(x: 138, y: 146, width: 100, height: 100))
      context.fillEllipse(in: CGRect(x: 173, y: 181, width: 30, height: 30))
      context.addPath(.round(CGRect(x: 292, y: 176, width: 88, height: 40), 20))
      context.addPath(.round(CGRect(x: 132, y: 304, width: 248, height: 88), 44))
      context.fillPath()
      return true
    }
  }
}

/// The face of the mark for the menu bar. Every edge lies on a whole point, so that it is sharp on every display.
@MainActor
package enum StatusIcon {
  private static let side: CGFloat = 18
  private static let dot: CGFloat = 10

  package static func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      context.setLineWidth(2)
      context.strokeEllipse(in: CGRect(x: 2, y: 3, width: 6, height: 6))
      context.fillEllipse(in: CGRect(x: 4, y: 5, width: 2, height: 2))
      context.addPath(.round(CGRect(x: 11, y: 5, width: 6, height: 2), 1))
      context.addPath(.round(CGRect(x: 2, y: 12, width: 14, height: 4), 2))
      context.fillPath()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "nookshot"
    return image
  }

  /// The red dot while a recording goes on, and beside it a microphone when that is on.
  package static func recordingIcon(hasMicrophone: Bool = false) -> NSImage {
    let width = hasMicrophone ? side + Theme.Space.large : side
    let image = NSImage(size: NSSize(width: width, height: side), flipped: true) { bounds in
      guard let context = NSGraphicsContext.current?.cgContext else { return false }
      let inset = (side - dot) / 2
      context.setFillColor(Theme.OnPicture.record.cgColor)
      context.fillEllipse(in: CGRect(x: inset, y: inset, width: dot, height: dot))
      if hasMicrophone {
        Icon.microphone.draw(
          in: context, CGRect(x: side - 2, y: 0, width: side, height: side), color: .labelColor,
          scale: 0.9)
      }
      return true
    }
    image.accessibilityDescription =
      hasMicrophone ? "Stop recording, microphone is on" : "Stop recording"
    return image
  }
}
