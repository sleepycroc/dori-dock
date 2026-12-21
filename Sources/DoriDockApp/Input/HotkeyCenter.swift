import Carbon

@MainActor
final class HotkeyCenter {
    private static let signature: OSType = 0x444F5249 // DORI
    private static var nextID: UInt32 = 0
    private var hotkey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var id: UInt32 = 0
    private var action: (@MainActor () -> Void)?
    private(set) var registrationStatus: OSStatus = noErr

    isolated deinit {
        unregister()
    }

    func register(_ action: @escaping @MainActor () -> Void) {
        register(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), action: action)
    }

    @discardableResult
    func register(keyCode: UInt32, modifiers: UInt32, action: @escaping @MainActor () -> Void) -> OSStatus {
        unregister()
        let target = GetApplicationEventTarget()
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        registrationStatus = InstallEventHandler(
            target, { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                let status = GetEventParameter(
                    event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                    nil, MemoryLayout<EventHotKeyID>.size, nil, &key
                )
                guard status == noErr else { return status }
                let center = Unmanaged<HotkeyCenter>.fromOpaque(context).takeUnretainedValue()
                return MainActor.assumeIsolated {
                    guard key.signature == HotkeyCenter.signature, key.id == center.id,
                          let action = center.action else { return OSStatus(eventNotHandledErr) }
                    action()
                    return noErr
                }
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard registrationStatus == noErr else { return registrationStatus }
        Self.nextID &+= 1
        id = Self.nextID
        let key = EventHotKeyID(signature: Self.signature, id: id)
        registrationStatus = RegisterEventHotKey(keyCode, modifiers, key, target, 0, &hotkey)
        if registrationStatus == noErr {
            self.action = action
        } else {
            unregister()
        }
        return registrationStatus
    }

    func unregister() {
        if let hotkey { UnregisterEventHotKey(hotkey) }
        if let handler { RemoveEventHandler(handler) }
        hotkey = nil
        handler = nil
        action = nil
    }
}
