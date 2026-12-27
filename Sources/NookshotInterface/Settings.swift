package import AppKit
package import NookshotCore
import Observation
package import SwiftUI

@MainActor
@Observable
package final class SettingsModel {
  package private(set) var preferences: Preferences
  package private(set) var refusals: [Action: String] = [:]
  package private(set) var opensAtLogin: Bool
  package private(set) var loginProblem: String?
  @ObservationIgnored let shortcuts: Shortcuts
  @ObservationIgnored let character: (UInt16) -> String?
  @ObservationIgnored private let store: PreferencesStore
  @ObservationIgnored private let login: any LoginItem

  package init(
    store: PreferencesStore, shortcuts: Shortcuts, login: any LoginItem,
    character: @escaping (UInt16) -> String?
  ) {
    self.store = store
    self.shortcuts = shortcuts
    self.login = login
    self.character = character
    preferences = store.current
    opensAtLogin = login.isEnabled
  }

  package func update(_ change: (inout Preferences) -> Void) {
    store.update(change)
    preferences = store.current
  }

  package func binding<Value>(_ path: WritableKeyPath<Preferences, Value>) -> Binding<Value> {
    Binding {
      self.preferences[keyPath: path]
    } set: { value in
      self.update { $0[keyPath: path] = value }
    }
  }

  package func contains(_ option: AfterCapture) -> Binding<Bool> {
    Binding {
      self.preferences.afterCapture.contains(option)
    } set: { isOn in
      self.update {
        if isOn { $0.afterCapture.insert(option) } else { $0.afterCapture.remove(option) }
      }
    }
  }

  package func setShortcut(_ shortcut: Shortcut?, for action: Action) {
    if let shortcut, let problem = shortcuts.set(shortcut, for: action) {
      refuse(shortcut, for: action, because: problem)
    } else {
      if shortcut == nil { _ = shortcuts.set(nil, for: action) }
      refusals[action] = nil
    }
    preferences = store.current
  }

  package func refuse(_ shortcut: Shortcut, for action: Action, because problem: ShortcutProblem) {
    refusals[action] =
      "\(shortcut.label) \(problem.label.prefix(1).lowercased() + problem.label.dropFirst())"
  }

  /// Why the shortcut of `action` does not work, or why the one just typed was not taken.
  package func problem(of action: Action) -> String? {
    if let refusal = refusals[action] { return refusal }
    return shortcuts.problems[action]?.label
  }

  package func setOpensAtLogin(_ isOn: Bool) {
    do {
      try login.setEnabled(isOn)
      loginProblem = nil
    } catch {
      loginProblem = "Not allowed by macOS"
    }
    opensAtLogin = login.isEnabled
  }

  package var exampleName: String {
    let facts = NamePattern.Facts(
      date: Date(), application: "Safari", pixels: CGSize(width: 1280, height: 800))
    return "\(NamePattern(preferences.namePattern).name(facts)).\(preferences.format.rawValue)"
  }

  func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.directoryURL = preferences.folder
    guard panel.runModal() == .OK, let folder = panel.url else { return }
    update { $0.folder = folder }
  }
}

package enum SettingsPage: String, CaseIterable, Sendable {
  case general = "General"
  case shortcuts = "Shortcuts"
  case files = "Files"
  case recording = "Recording"

  package var symbol: String {
    switch self {
    case .general: "gearshape"
    case .shortcuts: "command"
    case .files: "folder"
    case .recording: "record.circle"
    }
  }
}

