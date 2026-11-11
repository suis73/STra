import AppKit

enum HotkeyAction: CaseIterable {
    case lookup
    case region
}

final class HotkeyManager {
    var onLookup: ((CGPoint) -> Void)?
    var onRegion: (() -> Void)?

    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var bindings: [HotkeyAction: HotkeyBinding] = [:]
    private var monitorGeneration: UUID?
    private var pressedActions: Set<HotkeyAction> = []

    var isRecording = false {
        didSet { resetState() }
    }

    func start(lookup: HotkeyBinding, region: HotkeyBinding?) {
        stop()
        bindings[.lookup] = lookup
        if let region, region != lookup {
            bindings[.region] = region
        }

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
            guard let binding = bindings[action] else { return false }
            return handle(event, binding: binding, action: action)
        }
        for action in released {
            switch action {
            case .lookup: onLookup?(NSEvent.mouseLocation)
            case .region: onRegion?()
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
