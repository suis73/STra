import AppKit
import Carbon
import XCTest
@testable import STra

@MainActor
final class HotkeyManagerTests: XCTestCase {
    private let chord: NSEvent.ModifierFlags = [.control, .shift, .command]

    func testSystemHotkeysTriggerOnceOnReleaseAndKeepActionsIndependent() {
        let manager = HotkeyManager()
        manager.start(lookup: .key(code: 2, modifiers: 0), region: .key(code: 3, modifiers: 0), monitorEvents: false)
        defer { manager.stop() }
        var actions: [HotkeyAction] = []
        manager.onLookup = { _ in actions.append(.lookup) }
        manager.onRegion = { actions.append(.region) }
        manager.handleSystemHotkey(.lookup, isPressed: true)
        manager.handleSystemHotkey(.lookup, isPressed: true)
        XCTAssertTrue(actions.isEmpty)
        manager.handleSystemHotkey(.lookup, isPressed: false)
        manager.handleSystemHotkey(.lookup, isPressed: false)
        manager.handleSystemHotkey(.region, isPressed: true)
        manager.handleSystemHotkey(.region, isPressed: false)
        XCTAssertEqual(actions, [.lookup, .region])
    }

    func testRecordingAndStopDiscardPendingSystemHotkeyReleases() {
        let manager = HotkeyManager()
        manager.start(lookup: .key(code: 2, modifiers: 0), region: nil, monitorEvents: false)
        defer { manager.stop() }
        var taps = 0
        manager.onLookup = { _ in taps += 1 }
        manager.handleSystemHotkey(.lookup, isPressed: true)
        manager.isRecording = true
        manager.handleSystemHotkey(.lookup, isPressed: false)
        manager.isRecording = false
        manager.handleSystemHotkey(.lookup, isPressed: false)
        XCTAssertEqual(taps, 0)
        manager.handleSystemHotkey(.lookup, isPressed: true)
        manager.handleSystemHotkey(.lookup, isPressed: false)
        XCTAssertEqual(taps, 1)
        manager.handleSystemHotkey(.lookup, isPressed: true)
        manager.stop()
        manager.handleSystemHotkey(.lookup, isPressed: false)
        XCTAssertEqual(taps, 1)
    }

