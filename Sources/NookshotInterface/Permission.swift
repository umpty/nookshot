package import AppKit
package import NookshotCore
package import Observation
package import SwiftUI

/// Where the permission to record the screen stands.
@MainActor
@Observable
package final class PermissionModel {
  package enum State: Sendable {
    case missing
    /// The system does not ask a second time.
    case refused
    /// The permission belongs to another build.
    case outdated
    case asked
    case allowed
  }

  package private(set) var state: State
  @ObservationIgnored private let screen: any ScreenSource
  @ObservationIgnored package var reopen: () -> Void = {}

  @ObservationIgnored private let store: PreferencesStore

  package init(screen: any ScreenSource, store: PreferencesStore) {
    self.screen = screen
    self.store = store
    state = .missing
    look()
  }

  /// Finds out where the permission stands now.
  package func look() {
    if screen.isAllowed {
      state = .allowed
    } else if let build = store.permittedBuild {
      state = build == screen.build ? .refused : .outdated
    } else if store.hadPermission {
      state = .outdated
    } else if state != .asked {
      state = store.wasAsked ? .refused : .missing
    }
  }

  package func proceed() async {
    switch state {
    case .outdated:
      await screen.forgetAccess()
      store.permittedBuild = nil
      store.hadPermission = false
      ask()
    case .missing: ask()
    case .refused:
      state = .asked
      screen.openAccessSettings()
    case .asked, .allowed:
      reopen()
    }
  }

  private func ask() {
    state = .asked
    store.wasAsked = true
    screen.askForAccess()
  }

  package func openSettings() { screen.openAccessSettings() }

  package func refresh() {
    if screen.isAllowed { state = .allowed }
  }

  package var title: String {
    switch state {
    case .missing, .refused, .asked: "Screen Recording is off"
    case .outdated: "Allow Screen Recording again"
    case .allowed: "Screen Recording is on"
    }
  }

  package var button: String {
    switch state {
    case .missing, .outdated: "Allow"
    case .refused: "Open Settings"
    case .asked, .allowed: "Reopen"
    }
  }
}

package struct PermissionView: View {
  @State private var model: PermissionModel

  package init(model: PermissionModel) { self.model = model }

  package var body: some View {
    VStack(spacing: Theme.Space.wide) {
      Image(nsImage: Logo.image(side: Theme.Size.mark)).accessibilityHidden(true)
      Text(model.title).font(.system(size: 13, weight: .semibold)).multilineTextAlignment(.center)
      // Side by side, so that the window has one height.
      HStack(spacing: Theme.Space.small) {
        if model.state == .asked {
          Button("Open Settings") { model.openSettings() }
            .buttonStyle(LargeButtonStyle(isMain: false))
        }
        Button(model.button) { Task { await model.proceed() } }
          .buttonStyle(LargeButtonStyle(isMain: true)).keyboardShortcut(.defaultAction)
      }
    }
    .padding(Theme.Space.huge)
    .frame(width: Theme.Size.permissionWidth)
  }
}

/// What can be done in a window. The main one has the accent also while another program is in front.
private struct LargeButtonStyle: ButtonStyle {
  let isMain: Bool
  @Environment(\.colorScheme) private var scheme

  func makeBody(configuration: Configuration) -> some View {
    let isPressed = configuration.isPressed
    let main = Theme.Accent.main(isPressed ? .pressed : .normal, in: scheme == .dark)
    let colors =
      isMain
      ? (main.fill, main.text)
      : (isPressed ? Theme.Window.pressed : Theme.Window.hover, .labelColor)
    configuration.label.font(.system(size: 13, weight: .medium))
      .foregroundStyle(Color(nsColor: colors.1))
      .frame(minWidth: Theme.Size.fieldWidth, minHeight: Theme.Size.mainButton)
      .background(Color(nsColor: colors.0), in: .rect(cornerRadius: Theme.Radius.control))
  }
}

@MainActor
package final class PermissionWindow {
  package let window: NSWindow

  package init(model: PermissionModel) {
    window = NSWindow(
      contentViewController: NSHostingController(rootView: PermissionView(model: model)))
    window.styleMask = [.titled, .closable]
    window.title = "Nookshot"
    window.isReleasedWhenClosed = false
  }

  package var content: NSView { window.contentViewController?.view ?? NSView() }
}
