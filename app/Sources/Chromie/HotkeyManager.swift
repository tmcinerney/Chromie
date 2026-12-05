import Carbon
import Foundation

final class HotkeyManager {
    private var toggleOverlayRef: EventHotKeyRef?
    private var toggleLockRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private let onToggleOverlay: () -> Void
    private let onToggleLock: () -> Void

    init(onToggleOverlay: @escaping () -> Void, onToggleLock: @escaping () -> Void) {
        self.onToggleOverlay = onToggleOverlay
        self.onToggleLock = onToggleLock
    }

    deinit {
        unregister()
    }

    func register() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData in
                guard let userData, let event else { return noErr }
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    if hotKeyID.id == 1 {
                        manager.onToggleOverlay()
                    } else if hotKeyID.id == 2 {
                        manager.onToggleLock()
                    }
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        guard status == noErr else { return }

        let overlayID = EventHotKeyID(signature: OSType(0x4253504B), id: 1) // 'BSPK' 1: Cmd+Shift+B
        RegisterEventHotKey(
            UInt32(kVK_ANSI_B),
            UInt32(cmdKey | shiftKey),
            overlayID,
            GetApplicationEventTarget(),
            0,
            &toggleOverlayRef
        )

        let lockID = EventHotKeyID(signature: OSType(0x4253504B), id: 2) // 'BSPK' 2: Cmd+Shift+L
        RegisterEventHotKey(
            UInt32(kVK_ANSI_L),
            UInt32(cmdKey | shiftKey),
            lockID,
            GetApplicationEventTarget(),
            0,
            &toggleLockRef
        )
    }

    func unregister() {
        if let toggleOverlayRef {
            UnregisterEventHotKey(toggleOverlayRef)
            self.toggleOverlayRef = nil
        }
        if let toggleLockRef {
            UnregisterEventHotKey(toggleLockRef)
            self.toggleLockRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}
