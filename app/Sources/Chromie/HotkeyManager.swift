import Carbon
import Foundation

enum DictationTriggerMode: String, CaseIterable, Identifiable {
    case toggle = "Toggle (press to start/stop)"
    case pushToTalk = "Push-to-Talk (hold shortcut)"

    var id: String { rawValue }
}

struct HotkeyShortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32 // Carbon modifier mask: cmdKey, shiftKey, optionKey, controlKey

    static let defaultOverlay = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_B), modifiers: UInt32(cmdKey | shiftKey))
    static let defaultLock = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_L), modifiers: UInt32(cmdKey | shiftKey))
    static let defaultDictation = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey))
    static let defaultLiveCall = HotkeyShortcut(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(cmdKey | shiftKey))

    var displayString: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        s += Self.keyLabel(for: keyCode)
        return s
    }

    static func keyLabel(for code: UInt32) -> String {
        switch Int(code) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        case kVK_ANSI_Grave: return "`"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Backslash: return "\\"
        default: return "#\(code)"
        }
    }
}

final class HotkeyManager {
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var eventHandlerRef: EventHandlerRef?
    private let onToggleOverlay: () -> Void
    private let onToggleLock: () -> Void
    private let onDictationPress: () -> Void
    private let onDictationRelease: () -> Void
    private let onToggleLiveCall: () -> Void

    init(
        onToggleOverlay: @escaping () -> Void,
        onToggleLock: @escaping () -> Void,
        onDictationPress: @escaping () -> Void,
        onDictationRelease: @escaping () -> Void,
        onToggleLiveCall: @escaping () -> Void
    ) {
        self.onToggleOverlay = onToggleOverlay
        self.onToggleLock = onToggleLock
        self.onDictationPress = onDictationPress
        self.onDictationRelease = onDictationRelease
        self.onToggleLiveCall = onToggleLiveCall
    }

    deinit {
        unregister()
    }

    private static let signature = OSType(0x4348524D) // 'CHRM'

    func register(
        overlay: HotkeyShortcut,
        lock: HotkeyShortcut,
        dictation: HotkeyShortcut,
        liveCall: HotkeyShortcut
    ) {
        unregister()
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard paramStatus == noErr, hotKeyID.signature == HotkeyManager.signature else { return noErr }
                let kind = GetEventKind(event)
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    if kind == UInt32(kEventHotKeyPressed) {
                        switch hotKeyID.id {
                        case 1: manager.onToggleOverlay()
                        case 2: manager.onToggleLock()
                        case 3: manager.onDictationPress()
                        case 4: manager.onToggleLiveCall()
                        default: break
                        }
                    } else if kind == UInt32(kEventHotKeyReleased), hotKeyID.id == 3 {
                        manager.onDictationRelease()
                    }
                }
                return noErr
            },
            eventTypes.count,
            &eventTypes,
            selfPtr,
            &eventHandlerRef
        )

        guard status == noErr else { return }
        registerOne(id: 1, shortcut: overlay)
        registerOne(id: 2, shortcut: lock)
        registerOne(id: 3, shortcut: dictation)
        registerOne(id: 4, shortcut: liveCall)
    }

    private func registerOne(id: UInt32, shortcut: HotkeyShortcut) {
        guard shortcut.keyCode != 0 || shortcut.modifiers != 0 else { return }
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: Self.signature, id: id)
        if RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hkID, GetApplicationEventTarget(), 0, &ref) == noErr,
           let ref {
            refs[id] = ref
        }
    }

    func unregister() {
        for (_, ref) in refs {
            UnregisterEventHotKey(ref)
        }
        refs.removeAll()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}
