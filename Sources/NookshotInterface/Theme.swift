package import AppKit

/// Every size, colour and duration of the interface. Nothing else holds a number that is seen.
enum Theme {
  enum Space {
    static let tiny: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let wide: CGFloat = 24
    static let huge: CGFloat = 32
    static let bottom: CGFloat = 120
  }

  /// Widths of lines. The thinnest is one pixel, which `CGContext.pixel` knows.
  enum Line {
    static let icon: CGFloat = 1.5
    static let mark: CGFloat = 1.5
    static let strong: CGFloat = 2
    static let chosen: CGFloat = 3
  }

  enum Size {
    /// Something that says one thing on a picture.
    static let tag: CGFloat = 20
    /// A button or a field.
    static let control: CGFloat = 24
    /// The cell of a tool, and what is seen of it.
    static let tool: CGFloat = 32
    static let toolFace: CGFloat = 28
    /// The square that every symbol is drawn on.
    static let icon: CGFloat = 20
    static let swatch: CGFloat = 16
    static let handle: CGFloat = 10
    static let bar: CGFloat = 40
    static let titleBar: CGFloat = 52
    static let row: CGFloat = 40
    static let rowWithNote: CGFloat = 52
    static let strip: CGFloat = 48
    static let grip: CGFloat = 12
    static let choice = CGSize(width: 48, height: 40)
    static let mainButton: CGFloat = 32

    static let fieldWidth: CGFloat = 128
    static let nameWidth: CGFloat = 208
    static let settingsWidth: CGFloat = 512
    static let permissionWidth: CGFloat = 336
    static let mark: CGFloat = 64
    static let recent = CGSize(width: 64, height: 40)
    static let dragWidth: CGFloat = 176
    static let editor = CGSize(width: 920, height: 460)
    static let film = CGSize(width: 640, height: 400)
    /// Four cards in a row, also beside a scroll bar that is always there.
    static let library = CGSize(width: 800, height: 560)
    /// Around a card in a list, for the ring of one that is chosen.
    static let ringRoom: CGFloat = 6
    static let libraryLeast = CGSize(width: 416, height: 320)
  }

  /// What lies inside of something has its radius less the distance between them.
  enum Radius {
    static let inner: CGFloat = 4
    static let control: CGFloat = 6
    static let card: CGFloat = 12
  }

  @MainActor
  enum Face {
    static let label = NSFont.systemFont(ofSize: 11, weight: .medium)
    static let figures = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    static let key = NSFont.systemFont(ofSize: 9, weight: .semibold)
  }

