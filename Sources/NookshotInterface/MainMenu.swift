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
  private var entries: [History.Entry] = []

  package var isRecording = false
  package var take: (Action) -> Void = { _ in }
  package var reopen: (History.Entry) -> Void = { _ in }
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
    let complete = entries.filter { $0.film == nil || $0.film?.duration != nil }
    self.entries = Array(complete.prefix(Self.recentCount))
  }

  private func build() {
    menu.removeAllItems()
    for action in Action.allCases {
      if action == .record { menu.addItem(.separator()) }
      if isRecording, action == .recordScreen { continue }
      let stops = isRecording && action.isRecording
      let item = item(stops ? "Stop Recording" : action.label, #selector(takeItem))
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
      let time = entry.date.formatted(date: .abbreviated, time: .shortened)
      let item = item(
        [entry.application, time, entry.film?.duration?.clock].compactMap(\.self)
          .joined(separator: "  "), #selector(reopenItem))
      item.representedObject = entry.id
      recent.addItem(item)
    }
    recentItem.submenu = recent
    menu.addItem(recentItem)
    menu.addItem(.separator())
    let settings = item("Settings…", #selector(settingsItem))
    settings.keyEquivalent = ","
    menu.addItem(settings)
    let quit = item("Quit Nookshot", #selector(NSApplication.terminate))
    quit.target = nil
    quit.keyEquivalent = "q"
    menu.addItem(quit)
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

  @objc private func settingsItem() { showSettings(.general) }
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
      withTitle: "Quit Nookshot", action: #selector(NSApplication.terminate), keyEquivalent: "q")
    for submenu in [application, edit, window] {
      let item = NSMenuItem()
      item.submenu = submenu
      menu.addItem(item)
    }
    return menu
  }
}

/// The face of the logo, for the menu bar.
@MainActor
package enum StatusIcon {
  private static let side: CGFloat = 18
  /// The square of the logo that holds the face.
  private static let face = NSRect(x: 112, y: 116, width: 288, height: 288)

  /// The red dot while a recording goes on.
  package static func recordingIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { bounds in
      Theme.OnPicture.record.setFill()
      NSBezierPath(ovalIn: bounds.insetBy(dx: side / 4, dy: side / 4)).fill()
      return true
    }
    image.accessibilityDescription = "Stop recording"
    return image
  }

  package static func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { bounds in
      let place = NSAffineTransform()
      place.scale(by: bounds.width / face.width)
      place.translateX(by: -face.minX, yBy: -face.minY)
      place.concat()
      NSColor.black.set()
      let eye = NSBezierPath(ovalIn: NSRect(x: 138, y: 146, width: 100, height: 100))
      eye.lineWidth = 36
      eye.stroke()
      NSBezierPath(ovalIn: NSRect(x: 173, y: 181, width: 30, height: 30)).fill()
      NSBezierPath(
        roundedRect: NSRect(x: 292, y: 176, width: 88, height: 40), xRadius: 20, yRadius: 20
      ).fill()
      NSBezierPath(
        roundedRect: NSRect(x: 132, y: 304, width: 248, height: 88), xRadius: 44, yRadius: 44
      ).fill()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Nookshot"
    return image
  }
}
