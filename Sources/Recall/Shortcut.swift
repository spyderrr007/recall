import Carbon.HIToolbox
import Foundation

/// Key combinations offered for opening quick search from any app.
struct Shortcut: Identifiable, Hashable {
  let id: String
  let key: Int
  let modifiers: Int

  static let off = "off"
  static let choices = [
    Shortcut(id: "⌥⌘K", key: kVK_ANSI_K, modifiers: optionKey | cmdKey),
    Shortcut(id: "⌃⌥Space", key: kVK_Space, modifiers: controlKey | optionKey),
    Shortcut(id: "⇧⌘Space", key: kVK_Space, modifiers: shiftKey | cmdKey),
    Shortcut(id: "⌥Space", key: kVK_Space, modifiers: optionKey),
  ]
}

/// Registers one system-wide hot key. Carbon's API needs no accessibility permission.
final class HotKey {
  private var key: EventHotKeyRef?
  private var handler: EventHandlerRef?
  private let action: () -> Void

  /// Fails when another app already holds the combination.
  init?(_ shortcut: Shortcut, action: @escaping () -> Void) {
    self.action = action
    var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, info in
        guard let info else { return OSStatus(eventNotHandledErr) }
        Unmanaged<HotKey>.fromOpaque(info).takeUnretainedValue().action()
        return noErr
      }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    let id = EventHotKeyID(signature: OSType(0x5243_4C4C), id: 1)
    let status = RegisterEventHotKey(
      UInt32(shortcut.key), UInt32(shortcut.modifiers), id, GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &key)
    guard status == noErr else { return nil }
  }

  deinit {
    if let key { UnregisterEventHotKey(key) }
    if let handler { RemoveEventHandler(handler) }
  }
}
