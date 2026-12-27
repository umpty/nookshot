package import AppKit
package import NookshotCore

/// Takes pictures of the screen and hands them on.
@MainActor
package final class Capturer {
  private let screen: any ScreenSource
  private let store: PreferencesStore
  private let overlay: Overlay
  private let captures: Captures
  private var isBusy = false

  package var needsPermission: () -> Void = {}
  package var playSound: () -> Void = {}
  /// Says why there is no picture.
  package var tell: (String, String) -> Void = { _, _ in }
  package var now: () -> Date = { Date() }
  package var frontApplication: () -> String? = {
    NSWorkspace.shared.frontmostApplication?.localizedName
  }

  package init(
    screen: any ScreenSource, store: PreferencesStore, overlay: Overlay, captures: Captures
  ) {
    self.screen = screen
    self.store = store
    self.overlay = overlay
    self.captures = captures
  }

  package func take(_ action: Action) async {
    guard !isBusy else { return }
    guard screen.isAllowed else { return needsPermission() }
    store.permittedBuild = screen.build
    isBusy = true
    let shot: Shot?
    do {
      shot = try await shoot(action, application: frontApplication())
      isBusy = false
    } catch {
      isBusy = false
      return explain(error)
    }
    guard let shot else { return }
    do { try await finish(shot) } catch { explain(error) }
  }

  private func explain(_ error: any Error) {
    let problem = ScreenProblem(error)
    if problem == .notAllowed || !screen.isAllowed { return needsPermission() }
    tell("Nothing was captured", problem.label)
  }

  /// A picture of the screen and the part of it to keep.
  private struct Shot {
    let source: Bitmap
    let crop: CGRect?
    let application: String?
    let display: CGDirectDisplayID
  }

  private func shoot(_ action: Action, application: String?) async throws -> Shot? {
    switch action {
    case .area: try await choose(.area, application: application)
    case .window: try await choose(.window, application: application)
    case .screen: try await shootScreen(application: application)
    case .repeatArea: try await repeatArea(application: application)
    case .record, .recordScreen: nil
    }
  }

  private func choose(_ mode: TargetSelector.Mode, application: String?) async throws -> Shot? {
    let windows = screen.windows()
    let pictures = try await screen.pictures(of: screen.displays.map(\.id))
    switch await overlay.choose(mode, on: pictures, windows: windows, pointer: screen.pointer) {
    case .cancelled, .display: return nil
    case .area(let area):
      guard let source = pictures.first(where: { $0.display.id == area.display }) else {
        return nil
      }
      store.lastArea = area
      return Shot(
        source: source.picture, crop: source.display.pixels(of: area.frame),
        application: application,
        display: area.display)
    case .window(let window):
      let source = pictures.first { $0.display.frame.intersects(window.frame) } ?? pictures.first
      guard let source else { return nil }
      do {
        let picture = try await screen.picture(of: window, shadow: store.current.windowShadow)
        return Shot(
          source: picture, crop: nil, application: window.application, display: source.display.id)
      } catch {
        // The window can be gone by now. The frozen picture still has it.
        let crop = source.display.pixels(of: window.frame.intersection(source.display.frame))
        return Shot(
          source: source.picture, crop: crop, application: window.application,
          display: source.display.id)
      }
    }
  }

  private func shootScreen(application: String?) async throws -> Shot? {
    let pointer = screen.pointer
    guard
      let display = screen.displays.first(where: { $0.frame.contains(pointer) })
        ?? screen.displays.first,
      let picture = try await screen.pictures(of: [display.id]).first
    else { return nil }
    return Shot(source: picture.picture, crop: nil, application: application, display: display.id)
  }

  private func repeatArea(application: String?) async throws -> Shot? {
    guard let area = store.lastArea,
      let display = screen.displays.first(where: { $0.id == area.display }),
      display.frame.contains(area.frame)
    else { return try await choose(.area, application: application) }
    guard let picture = try await screen.pictures(of: [display.id]).first else { return nil }
    return Shot(
      source: picture.picture, crop: display.pixels(of: area.frame), application: application,
      display: display.id)
  }

  private func finish(_ shot: Shot) async throws {
    let picture = try await Self.prepare(
      shot.source, crop: shot.crop, density: store.current.density)
    if store.current.sound { playSound() }
    try await captures.receive(
      Capture(date: now(), application: shot.application, picture: picture), on: shot.display)
  }

  @concurrent
  private static func prepare(_ source: Bitmap, crop: CGRect?, density: Density) async throws
    -> Bitmap
  {
    let part = try crop.map(source.cropped) ?? source
    return try part.standard(density: density)
  }
}