package struct SettingsView: View {
  private let page: SettingsPage
  @State private var model: SettingsModel

  package init(page: SettingsPage, model: SettingsModel) {
    self.page = page
    self.model = model
  }

  package var body: some View {
    Form {
      switch page {
      case .general: general
      case .shortcuts: shortcuts
      case .files: files
      case .recording: recording
      }
    }
    .formStyle(.grouped)
    .scrollDisabled(true)
    .fixedSize(horizontal: false, vertical: true)
    .frame(width: Theme.Size.settingsWidth)
  }

  @ViewBuilder private var general: some View {
    Section("After Capture") {
      Toggle("Show preview", isOn: model.contains(.preview))
      Toggle("Copy", isOn: model.contains(.copy))
      Toggle("Save", isOn: model.contains(.save))
      Toggle("Sound", isOn: model.binding(\.sound))
    }
    Section("Preview") {
      Picker("Side", selection: model.binding(\.previewSide)) {
        Text("Left").tag(PreviewSide.left)
        Text("Right").tag(PreviewSide.right)
      }
      Picker("Size", selection: model.binding(\.previewSize)) {
        Text("Small").tag(PreviewSize.small)
        Text("Medium").tag(PreviewSize.medium)
        Text("Large").tag(PreviewSize.large)
      }
    }
    Section("Application") {
      Toggle(isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin)) {
        Text("Open at login")
        if let problem = model.loginProblem { ProblemText(problem) }
      }
      Picker("History", selection: model.binding(\.historyLimit)) {
        ForEach(historyLimits, id: \.self) { limit in
          Text(limit == 0 ? "Off" : "\(limit) captures").tag(limit)
        }
      }
      if model.preferences.historyLimit > 0 {
        Picker("History size", selection: model.binding(\.historySize)) {
          ForEach(historySizes, id: \.self) { size in
            Text(size == 0 ? "No limit" : "\(size) GB").tag(size)
          }
        }
      }
    }
  }

  private var historySizes: [Int] {
    Set(Preferences.historySizes + [model.preferences.historySize]).subtracting([0]).sorted() + [0]
  }

  private var historyLimits: [Int] {
    Set(Preferences.historyLimits + [model.preferences.historyLimit]).sorted()
  }

  @ViewBuilder private var shortcuts: some View {
    Section {
      ForEach(Action.allCases, id: \.self) { action in
        LabeledContent {
          ShortcutField(action: action, model: model).fixedSize()
        } label: {
          Text(action.label)
          if let problem = model.problem(of: action) { ProblemText(problem) }
        }
      }
    }
  }

  @ViewBuilder private var recording: some View {
    Section {
      Picker("Format", selection: model.binding(\.film.format)) {
        Text("MP4").tag(FilmFormat.mp4)
        Text("GIF").tag(FilmFormat.gif)
      }
      if model.preferences.film.format == .mp4 {
        Picker("Codec", selection: model.binding(\.film.codec)) {
          Text("H.264").tag(FilmCodec.h264)
          Text("HEVC").tag(FilmCodec.hevc)
        }
      } else {
        Picker("Width", selection: model.binding(\.film.gifWidth)) {
          ForEach(gifWidths, id: \.self) { width in
            Text(width == 0 ? "As on screen" : "\(width) px").tag(width)
          }
        }
      }
      Picker("Frames per second", selection: model.binding(\.film.framesPerSecond)) {
        ForEach(frameRates, id: \.self) { rate in Text("\(rate)").tag(rate) }
      }
    }
    Section {
      Toggle("System sound", isOn: model.binding(\.film.systemSound))
        .disabled(model.preferences.film.format == .gif)
      Toggle("Microphone", isOn: model.binding(\.film.microphone))
        .disabled(model.preferences.film.format == .gif)
      Toggle("Pointer", isOn: model.binding(\.film.pointer))
      Toggle("Clicks", isOn: model.binding(\.film.clicks))
    }
  }

  private var gifWidths: [Int] {
    Set(FilmOptions.gifWidths + [model.preferences.film.gifWidth]).subtracting([0]).sorted() + [0]
  }

  private var frameRates: [Int] {
    Set(FilmOptions.rates + [model.preferences.film.framesPerSecond]).sorted()
  }

  @ViewBuilder private var files: some View {
    Section {
      LabeledContent("Folder") {
        Button(model.preferences.folder.lastPathComponent) { model.chooseFolder() }
          .help(model.preferences.folder.path(percentEncoded: false))
      }
      LabeledContent {
        TextField("Name", text: model.binding(\.namePattern)).labelsHidden().multilineTextAlignment(
          .trailing
        )
        .frame(width: Theme.Size.nameWidth)
      } label: {
        Text("Name")
        Text(model.exampleName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
          .truncationMode(.middle)
      }
      LabeledContent("Fields") {
        HStack(spacing: Theme.Space.small) {
          ForEach(NamePattern.fields, id: \.self) { field in
            Button(field) { model.update { $0.namePattern += field } }.controlSize(.small)
          }
        }
      }
    }
    Section {
      Picker("Format", selection: model.binding(\.format)) {
        Text("PNG").tag(BitmapFormat.png)
        Text("JPG").tag(BitmapFormat.jpg)
      }
      if model.preferences.format == .jpg {
        LabeledContent("Quality") {
          HStack(spacing: Theme.Space.small) {
            Slider(value: model.binding(\.quality), in: Preferences.qualities).labelsHidden()
              .accessibilityLabel("Quality")
            Text(model.preferences.quality, format: .percent.precision(.fractionLength(0)))
              .monospacedDigit()
              .frame(width: Theme.Space.wide * 2, alignment: .trailing)
          }
        }
      }
      Picker("Density", selection: model.binding(\.density)) {
        Text("As on screen").tag(Density.full)
        Text("1x").tag(Density.single)
      }
      Toggle("Window shadow", isOn: model.binding(\.windowShadow))
    }
  }
}

struct ProblemText: View {
  private let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Label(text, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(
      Color(nsColor: .systemRed))
  }
}

/// The settings in a window with one tab per page.
@MainActor
package final class SettingsWindow {
  package let window: NSWindow
  private let tabs = NSTabViewController()

  package init(model: SettingsModel) {
    tabs.tabStyle = .toolbar
    for page in SettingsPage.allCases {
      let content = NSHostingController(rootView: SettingsView(page: page, model: model))
      content.sizingOptions = .preferredContentSize
      content.title = page.rawValue
      let item = NSTabViewItem(viewController: content)
      item.label = page.rawValue
      item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil)
      tabs.addTabViewItem(item)
    }
    window = NSWindow(contentViewController: tabs)
    window.styleMask = [.titled, .closable]
    window.isReleasedWhenClosed = false
    window.toolbarStyle = .preference
  }

  package func pageView(_ page: SettingsPage) -> NSView {
    tabs.tabViewItems[SettingsPage.allCases.firstIndex(of: page) ?? 0].viewController?.view
      ?? NSView()
  }

  package func select(_ page: SettingsPage) {
    tabs.selectedTabViewItemIndex = SettingsPage.allCases.firstIndex(of: page) ?? 0
  }
}
