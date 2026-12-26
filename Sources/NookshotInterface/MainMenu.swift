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
    self.entries = Array(entries.prefix(Self.recentCount))
  }

  private func build() {
    menu.removeAllItems()
    for action in Action.allCases {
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
      let time = entry.date.formatted(date: .abbreviated, time: .shortened)
      let item = item(
        [entry.application, time].compactMap(\.self).joined(separator: "  "), #selector(reopenItem))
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

/// The mark in the menu bar: the corner of a screen with a picture in it.
@MainActor
package enum Mark {
  package static func menuBarIcon() -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 2, height: 14), xRadius: 1, yRadius: 1)
        .fill()
      NSBezierPath(roundedRect: NSRect(x: 2, y: 2, width: 14, height: 2), xRadius: 1, yRadius: 1)
        .fill()
      NSBezierPath(roundedRect: NSRect(x: 6, y: 6, width: 8, height: 7), xRadius: 1.5, yRadius: 1.5)
        .fill()
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "Nookshot"
    return image
  }
}
