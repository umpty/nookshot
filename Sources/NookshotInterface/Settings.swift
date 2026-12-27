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

  package func openLoginItems() { login.openSettings() }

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
      loginProblem = "Refused by macOS"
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
    VStack(spacing: Theme.Space.wide) {
      switch page {
      case .general: general
      case .shortcuts: shortcuts
      case .files: files
      case .recording: recording
      }
    }
    .padding(Theme.Space.large)
    .frame(width: Theme.Size.settingsWidth)
    .fixedSize(horizontal: false, vertical: true)
  }

  @ViewBuilder private var general: some View {
    SettingsSection("After Capture") {
      SettingsRow("Show preview") { switchControl("Show preview", model.contains(.preview)) }
      SettingsRow("Copy") { switchControl("Copy", model.contains(.copy)) }
      SettingsRow("Save") { switchControl("Save", model.contains(.save)) }
      SettingsRow("Sound") { switchControl("Sound", model.binding(\.sound)) }
    }
    SettingsSection("Preview") {
      menu("Side", model.binding(\.previewSide)) {
        Text("Left").tag(PreviewSide.left)
        Text("Right").tag(PreviewSide.right)
      }
      menu("Size", model.binding(\.previewSize)) {
        Text("Small").tag(PreviewSize.small)
        Text("Medium").tag(PreviewSize.medium)
        Text("Large").tag(PreviewSize.large)
      }
    }
    SettingsSection("Application") {
      SettingsRow("Open at login", problem: model.loginProblem) {
        HStack(spacing: Theme.Space.medium) {
          if model.loginProblem != nil { Button("Login Items") { model.openLoginItems() } }
          switchControl(
            "Open at login", Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
        }
      }
      menu("History", model.binding(\.historyLimit)) {
        ForEach(historyLimits, id: \.self) { limit in
          Text(limit == 0 ? "Off" : "\(limit) captures").tag(limit)
        }
      }
      if model.preferences.historyLimit > 0 {
        menu("History size", model.binding(\.historySize)) {
          ForEach(historySizes, id: \.self) { size in
            Text(size == 0 ? "No limit" : "\(size) GB").tag(size)
          }
        }
      }
    }
  }

  private func switchControl(_ label: String, _ isOn: Binding<Bool>) -> some View {
    Toggle(label, isOn: isOn).labelsHidden().toggleStyle(.switch).controlSize(.small)
  }

  private func menu<Value: Hashable>(
    _ label: String, _ selection: Binding<Value>, @ViewBuilder choices: () -> some View
  ) -> some View {
    SettingsRow(label) {
      Picker(label, selection: selection, content: choices).labelsHidden().pickerStyle(.menu)
        .filling().frame(width: Theme.Size.fieldWidth, alignment: .trailing)
    }
  }

  private var historySizes: [Int] {
    Set(Preferences.historySizes + [model.preferences.historySize]).subtracting([0]).sorted() + [0]
  }

  private var historyLimits: [Int] {
    Set(Preferences.historyLimits + [model.preferences.historyLimit]).sorted()
  }

  private var shortcuts: some View {
    SettingsSection {
      ForEach(Action.allCases, id: \.self) { action in
        SettingsRow(action.label, problem: model.problem(of: action)) {
          ShortcutField(action: action, model: model)
            .frame(width: Theme.Size.fieldWidth, height: Theme.Size.control)
        }
      }
    }
  }

  @ViewBuilder private var recording: some View {
    SettingsSection {
      menu("Format", model.binding(\.film.format)) {
        Text("MP4").tag(FilmFormat.mp4)
        Text("GIF").tag(FilmFormat.gif)
      }
      if model.preferences.film.format == .mp4 {
        menu("Codec", model.binding(\.film.codec)) {
          Text("H.264").tag(FilmCodec.h264)
          Text("HEVC").tag(FilmCodec.hevc)
        }
      } else {
        menu("Width", model.binding(\.film.gifWidth)) {
          ForEach(gifWidths, id: \.self) { width in
            Text(width == 0 ? "As on screen" : "\(width) px").tag(width)
          }
        }
      }
      menu("Frames per second", model.binding(\.film.framesPerSecond)) {
        ForEach(frameRates, id: \.self) { rate in Text("\(rate)").tag(rate) }
      }
    }
    SettingsSection {
      let hasSound = model.preferences.film.format == .mp4
      SettingsRow("System sound") {
        switchControl("System sound", model.binding(\.film.systemSound)).disabled(!hasSound)
      }
      SettingsRow("Microphone") {
        switchControl("Microphone", model.binding(\.film.microphone)).disabled(!hasSound)
      }
      SettingsRow("Pointer") { switchControl("Pointer", model.binding(\.film.pointer)) }
      SettingsRow("Clicks") { switchControl("Clicks", model.binding(\.film.clicks)) }
    }
  }

  private var gifWidths: [Int] {
    Set(FilmOptions.gifWidths + [model.preferences.film.gifWidth]).subtracting([0]).sorted() + [0]
  }

  private var frameRates: [Int] {
    Set(FilmOptions.rates + [model.preferences.film.framesPerSecond]).sorted()
  }

  @ViewBuilder private var files: some View {
    SettingsSection {
      SettingsRow("Folder") {
        Button {
          model.chooseFolder()
        } label: {
          Text(model.preferences.folder.lastPathComponent).lineLimit(1).truncationMode(.middle)
            .frame(maxWidth: .infinity)
        }
        .filling().frame(width: Theme.Size.nameWidth)
        .help(model.preferences.folder.path(percentEncoded: false))
      }
      SettingsRow("Name", note: model.exampleName) {
        TextField("Name", text: model.binding(\.namePattern)).labelsHidden()
          .textFieldStyle(.roundedBorder).frame(width: Theme.Size.nameWidth)
      }
      SettingsRow("Fields") {
        HStack(spacing: Theme.Space.tiny) {
          ForEach(NamePattern.fields, id: \.self) { field in
            Button {
              model.update { $0.namePattern += field }
            } label: {
              Text(field).lineLimit(1).fixedSize().frame(maxWidth: .infinity)
            }
          }
        }
        .controlSize(.small).filling().frame(width: Theme.Size.nameWidth)
      }
    }
    SettingsSection {
      menu("Format", model.binding(\.format)) {
        Text("PNG").tag(BitmapFormat.png)
        Text("JPG").tag(BitmapFormat.jpg)
      }
      if model.preferences.format == .jpg {
        SettingsRow("Quality") {
          HStack(spacing: Theme.Space.small) {
            Text(model.preferences.quality, format: .percent.precision(.fractionLength(0)))
              .monospacedDigit().foregroundStyle(.secondary)
            Slider(value: model.binding(\.quality), in: Preferences.qualities).labelsHidden()
              .accessibilityLabel("Quality").frame(width: Theme.Size.fieldWidth)
          }
        }
      }
      menu("Density", model.binding(\.density)) {
        Text("As on screen").tag(Density.full)
        Text("1x").tag(Density.single)
      }
      SettingsRow("Window shadow") {
        switchControl("Window shadow", model.binding(\.windowShadow))
      }
    }
  }
}

