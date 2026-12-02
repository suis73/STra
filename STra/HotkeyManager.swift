import AppKit
import Carbon
import os

enum HotkeyAction: UInt32, CaseIterable {
    case lookup = 1
    case region = 2
}

final class HotkeyManager {
    var onLookup: ((CGPoint) -> Void)?
    var onRegion: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var bindings: [HotkeyAction: HotkeyBinding] = [:]
    private var monitorGeneration: UUID?
    private var pressedActions: Set<HotkeyAction> = []
    private var systemHotkeys: [HotkeyAction: EventHotKeyRef] = [:]
    private var systemEventHandler: EventHandlerRef?
    private var monitorsSystemEvents = false
    private static let signature: OSType = 0x53547261
    private let logger = Logger(subsystem: "com.suis.stra", category: "Hotkeys")

    var isRecording = false {
        didSet {
            guard oldValue != isRecording else { return }
            if let lookup = bindings[.lookup] {
                start(lookup: lookup, region: bindings[.region], monitorEvents: monitorsSystemEvents)
            } else {
                resetState()
            }
        }
    }

    func start(lookup: HotkeyBinding, region: HotkeyBinding?, monitorEvents: Bool = true) {
        stop()
        bindings[.lookup] = lookup
        if let region, region != lookup {
            bindings[.region] = region
        }

        monitorsSystemEvents = monitorEvents
        guard monitorEvents else { return }
        if !isRecording { registerSystemHotkeys() }
        // Modifier-only bindings and failed registrations retain the event-monitor path.
        guard bindings.keys.contains(where: { systemHotkeys[$0] == nil }) else { return }
        let generation = UUID()
        monitorGeneration = generation
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown, .keyUp]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.monitorGeneration == generation else { return }
            self.handle(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self, self.monitorGeneration == generation else { return event }
            self.handle(event)
            return event
        }
    }

    func resetState() {
        pressedActions.removeAll()
    }

    func stop() {
        resetState()
        for hotkey in systemHotkeys.values { UnregisterEventHotKey(hotkey) }
        systemHotkeys.removeAll()
        if let systemEventHandler {
            RemoveEventHandler(systemEventHandler)
            self.systemEventHandler = nil
        }
        monitorGeneration = nil
        bindings.removeAll()
        if let globalMonitor {
            NSEvent.removeMonitor(globalMonitor)
            self.globalMonitor = nil
        }
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    func handle(_ event: NSEvent) {
        guard !isRecording,
              event.cgEvent?.getIntegerValueField(.eventSourceUserData) != HotkeyModifiers.clipboardEventMarker else { return }

        let released = HotkeyAction.allCases.filter { action in
            guard systemHotkeys[action] == nil else { return false }
            guard let binding = bindings[action] else { return false }
            return handle(event, binding: binding, action: action)
        }
        for action in released {
            trigger(action)
        }
    }

    func handleSystemHotkey(_ action: HotkeyAction, isPressed: Bool) {
        guard !isRecording, bindings[action] != nil else { return }
        if isPressed {
            for (other, binding) in bindings {
                if case .modifier = binding { pressedActions.remove(other) }
            }
            pressedActions.insert(action)
        } else if pressedActions.remove(action) != nil {
            trigger(action)
        }
    }

    private func trigger(_ action: HotkeyAction) {
        switch action {
        case .lookup: onLookup?(NSEvent.mouseLocation)
        case .region: onRegion?()
        }
    }

    private func registerSystemHotkeys() {
        guard bindings.values.contains(where: { if case .key = $0 { return true }; return false }) else { return }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            return MainActor.assumeIsolated {
                let manager = Unmanaged<HotkeyManager>.fromOpaque(context).takeUnretainedValue()
                var id = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                      id.signature == HotkeyManager.signature,
                      let action = HotkeyAction(rawValue: id.id), manager.systemHotkeys[action] != nil else {
                    return OSStatus(eventNotHandledErr)
                }
                manager.handleSystemHotkey(action, isPressed: GetEventKind(event) == UInt32(kEventHotKeyPressed))
                return noErr
            }
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &systemEventHandler)
        guard status == noErr else {
            logger.error("System hotkey handler failed: \(status)")
            return
        }
        for (action, binding) in bindings {
            guard case .key(let code, let modifiers) = binding else { continue }
            let flags = NSEvent.ModifierFlags(rawValue: modifiers)
            var carbonModifiers: UInt32 = 0
            if flags.contains(.command) { carbonModifiers |= UInt32(cmdKey) }
            if flags.contains(.option) { carbonModifiers |= UInt32(optionKey) }
            if flags.contains(.control) { carbonModifiers |= UInt32(controlKey) }
            if flags.contains(.shift) { carbonModifiers |= UInt32(shiftKey) }
            var reference: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(code), carbonModifiers,
                                             EventHotKeyID(signature: Self.signature, id: action.rawValue),
                                             GetEventDispatcherTarget(), 0, &reference)
            if result == noErr, let reference {
                systemHotkeys[action] = reference
                logger.info("System hotkey registered action=\(action.rawValue) keyCode=\(code)")
            } else {
                logger.error("System hotkey registration failed action=\(action.rawValue) status=\(result)")
            }
        }
    }

    private func handle(_ event: NSEvent, binding: HotkeyBinding, action: HotkeyAction) -> Bool {
        switch binding {
        case .modifier(let key):
            if event.type == .keyDown {
                pressedActions.remove(action)
            } else if event.type == .flagsChanged {
                let matches = event.keyCode == SingleKeyMapping.keyCode(for: key)
                if matches, !SingleKeyMapping.isPressed(key, in: event.modifierFlags) {
                    return pressedActions.remove(action) != nil
                }
                if !SingleKeyMapping.isStandalone(key, in: event.modifierFlags) {
                    pressedActions.remove(action)
                } else if matches {
                    pressedActions.insert(action)
                }
            }
        case .key(let code, let modifiers):
            guard event.type == .keyDown || event.type == .keyUp, event.keyCode == code else { return false }
            if event.type == .keyUp {
                return pressedActions.remove(action) != nil
            }
            if !event.isARepeat, HotkeyModifiers.normalized(event.modifierFlags).rawValue == modifiers {
                pressedActions.insert(action)
            }
        }
        return false
    }
}
