package import AppKit
package import NookshotInterface
import ServiceManagement

/// Writes to a pasteboard, for the application the general one.
@MainActor
package final class SystemClipboard: Clipboard {
  private let pasteboard: NSPasteboard

  package init(pasteboard: NSPasteboard) { self.pasteboard = pasteboard }

  /// One item in one format, so that a program that keeps a clipboard history sees one picture.
  package func write(png: Data) -> Bool {
    pasteboard.clearContents()
    return pasteboard.setData(png, forType: .png)
  }

  package func write(file: URL) -> Bool {
    pasteboard.clearContents()
    return pasteboard.writeObjects([file as NSURL])
  }
}

@MainActor
package final class SystemLoginItem: LoginItem {
  package init() {}

  package var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

  package func setEnabled(_ enabled: Bool) throws {
    if enabled {
      try SMAppService.mainApp.register()
    } else {
      try SMAppService.mainApp.unregister()
    }
  }

  package func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