extension View {
  /// Buttons and menus as wide as the room they get. Before macOS 26 they are that by themselves.
  @ViewBuilder fileprivate func filling() -> some View {
    if #available(macOS 26, *) { buttonSizing(.flexible) } else { self }
  }
}

/// Rows that belong together on one plate, with a line between them.
private struct SettingsSection<Rows: View>: View {
  private let title: String?
  private let rows: Rows

  init(_ title: String? = nil, @ViewBuilder rows: () -> Rows) {
    self.title = title
    self.rows = rows()
  }

  var body: some View {
    VStack(alignment: .leading, spacing: Theme.Space.small) {
      if let title {
        Text(title).font(.system(size: 13, weight: .semibold))
          .padding(.leading, Theme.Space.medium).accessibilityAddTraits(.isHeader)
      }
      VStack(spacing: 0) {
        Group(subviews: rows) { rows in
          ForEach(rows) { row in
            row
            if row.id != rows.last?.id { Divider().padding(.horizontal, Theme.Space.medium) }
          }
        }
      }
      .background(
        Color(nsColor: Theme.Window.plate), in: .rect(cornerRadius: Theme.Radius.card))
    }
  }
}

/// A name at the left and a control at the right, always of one height unless something is wrong.
private struct SettingsRow<Control: View>: View {
  private let title: String
  private let note: String?
  private let problem: String?
  private let control: Control

  init(
    _ title: String, note: String? = nil, problem: String? = nil,
    @ViewBuilder control: () -> Control
  ) {
    self.title = title
    self.note = note
    self.problem = problem
    self.control = control()
  }

  var body: some View {
    HStack(spacing: Theme.Space.medium) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 13))
        if let note {
          Text(note).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            .truncationMode(.middle)
        }
        if let problem { ProblemText(problem) }
      }
      Spacer(minLength: 0)
      control
    }
    .padding(.horizontal, Theme.Space.medium)
    .frame(height: note == nil && problem == nil ? Theme.Size.row : Theme.Size.rowWithNote)
  }
}

struct ProblemText: View {
  private let text: String

  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text).font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.Window.problem))
      .lineLimit(1).truncationMode(.middle)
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
