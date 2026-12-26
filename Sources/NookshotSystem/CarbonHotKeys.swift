import AppKit
import Carbon.HIToolbox
package import NookshotCore
package import NookshotInterface

/// Global shortcuts that need no permission.
@MainActor
package final class CarbonHotKeys: HotKeys {
  private static let signature: OSType = 0x4e4b_5348
  private static let watchInterval = Duration.milliseconds(10)

  package var changed: () -> Void = {}
  private var actions: [UInt32: @MainActor () -> Void] = [:]
  private var lastID: UInt32 = 0
  private var observers: [Task<Void, Never>] = []

  package init() {
    installHandler()
    let applications = NSWorkspace.shared.notificationCenter
    observers = [
      Task { [weak self] in
        for await _ in applications.notifications(
          named: NSWorkspace.didTerminateApplicationNotification
        ).map({ _ in 0 }) {
          self?.changed()
        }
      },
      Task { [weak self] in
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        for await _ in DistributedNotificationCenter.default().notifications(named: name).map({ _ in
          0
        }) {
          self?.changed()
        }
      },
    ]
  }

  package func register(
    _ shortcut: Shortcut, action: @escaping @MainActor () -> Void
  )
    -> Result<HotKeyRegistration, ShortcutProblem>
  {
    hold(shortcut.keyCode(in: KeyboardMap.current), Self.carbon(shortcut.modifiers), action: action)
  }

  private func hold(_ keyCode: UInt16, _ modifiers: UInt32, action: @escaping @MainActor () -> Void)
    -> Result<HotKeyRegistration, ShortcutProblem>
  {
    let keyCode = UInt32(keyCode)
    if Self.systemUses(keyCode, modifiers) { return .failure(.usedBySystem) }
    lastID += 1
    let id = lastID
    var reference: EventHotKeyRef?
    // An exclusive key goes to this program alone and is refused only when another one holds it exclusively too.
    let options = OptionBits(kEventHotKeyExclusive)
    // SAFETY: the reference is written by the call and freed once, by the registration.
    let status = unsafe RegisterEventHotKey(
      keyCode, modifiers, EventHotKeyID(signature: Self.signature, id: id),
      GetApplicationEventTarget(), options,
      &reference)
    guard status == noErr, let reference = unsafe reference else {
      return .failure(status == OSStatus(eventHotKeyExistsErr) ? .usedByApplication : .refused)
    }
    actions[id] = action
    return .success(
      HotKeyRegistration { [weak self] in
        unsafe UnregisterEventHotKey(reference)
        self?.actions[id] = nil
      })
  }

  package func listen(
    with modifiers: Shortcut.Modifiers,
    heard: @escaping @MainActor (UInt16, ShortcutProblem?) -> Void
  ) -> HotKeyRegistration {
    var held: [HotKeyRegistration] = []
    var taken: [UInt16: ShortcutProblem] = [:]
    for key in Shortcut.recordable {
      switch hold(key, Self.carbon(modifiers), action: { heard(key, nil) }) {
      case .success(let registration): held.append(registration)
      case .failure(let problem): taken[key] = problem
      }
    }
    // A key that somebody else holds never arrives here. That it is down can be seen all the same.
    let watch = Task {
      while !Task.isCancelled {
        if let (key, problem) = taken.first(where: {
          CGEventSource.keyState(.combinedSessionState, key: $0.key)
        }) {
          return heard(key, problem)
        }
        try? await Task.sleep(for: Self.watchInterval)
      }
    }
    return HotKeyRegistration {
      watch.cancel()
      for registration in held { registration.release() }
    }
  }

  package static func carbon(_ modifiers: Shortcut.Modifiers) -> UInt32 {
    var result = 0
    if modifiers.contains(.control) { result |= controlKey }
    if modifiers.contains(.option) { result |= optionKey }
    if modifiers.contains(.shift) { result |= shiftKey }
    if modifiers.contains(.command) { result |= cmdKey }
    return UInt32(result)
  }

  /// Whether one of the shortcuts that are switched on in the settings of the system has these keys.
  private static func systemUses(_ keyCode: UInt32, _ modifiers: UInt32) -> Bool {
    var list: Unmanaged<CFArray>?
    // SAFETY: the call hands over one reference to the array, which is taken here.
    guard unsafe CopySymbolicHotKeys(&list) == noErr,
      let entries = unsafe list?.takeRetainedValue() as? [[String: Any]]
    else { return false }
    return isListed(keyCode, modifiers, in: entries)
  }

  /// Whether `entries`, as the system describes its own shortcuts, has these keys switched on.
  package static func isListed(_ keyCode: UInt32, _ modifiers: UInt32, in entries: [[String: Any]])
    -> Bool
  {
    entries.contains { entry in
      entry[kHISymbolicHotKeyEnabled] as? Bool == true
        && (entry[kHISymbolicHotKeyCode] as? NSNumber)?.uint32Value == keyCode
        && (entry[kHISymbolicHotKeyModifiers] as? NSNumber)?.uint32Value == modifiers
    }
  }

  private func installHandler() {
    var kind = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    // SAFETY: this object lives as long as the application, so the unretained pointer stays valid.
    let myself = unsafe Unmanaged.passUnretained(self).toOpaque()
    unsafe InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, context in
        guard let context = unsafe context else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        let status = unsafe GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        guard status == noErr, id.signature == CarbonHotKeys.signature else {
          return OSStatus(eventNotHandledErr)
        }
        let number = id.id
        let address = UInt(bitPattern: context)
        return MainActor.assumeIsolated {
          guard let pointer = unsafe UnsafeRawPointer(bitPattern: address) else {
            return OSStatus(eventNotHandledErr)
          }
          let hotKeys = unsafe Unmanaged<CarbonHotKeys>.fromOpaque(pointer).takeUnretainedValue()
          guard let action = hotKeys.actions[number] else { return OSStatus(eventNotHandledErr) }
          action()
          return noErr
        }
      },
      1, &kind, myself, nil)
  }
}
