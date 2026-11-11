import AppKit
import Carbon
import Foundation

enum HotkeyModifiers {
    static let clipboardEventMarker: Int64 = 0x53547261

    static func normalized(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.control, .option, .shift, .command])
    }

    static func displayName(for modifiers: NSEvent.ModifierFlags) -> String {
        var names: [String] = []
        if modifiers.contains(.control) { names.append("⌃") }
        if modifiers.contains(.option) { names.append("⌥") }
        if modifiers.contains(.shift) { names.append("⇧") }
        if modifiers.contains(.command) { names.append("⌘") }
        return names.joined()
    }

    static func displayKey(for keyCode: UInt16) -> String {
        if let name = specialKeyNames[keyCode] { return name }
        if let key = keyName(for: keyCode), !key.isEmpty,
           key.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            return key.uppercased()
        }
        return "#\(keyCode)"
    }

    private static let specialKeyNames: [UInt16: String] = [
        36: "↩", 48: "⇥", 49: "␣", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
        115: "↖", 116: "⇞", 119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
        100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13",
        107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static func keyName(for keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
        guard let rawLayoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = unsafeBitCast(rawLayoutData, to: CFData.self)
        let layoutPtr = CFDataGetBytePtr(layoutData)
        let keyboardLayout = unsafeBitCast(layoutPtr, to: UnsafePointer<UCKeyboardLayout>.self)
        var deadKeyState: UInt32 = 0
        var unicodeScalar = [UniChar](repeating: 0, count: 4)
        var length = 0
        let modifierKeyState: UInt32 = 0
        let keyTranslateResult = UCKeyTranslate(
            keyboardLayout,
            keyCode,
            UInt16(kUCKeyActionDisplay),
            modifierKeyState,
            UInt32(LMGetKbdType()),
            UInt32(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            unicodeScalar.count,
            &length,
            &unicodeScalar
        )
        guard keyTranslateResult == noErr else {
            return nil
        }
        return String(utf16CodeUnits: unicodeScalar, count: length)
    }
}

enum SingleKeyMapping {
    static func keyCode(for key: SingleKey) -> CGKeyCode {
        switch key {
        case .leftShift: return 56
        case .rightShift: return 60
        case .leftControl: return 59
        case .rightControl: return 62
        case .leftOption: return 58
        case .rightOption: return 61
        case .leftCommand: return 55
        case .rightCommand: return 54
        case .fn: return 63
        }
    }

    static func modifierFlag(for key: SingleKey) -> NSEvent.ModifierFlags {
        switch key {
        case .leftShift, .rightShift:
            return .shift
        case .leftControl, .rightControl:
            return .control
        case .leftOption, .rightOption:
            return .option
        case .leftCommand, .rightCommand:
            return .command
        case .fn:
            return .function
        }
    }

    static func isStandalone(_ key: SingleKey, in flags: NSEvent.ModifierFlags) -> Bool {
        HotkeyModifiers.normalized(flags).subtracting(modifierFlag(for: key)).isEmpty
    }

    static func isPressed(_ key: SingleKey, in flags: NSEvent.ModifierFlags) -> Bool {
        let mask: Int32
        switch key {
        case .leftShift: mask = NX_DEVICELSHIFTKEYMASK
        case .rightShift: mask = NX_DEVICERSHIFTKEYMASK
        case .leftControl: mask = NX_DEVICELCTLKEYMASK
        case .rightControl: mask = NX_DEVICERCTLKEYMASK
        case .leftOption: mask = NX_DEVICELALTKEYMASK
        case .rightOption: mask = NX_DEVICERALTKEYMASK
        case .leftCommand: mask = NX_DEVICELCMDKEYMASK
        case .rightCommand: mask = NX_DEVICERCMDKEYMASK
        case .fn: return flags.contains(.function)
        }
        return flags.rawValue & UInt(mask) != 0
    }
}

enum HotkeyBinding: Codable, Equatable {
    case modifier(SingleKey)
    case key(code: UInt16, modifiers: UInt)

    var title: String {
        switch self {
        case .modifier(let key):
            return key.title
        case .key(let code, let modifiers):
            return HotkeyModifiers.displayName(for: NSEvent.ModifierFlags(rawValue: modifiers))
                + HotkeyModifiers.displayKey(for: code)
        }
    }
}
