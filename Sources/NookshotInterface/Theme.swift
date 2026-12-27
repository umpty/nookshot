import AppKit

/// Every size, colour and duration of the interface. Nothing else holds a number that is seen.
enum Theme {
  enum Space {
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let wide: CGFloat = 24
    static let bottom: CGFloat = 120
  }

  enum Size {
    static let line: CGFloat = 1
    static let icon: CGFloat = 24
    static let button: CGFloat = 24
    static let buttonWidth: CGFloat = 72
    static let field: CGFloat = 24
    static let fieldWidth: CGFloat = 144
    static let nameWidth: CGFloat = 208
    static let settingsWidth: CGFloat = 480
    static let permissionWidth: CGFloat = 320
    static let swatch: CGFloat = 16
    static let bar: CGFloat = 40
    static let titleBar: CGFloat = 52
    static let handle: CGFloat = 9
    static let focus: CGFloat = 2
    static let editor = CGSize(width: 920, height: 460)
    static let film = CGSize(width: 640, height: 400)
    static let library = CGSize(width: 784, height: 560)
    static let libraryLeast = CGSize(width: 400, height: 300)
    static let strip: CGFloat = 48
    static let grip: CGFloat = 12
    static let filmBar: CGFloat = 112
    static let recordLine: CGFloat = 2
  }

  enum Radius {
    static let small: CGFloat = 6
    static let card: CGFloat = 12
  }

  @MainActor
  enum Face {
    static let label = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
    static let key = NSFont.systemFont(ofSize: 9, weight: .semibold)
    static let figures = NSFont.monospacedDigitSystemFont(
      ofSize: NSFont.smallSystemFontSize, weight: .medium)
  }

  /// Colours that lie on a picture, which can have any colour itself. They are the same in light and dark.
  enum OnPicture {
    static let line = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)
    static let edge = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
    static let shade = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 0.45)
    static let tag = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 0.92)
    static let tagText = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1)
    static let button = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 0.96)
    static let buttonHover = NSColor(srgbRed: 0.84, green: 0.88, blue: 0.96, alpha: 1)
    static let buttonPressed = NSColor(srgbRed: 0.72, green: 0.78, blue: 0.9, alpha: 1)
    static let buttonText = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.13, alpha: 1)
    static let danger = NSColor(srgbRed: 0.72, green: 0.11, blue: 0.11, alpha: 0.96)
    static let off = NSColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 0.6)
    static let record = NSColor(srgbRed: 0.9, green: 0.16, blue: 0.16, alpha: 1)
    static let window = NSColor.controlAccentColor
    static let windowStrength: CGFloat = 0.28
  }

  /// Colours of the card itself.
  enum Card {
    static let background = NSColor.windowBackgroundColor
    static let border = NSColor.separatorColor
  }

  /// Colours of the editor around the picture.
  enum Canvas {
    static let background = NSColor(name: nil) { appearance in
      let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
      return NSColor(white: isDark ? 0.13 : 0.9, alpha: 1)
    }
    static let border = NSColor.separatorColor
    static let handle = NSColor.white
    static let selection = NSColor.controlAccentColor
    static let shade = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 0.6)
  }

  enum Duration {
    static let enter = 0.18
    static let leave = 0.12
    static let confirm = 0.5
    static let notice = 1.6
  }

  enum Layer {
    static let overlay = NSWindow.Level.screenSaver
    static let preview = NSWindow.Level.statusBar
  }

  @MainActor static var reducesMotion: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
}
