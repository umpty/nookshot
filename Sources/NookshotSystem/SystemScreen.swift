package import AppKit
package import NookshotCore
package import NookshotInterface
import ScreenCaptureKit

/// What was on the screen at one moment.
private struct Content: @unchecked Sendable {
  // SAFETY: the object is a snapshot that nothing changes after the system made it.
  let snapshot: SCShareableContent

  static func now() async throws -> Content {
    Content(
      snapshot: try await SCShareableContent.excludingDesktopWindows(
        false, onScreenWindowsOnly: true))
  }
}

/// One picture to take.
private struct Order: @unchecked Sendable {
  // SAFETY: made on the main actor, handed over once and not touched there again.
  let filter: SCContentFilter
  let size: CGSize
  let shadow: Bool

  /// A display. The older call leaves out the shadows of windows and menus on some systems.
  func display() async throws -> CGImage {
    guard #available(macOS 26.0, *) else { return try await window() }
    let configuration = SCScreenshotConfiguration()
    configuration.width = Int(size.width)
    configuration.height = Int(size.height)
    configuration.showsCursor = false
    configuration.ignoreShadows = !shadow
    let output = try await SCScreenshotManager.captureScreenshot(
      contentFilter: filter, configuration: configuration)
    guard let image = output.sdrImage else { throw Problem.noPicture }
    return image
  }

  /// A window at the upper left of a picture of `size`, which is not scaled when it is large enough.
  func window() async throws -> CGImage {
    let configuration = SCStreamConfiguration()
    configuration.width = Int(size.width)
    configuration.height = Int(size.height)
    configuration.showsCursor = false
    configuration.captureResolution = .best
    configuration.ignoreShadowsSingleWindow = !shadow
    return try await SCScreenshotManager.captureImage(
      contentFilter: filter, configuration: configuration)
  }
}

private enum Problem: Error {
  case noDisplay
  case noWindow
  case noPicture
}

/// Takes its pictures from the real screen.
@MainActor
package final class SystemScreen: ScreenSource {
  private static let shadowRoom: CGFloat = 240
  private static let mostLookups = 5
  private static let resetTool = URL(filePath: "/usr/bin/tccutil")
  private var content: Task<Content, any Error>?

  package init() {}

  package var isAllowed: Bool { CGPreflightScreenCaptureAccess() }
  package var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

  package var displays: [Display] {
    NSScreen.screens.map {
      Display(id: $0.displayID, frame: ScreenSpace.system($0.frame), scale: $0.backingScaleFactor)
    }
  }

  package func askForAccess() { CGRequestScreenCaptureAccess() }

  package func forgetAccess() async {
    guard let identifier = Bundle.main.bundleIdentifier else { return }
    await withCheckedContinuation { done in
      let process = Process()
      process.executableURL = Self.resetTool
      process.arguments = ["reset", "ScreenCapture", identifier]
      process.terminationHandler = { _ in done.resume() }
      do { try process.run() } catch { done.resume() }
    }
  }

  package func windows() -> [WindowInfo] {
    let list = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    return (list as? [[CFString: Any]] ?? []).compactMap(WindowInfo.init).selectable(own: getpid())
  }

  /// Starts to look up what is on the screen, so that the next picture does not have to wait for it.
  package func ownWindowsChanged() {
    guard isAllowed else { return }
    content = Task { try await Content.now() }
  }

  private func currentContent() async throws -> SCShareableContent {
    if content == nil { ownWindowsChanged() }
    guard let content else { throw Problem.noPicture }
    do {
      return try await content.value.snapshot
    } catch {
      self.content = nil
      throw error
    }
  }

  package func pictures(of displays: [CGDirectDisplayID]) async throws -> [DisplayPicture] {
    let own = NSApplication.ownPanels
    var content = try await currentContent()
    // A panel that was shown a moment ago can be missing in the list, and would then be in the picture.
    for _ in 0..<Self.mostLookups where !content.lists(displays, own) {
      self.content = nil
      content = try await currentContent()
    }
    let known = self.displays.filter { displays.contains($0.id) }
    let orders = try known.map { display -> (Display, Order) in
      guard let source = content.displays.first(where: { $0.displayID == display.id }) else {
        throw Problem.noDisplay
      }
      let floating = content.windows.filter {
        $0.owningApplication?.processID == getpid() && $0.windowLayer != 0
      }
      let filter = SCContentFilter(display: source, excludingWindows: floating)
      filter.includeMenuBar = true
      let size = CGSize(
        width: (display.frame.width * display.scale).rounded(),
        height: (display.frame.height * display.scale).rounded())
      return (display, Order(filter: filter, size: size, shadow: true))
    }
    let running = orders.map { display, order in
      Task {
        DisplayPicture(
          display: display, picture: Bitmap(image: try await order.display(), scale: display.scale))
      }
    }
    var pictures: [DisplayPicture] = []
    for picture in running { pictures.append(try await picture.value) }
    return pictures
  }

  package func picture(of window: WindowInfo, shadow: Bool) async throws -> Bitmap {
    let content = try await Content.now().snapshot
    guard let source = content.windows.first(where: { $0.windowID == window.id }) else {
      throw Problem.noWindow
    }
    let filter = SCContentFilter(desktopIndependentWindow: source)
    let scale = CGFloat(filter.pointPixelScale)
    // A picture without room for the shadow shows the window smaller. What is left over is cut off again.
    let room = shadow ? Self.shadowRoom : 0
    let size = CGSize(
      width: ((filter.contentRect.width + room) * scale).rounded(),
      height: ((filter.contentRect.height + room) * scale).rounded())
    let order = Order(filter: filter, size: size, shadow: shadow)
    let picture = Bitmap(image: try await order.window(), scale: scale)
    return shadow ? try await Self.trim(picture) : picture
  }

  @concurrent
  private static func trim(_ picture: Bitmap) async throws -> Bitmap {
    try picture.trimmed()
  }
}

extension SCShareableContent {
  fileprivate func lists(_ displays: [CGDirectDisplayID], _ panels: Set<CGWindowID>) -> Bool {
    Set(displays).isSubset(of: self.displays.map(\.displayID))
      && panels.isSubset(of: windows.map(\.windowID))
  }
}

extension WindowInfo {
  /// Reads an entry of the window list of the system.
  package init?(_ entry: [CFString: Any]) {
    guard let id = entry[kCGWindowNumber] as? CGWindowID,
      let bounds = entry[kCGWindowBounds] as? [String: Any],
      let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary)
    else { return nil }
    self.init(
      id: id,
      application: entry[kCGWindowOwnerName] as? String ?? "",
      frame: frame,
      layer: entry[kCGWindowLayer] as? Int ?? 0,
      alpha: entry[kCGWindowAlpha] as? Double ?? 1,
      process: entry[kCGWindowOwnerPID] as? Int32 ?? 0
    )
  }
}
