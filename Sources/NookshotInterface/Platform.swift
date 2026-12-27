package import CoreGraphics
package import CoreMedia
package import Foundation
package import NookshotCore
package import NookshotFilm

/// A display and what it showed at one moment.
package struct DisplayPicture: Sendable {
  package let display: Display
  package let picture: Bitmap

  package init(display: Display, picture: Bitmap) {
    self.display = display
    self.picture = picture
  }
}

/// Why the system gives no picture.
package enum ScreenProblem: Error, Equatable {
  /// The user, or an administrator, does not let this program record the screen.
  case notAllowed
  case displayGone
  case windowGone
  case failed(String)

  package var label: String {
    switch self {
    case .notAllowed: "Screen Recording is off"
    case .displayGone: "The display is gone"
    case .windowGone: "The window is gone"
    case .failed(let reason): reason
    }
  }

  package init(_ error: any Error) {
    self = error as? ScreenProblem ?? .failed(error.localizedDescription)
  }
}

/// The only way to pictures of the screen.
@MainActor
package protocol ScreenSource: AnyObject {
  /// Whether the system lets this program record the screen. Never asks.
  var isAllowed: Bool { get }
  /// What the permission belongs to. Another build has another one.
  var build: String { get }
  /// Position of the pointer in points from the upper left of the main display.
  var pointer: CGPoint { get }
  var displays: [Display] { get }
  /// Lets the system ask for the permission, which it does once.
  func askForAccess()
  /// Opens the page of the system where the permission is switched on.
  func openAccessSettings()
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

/// What is recorded, and in which size.
package struct FilmOrder: Sendable, Equatable {
  package enum Source: Sendable, Equatable {
    /// A part of a display in points from its upper left corner.
    case display(CGDirectDisplayID, part: CGRect)
    case window(CGWindowID)
  }

  package let source: Source
  /// In pixels.
  package let size: CGSize
  package let options: FilmOptions

  package init(source: Source, size: CGSize, options: FilmOptions) {
    self.source = source
    self.size = size
    self.options = options
  }
}

/// The only way to moving pictures and sound.
@MainActor
package protocol FilmCamera: AnyObject {
  /// The clock that the frames and the sound carry.
  var now: CMTime { get }
  /// Whether the system lets this program use the microphone. Nothing when it was never asked. Never asks.
  var isMicrophoneAllowed: Bool? { get }
  func askForMicrophone() async -> Bool
  /// Writes into `writer` until it is stopped. Calls `ended` when it cannot go on.
  func start(
    _ order: FilmOrder, into writer: FilmWriter, ended: @escaping @Sendable (FilmProblem?) -> Void
  ) async throws
  /// Returns when nothing more is written.
  func stop() async
  /// How many bytes are left for a file at this place.
  func freeSpace(at file: URL) -> Int64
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
  func write(file: URL) -> Bool
}

@MainActor
package protocol LoginItem: AnyObject {
  var isEnabled: Bool { get }
  func setEnabled(_ enabled: Bool) throws
  /// Opens the list of macOS.
  func openSettings()
}