    func testModifierUsedBySystemHotkeyDoesNotAlsoTriggerModifierLookup() throws {
        let manager = HotkeyManager()
        manager.start(lookup: .modifier(.rightOption), region: .key(code: 3, modifiers: NSEvent.ModifierFlags.option.rawValue), monitorEvents: false)
        defer { manager.stop() }
        var actions: [HotkeyAction] = []
        manager.onLookup = { _ in actions.append(.lookup) }
        manager.onRegion = { actions.append(.region) }
        let flags = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)
        manager.handle(try event(.flagsChanged, code: 61, flags: flags, at: 1))
        manager.handleSystemHotkey(.region, isPressed: true)
        manager.handleSystemHotkey(.region, isPressed: false)
        manager.handle(try event(.flagsChanged, code: 61, at: 1.1))
        XCTAssertEqual(actions, [.region])
    }

    func testShortcutTriggersOnceOnReleaseEvenWithRepeatingKeyDowns() throws {
        let manager = HotkeyManager()
        manager.start(lookup: .key(code: 17, modifiers: chord.rawValue), region: nil, monitorEvents: false)
        defer { manager.stop() }
        var taps = 0
        manager.onLookup = { _ in taps += 1 }

        manager.handle(try event(.keyDown, flags: chord, at: 1))
        manager.handle(try event(.keyDown, flags: chord, at: 2, repeating: true))
        manager.handle(try event(.keyDown, flags: chord, at: 3, repeating: true))
        XCTAssertEqual(taps, 0)

        manager.handle(try event(.keyUp, flags: [], at: 4))
        XCTAssertEqual(taps, 1)
    }

    func testWrongModifiersDoNotTriggerShortcut() throws {
        let manager = HotkeyManager()
        manager.start(lookup: .key(code: 17, modifiers: chord.rawValue), region: nil, monitorEvents: false)
        defer { manager.stop() }
        var taps = 0
        manager.onLookup = { _ in taps += 1 }

        manager.handle(try event(.keyDown, flags: [.shift, .command], at: 1))
        manager.handle(try event(.keyUp, flags: chord, at: 1.1))
        manager.handle(try event(.keyDown, flags: chord.union(.option), at: 2))
        manager.handle(try event(.keyUp, flags: chord, at: 2.1))
        XCTAssertEqual(taps, 0)
    }

    func testLookupFiresImmediatelyEvenWhenRegionShortcutIsConfigured() throws {
        let manager = HotkeyManager()
        manager.start(
            lookup: .key(code: 17, modifiers: chord.rawValue),
            region: .key(code: 17, modifiers: NSEvent.ModifierFlags.option.rawValue),
            monitorEvents: false
        )
        defer { manager.stop() }
        var actions: [HotkeyAction] = []
        manager.onLookup = { _ in actions.append(.lookup) }
        manager.onRegion = { actions.append(.region) }

        manager.handle(try event(.keyDown, flags: chord, at: 1))
        manager.handle(try event(.keyUp, at: 1.05))
        XCTAssertEqual(actions, [.lookup])

        manager.handle(try event(.keyDown, flags: chord, at: 1.1))
        manager.handle(try event(.keyUp, at: 1.15))
        XCTAssertEqual(actions, [.lookup, .lookup])

        manager.handle(try event(.keyDown, flags: .option, at: 1.2))
        manager.handle(try event(.keyUp, at: 1.25))
        XCTAssertEqual(actions, [.lookup, .lookup, .region])
    }

    func testDuplicateBindingDoesNotStartRegionSelection() throws {
        let manager = HotkeyManager()
        let shortcut = HotkeyBinding.key(code: 17, modifiers: 0)
        manager.start(lookup: shortcut, region: shortcut, monitorEvents: false)
        defer { manager.stop() }
        var actions: [HotkeyAction] = []
        manager.onLookup = { _ in actions.append(.lookup) }
        manager.onRegion = { actions.append(.region) }

        manager.handle(try event(.keyDown, at: 1))
        manager.handle(try event(.keyUp, at: 1.05))
        XCTAssertEqual(actions, [.lookup])
    }

    func testModifierUsedInAnotherShortcutDoesNotTranslate() throws {
        let manager = HotkeyManager()
        manager.start(lookup: .modifier(.rightOption), region: nil, monitorEvents: false)
        defer { manager.stop() }
        var taps = 0
        manager.onLookup = { _ in taps += 1 }
        let rightOption = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)).union(.option)

        manager.handle(try event(.flagsChanged, code: 61, flags: rightOption, at: 1))
        manager.handle(try event(.keyDown, flags: rightOption, at: 1.01))
        manager.handle(try event(.keyUp, flags: rightOption, at: 1.02))
        manager.handle(try event(.flagsChanged, code: 61, at: 1.03))
        XCTAssertEqual(taps, 0)

        manager.handle(try event(.flagsChanged, code: 61, flags: rightOption, at: 2))
        manager.handle(try event(.flagsChanged, code: 61, at: 2.05))
        XCTAssertEqual(taps, 1)
    }

    func testRightModifierReleaseWhileLeftModifierIsHeld() throws {
        let manager = HotkeyManager()
        manager.start(lookup: .modifier(.rightOption), region: nil, monitorEvents: false)
        defer { manager.stop() }
        var taps = 0
        manager.onLookup = { _ in taps += 1 }
        let leftOption = NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICELALTKEYMASK)).union(.option)
        let both = leftOption.union(NSEvent.ModifierFlags(rawValue: UInt(NX_DEVICERALTKEYMASK)))

        manager.handle(try event(.flagsChanged, code: 58, flags: leftOption, at: 1))
        manager.handle(try event(.flagsChanged, code: 61, flags: both, at: 1.01))
        manager.handle(try event(.flagsChanged, code: 61, flags: leftOption, at: 1.02))
        XCTAssertEqual(taps, 1)
    }

    func testRecordingClearsPressedShortcutAndIgnoresInputUntilFinished() throws {
        let manager = HotkeyManager()
        manager.start(lookup: .key(code: 17, modifiers: chord.rawValue), region: nil, monitorEvents: false)
        defer { manager.stop() }
        var taps = 0
        manager.onLookup = { _ in taps += 1 }

        manager.handle(try event(.keyDown, flags: chord, at: 1))
        manager.isRecording = true
        manager.handle(try event(.keyDown, flags: chord, at: 2))
        manager.isRecording = false
        manager.handle(try event(.keyUp, at: 2.1))
        XCTAssertEqual(taps, 0)

        manager.handle(try event(.keyDown, flags: chord, at: 3))
        manager.handle(try event(.keyUp, at: 3.1))
        XCTAssertEqual(taps, 1)
    }

    private func event(
        _ type: NSEvent.EventType,
        code: UInt16 = 17,
        flags: NSEvent.ModifierFlags = [],
        at timestamp: TimeInterval,
        repeating: Bool = false
    ) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: flags,
            timestamp: timestamp,
            windowNumber: 0,
            context: nil,
            characters: "",
            charactersIgnoringModifiers: "",
            isARepeat: repeating,
            keyCode: code
        ))
    }
}