  /// Colours that lie on a picture, which can have any colour itself. They are the same in light and dark.
  enum OnPicture {
    static let line = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.95)
    static let edge = NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.8)
    static let shade = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 0.45)
    /// Quiets the picture below the buttons.
    static let veil = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 0.24)
    /// The material of everything that says something.
    static let plate = NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 0.94)
    /// The material of a button, which gets darker with every step.
    static let button = NSColor(srgbRed: 0.27, green: 0.27, blue: 0.3, alpha: 0.96)
    static let buttonHover = NSColor(srgbRed: 0.16, green: 0.16, blue: 0.18, alpha: 0.98)
    static let buttonPressed = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.06, alpha: 1)
    static let dangerHover = NSColor(srgbRed: 0.53, green: 0.05, blue: 0.05, alpha: 1)
    static let dangerPressed = NSColor(srgbRed: 0.36, green: 0.03, blue: 0.03, alpha: 1)
    static let text = NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1)
    static let danger = NSColor(srgbRed: 0.76, green: 0.14, blue: 0.13, alpha: 0.98)
    static let record = NSColor(srgbRed: 0.93, green: 0.2, blue: 0.18, alpha: 1)
    /// The inside of the edge of a plate, which is all that is seen of it on black.
    static let rim = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22)
    static let windowStrength: CGFloat = 0.22
  }

  /// What can be acted on, and what is chosen.
  enum Accent {
    static var fill: NSColor { .controlAccentColor }

    /// The accent of the user as the ground of words, and the colour of the words on it.
    static var main: (fill: NSColor, text: NSColor) { main(.normal, in: false) }

    /// Words need more contrast than the system gives them on some of its accents, so a dark accent gets a little darker
    /// and a light one dark words. Every step makes it darker. In a dark window every button gets lighter instead, and so
    /// the same steps are taken the other way.
    static func main(
      _ state: CardButton.State, in darkWindow: Bool, of accent: NSColor = .controlAccentColor
    ) -> (fill: NSColor, text: NSColor) {
      var fill = accent.usingColorSpace(.sRGB) ?? .systemBlue
      let isLight = fill.contrast(to: .white) < 2.9
      while !isLight, fill.contrast(to: .white) < 4.6 {
        fill = fill.blended(withFraction: 0.04, of: .black) ?? .black
      }
      let step = isLight ? 0.08 : darkWindow ? 0.1 : 0.15
      let steps: CGFloat =
        switch state {
        case .normal: darkWindow ? 2 : 0
        case .hovered: 1
        case .pressed: darkWindow ? 0 : 2
        }
      return (
        fill.blended(withFraction: steps * step, of: .black) ?? fill,
        isLight ? NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1) : .white
      )
    }
  }

  /// Colours of the windows, around the picture.
  enum Window {
    static let background = NSColor(name: nil) { NSColor(white: $0.isDark ? 0.13 : 0.9, alpha: 1) }
    static let hover = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.12 : 0.08)
    }
    static let pressed = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.2 : 0.16)
    }
    /// A button that is seen before the pointer is on it takes `hover` and `pressed` one step earlier.
    static let held = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.28 : 0.24)
    }
    /// The edge of a swatch, which has to be seen around white in light and around black in dark.
    static let edge = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: 0.42)
    }
    /// Around a capture in a list, which can have the colour of the window.
    static let cardShadow = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.4 : 0.45)
    }
    /// The ground of rows that belong together.
    static let plate = NSColor(name: nil) {
      NSColor(white: $0.isDark ? 1 : 0, alpha: $0.isDark ? 0.06 : 0.04)
    }
    /// The red of the system is too light for small words.
    static let problem = NSColor(name: nil) {
      $0.isDark
        ? NSColor(srgbRed: 1, green: 0.5, blue: 0.47, alpha: 1)
        : NSColor(srgbRed: 0.76, green: 0.12, blue: 0.1, alpha: 1)
    }
    static let handle = NSColor.white
    static let selection = NSColor.controlAccentColor
    static let shade = NSColor(srgbRed: 0.05, green: 0.05, blue: 0.07, alpha: 0.6)
  }

  /// The shadow of a card: one close to its edge, one far and soft. Below them is a soft light, because on black no
  /// shadow can be seen, and on white no light.
  enum Shadow {
    static let room: CGFloat = 72
    static let light = (gray: 1.0, alpha: 0.27, blur: 6.0, drop: 0.0)
    static let far = (gray: 0.0, alpha: 0.34, blur: 26.0, drop: 8.0)
    static let close = (gray: 0.0, alpha: 0.36, blur: 4.0, drop: 1.0)
    /// How far the shadow of a card in a list reaches.
    static let inList: CGFloat = 3
  }

  enum Duration {
    static let enter = 0.24
    static let leave = 0.16
    static let hover = 0.12
    static let confirm = 0.6
    static let notice = 1.6
  }

  /// One curve for everything that comes, stays or moves, and one for what leaves.
  @MainActor
  enum Curve {
    static let enter = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    static let leave = CAMediaTimingFunction(controlPoints: 0.4, 0, 1, 1)
  }

  enum Layer {
    static let overlay = NSWindow.Level.screenSaver
    static let preview = NSWindow.Level.statusBar
  }

  @MainActor static var reducesMotion: Bool {
    NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
  }
}

extension NSAppearance {
  var isDark: Bool { bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
}

extension NSColor {
  /// How bright the eye finds an opaque colour, from 0 to 1.
  package var luminance: CGFloat {
    guard let color = usingColorSpace(.sRGB) else { return 0 }
    func linear(_ value: CGFloat) -> CGFloat {
      value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(color.redComponent) + 0.7152 * linear(color.greenComponent)
      + 0.0722 * linear(color.blueComponent)
  }

  package func contrast(to other: NSColor) -> CGFloat {
    let (first, second) = (luminance, other.luminance)
    return (max(first, second) + 0.05) / (min(first, second) + 0.05)
  }

  /// What is seen when this colour lies on `ground`.
  package func over(_ ground: NSColor) -> NSColor {
    guard let color = usingColorSpace(.sRGB), let ground = ground.usingColorSpace(.sRGB) else {
      return self
    }
    let alpha = color.alphaComponent
    func mix(_ upper: CGFloat, _ lower: CGFloat) -> CGFloat { upper * alpha + lower * (1 - alpha) }
    return NSColor(
      srgbRed: mix(color.redComponent, ground.redComponent),
      green: mix(color.greenComponent, ground.greenComponent),
      blue: mix(color.blueComponent, ground.blueComponent), alpha: 1)
  }
}

extension CGContext {
  /// The width of one pixel.
  var pixel: CGFloat {
    let size = convertToDeviceSpace(CGSize(width: 1, height: 1))
    return 1 / max(1, abs(size.width))
  }
}
