package import AppKit
package import Observation
package import SwiftUI

/// Where the permission to record the screen stands.
@MainActor
@Observable
package final class PermissionModel {
  package enum State: Sendable {
    case missing
    case outdated
    case asked
    case allowed
  }

  package private(set) var state: State
  @ObservationIgnored private let screen: any ScreenSource
  @ObservationIgnored package var reopen: () -> Void = {}

  package init(screen: any ScreenSource, hadPermission: Bool) {
    self.screen = screen
    state = screen.isAllowed ? .allowed : hadPermission ? .outdated : .missing
  }

  package func proceed() async {
    switch state {
    case .outdated:
      await screen.forgetAccess()
      fallthrough
    case .missing:
      state = .asked
      screen.askForAccess()
    case .asked, .allowed:
      reopen()
    }
  }

  package func refresh() {
    if screen.isAllowed { state = .allowed }
  }

  package var title: String {
    switch state {
    case .missing, .asked: "Screen Recording is off"
    case .outdated: "Screen Recording belongs to an earlier version"
    case .allowed: "Screen Recording is on"
    }
  }

  package var button: String {
    switch state {
    case .missing, .outdated: "Allow"
    case .asked, .allowed: "Reopen"
    }
  }
}

package struct PermissionView: View {
  @State private var model: PermissionModel

  package init(model: PermissionModel) { self.model = model }

  package var body: some View {
    VStack(spacing: Theme.Space.large) {
      Image(
        systemName: model.state == .allowed
          ? "checkmark.circle.fill" : "rectangle.dashed.badge.record"
      )
      .font(.system(size: Theme.Space.wide * 2))
      .foregroundStyle(
        model.state == .allowed ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary)
      )
      .accessibilityHidden(true)
      Text(model.title).font(.headline).multilineTextAlignment(.center)
      Button(model.button) { Task { await model.proceed() } }
        .controlSize(.large).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
    }
    .padding(Theme.Space.wide)
    .frame(width: Theme.Size.permissionWidth)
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

  package func show() {
    if !window.isVisible { window.center() }
    NSApp.activate()
    window.makeKeyAndOrderFront(nil)
  }
}
