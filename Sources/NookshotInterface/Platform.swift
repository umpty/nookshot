package import CoreGraphics
package import Foundation
package import NookshotCore

/// A display and what it showed at one moment.
package struct DisplayPicture: Sendable {
  package let display: Display
  package let picture: Bitmap

  package init(display: Display, picture: Bitmap) {
    self.display = display
    self.picture = picture
  }
}

/// The only way to pictures of the screen.
@MainActor
package protocol ScreenSource: AnyObject {
  /// Whether the system lets this program record the screen. Never asks.
  var isAllowed: Bool { get }
  /// Position of the pointer in points from the upper left of the main display.
  var pointer: CGPoint { get }
  var displays: [Display] { get }
  /// Lets the system ask for the permission.
  func askForAccess()
  /// Forgets a permission that belongs to another build of this program.
  func forgetAccess() async
  /// The windows that can be taken, front to back.
  func windows() -> [WindowInfo]
  /// What the displays with these numbers show, without the previews of this program.
  func pictures(of displays: [CGDirectDisplayID]) async throws -> [DisplayPicture]
  func picture(of window: WindowInfo, shadow: Bool) async throws -> Bitmap
  /// Has to be called when a window of this program appears.
  func ownWindowsChanged()
}

@MainActor
package protocol HotKeys: AnyObject {
  /// Called when a combination may have become free, or a key has moved to another place on the keyboard.
  var changed: () -> Void { get set }
  /// Calls `action` when the keys are pressed in any program, until the registration is released.
  /// Fails when the system or another program does not let go of the keys.
  func register(_ shortcut: Shortcut, action: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistration, ShortcutProblem>
  /// Calls `heard` for the next key that is pressed with `modifiers`, also when another program or the system would get
  /// it. Says why when the combination cannot be had.
  func listen(
    with modifiers: Shortcut.Modifiers,
    heard: @escaping @MainActor (UInt16, ShortcutProblem?) -> Void
  )
    -> HotKeyRegistration
}

/// A hot key that works until it is released.
@MainActor
package final class HotKeyRegistration {
  private var free: (@MainActor () -> Void)?

  package init(release: @escaping @MainActor () -> Void) {
    free = release
  }

  package func release() {
    free?()
    free = nil
  }
}

@MainActor
package protocol Clipboard: AnyObject {
  func write(png: Data) -> Bool
}

@MainActor
package protocol LoginItem: AnyObject {
  var isEnabled: Bool { get }
  func setEnabled(_ enabled: Bool) throws
}
