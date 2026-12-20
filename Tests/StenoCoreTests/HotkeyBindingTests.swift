import Foundation
import StenoCore
import Testing

private let rightModifiers: [(HotkeyBinding.Key, Int, UInt64, UInt64)] = [
    (.rightCommand, 54, 1 << 20, 8),
    (.rightOption, 61, 1 << 19, 32),
    (.rightControl, 62, 1 << 18, 1),
    (.rightShift, 60, 1 << 17, 2)
]

private func event(_ kind: HotkeyEvent.Kind, _ code: Int, _ flags: UInt64 = 0,
                   time: Double = 0, repeated: Bool = false) -> HotkeyEvent {
    HotkeyEvent(kind, code: code, flags: flags, time: time, isRepeat: repeated)
}

@Test func eachRightModifierTogglesOnALoneReleaseAndPassesThrough() {
    for (key, code, flag, leftFlag) in rightModifiers {
        let down = event(.flagsChanged, code, flag)
        let up = event(.flagsChanged, code, time: 0.3)
        var recognizer = HotkeyGestureRecognizer(binding: .modifierTap(key))
        let start = recognizer.handle(down, active: false)
        let finish = recognizer.handle(up, active: false)
        #expect(start.intent == nil && !start.swallow)
        #expect(finish.intent == .toggle && !finish.swallow)
        for chord in [event(.keyDown, 12, flag), event(.flagsChanged, 63, flag | HotkeyEvent.fnFlag)] {
            _ = recognizer.handle(down, active: false)
            _ = recognizer.handle(chord, active: false)
            #expect(recognizer.handle(up, active: false).intent == nil)
        }
        _ = recognizer.handle(event(.flagsChanged, code, flag | leftFlag), active: false)
        #expect(recognizer.handle(event(.flagsChanged, code, flag | leftFlag), active: false).intent == nil)
        for fn in [event(.flagsChanged, 63, HotkeyEvent.fnFlag), event(.flagsChanged, 63),
                   event(.keyDown, 179), event(.keyUp, 179)] {
            #expect(recognizer.handle(fn, active: false).intent == nil)
        }
    }
}

@Test func combinationConsumesOnlyItsExactPressRepeatAndRelease() {
    let mods: UInt64 = 1 << 20 | 1 << 17
    var recognizer = HotkeyGestureRecognizer(binding: .keyCombo(keyCode: 12, modifiers: [.shift, .command]))
    for flags: UInt64 in [0, 1 << 20, mods | 1 << 18] {
        let unmatched = recognizer.handle(event(.keyDown, 12, flags), active: false)
        #expect(!unmatched.swallow && unmatched.intent == nil)
        #expect(!recognizer.handle(event(.keyUp, 12), active: false).swallow)
    }
    let down = recognizer.handle(event(.keyDown, 12, mods), active: false)
    #expect(down.intent == .toggle && down.swallow)
    let repeatDown = recognizer.handle(event(.keyDown, 12, mods, repeated: true), active: true)
    #expect(repeatDown.intent == nil && repeatDown.swallow)
    #expect(!recognizer.handle(event(.keyDown, 13, mods), active: true).swallow)
    let up = recognizer.handle(event(.keyUp, 12), active: true)
    #expect(up.swallow && up.intent == nil)
    #expect(!recognizer.handle(event(.keyUp, 12), active: true).swallow)
    _ = recognizer.handle(event(.keyDown, 12, mods), active: true)
    #expect(!recognizer.handle(event(.keyDown, 12), active: true).swallow)
}

private func capture(_ events: [HotkeyEvent]) -> [HotkeyCapture.Result] {
    var capture = HotkeyCapture()
    return events.compactMap { capture.handle($0) }
}

@Test func recorderRecognizesModifierTapsModifiedKeysAndStandaloneFunctionKeys() {
    for (key, code, flag, _) in rightModifiers {
        #expect(capture([event(.flagsChanged, code, flag), event(.flagsChanged, code)]) == [.selected(.modifierTap(key))])
        let modifier = HotkeyBinding.Modifier.allCases.first { mod in
            switch mod {
            case .command: key == .rightCommand
            case .shift: key == .rightShift
            case .control: key == .rightControl
            case .option: key == .rightOption
            }
        }!
        let sequence = [event(.flagsChanged, code, flag), event(.keyDown, 12, flag),
                        event(.keyDown, 12, flag, repeated: true), event(.keyUp, 12, flag), event(.flagsChanged, code)]
        #expect(capture(sequence) == [.selected(.keyCombo(keyCode: 12, modifiers: [modifier]))])
    }
    for code in HotkeyBinding.functionKeys.keys {
        #expect(capture([event(.keyDown, code, HotkeyEvent.fnFlag), event(.keyUp, code)]) == [.selected(.keyCombo(keyCode: code, modifiers: []))])
        var recognizer = HotkeyGestureRecognizer(binding: .keyCombo(keyCode: code, modifiers: []))
        let down = recognizer.handle(event(.keyDown, code, HotkeyEvent.fnFlag), active: false)
        #expect(down.intent == .toggle && down.swallow)
        #expect(recognizer.handle(event(.keyUp, code), active: true).swallow)
    }
    #expect(capture([event(.keyDown, 12), event(.keyUp, 12)]) == [.invalid])
    #expect(capture([event(.keyDown, 53), event(.keyUp, 53)]) == [.cancelled])
    #expect(capture([event(.keyDown, 179), event(.flagsChanged, 63, HotkeyEvent.fnFlag),
                     event(.keyUp, 179), event(.flagsChanged, 63)]) == [.selected(.modifierTap(.fn))])
}

@Test func bindingShapesAndLaunchPreferenceRoundTripThroughSettingsFile() throws {
    let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = SettingsStore(file: dir.appending(path: "settings.json"))
    var settings = try store.load()
    #expect(!settings.launchAtLogin)
    settings.launchAtLogin = true
    let bindings = HotkeyBinding.Key.allCases.map(HotkeyBinding.modifierTap) +
        [.keyCombo(keyCode: 12, modifiers: [.option, .command]), .keyCombo(keyCode: 105, modifiers: []),
         .modifierChord(.fn, [.control, .shift])]
    for binding in bindings {
        settings.hotkey = binding
        try store.save(settings)
        #expect(try store.load() == settings)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.file)) as? [String: Any])
        let saved = try #require(object["hotkey"] as? [String: Any])
        switch binding {
        case .modifierTap(let key):
            #expect(Set(saved.keys) == ["kind", "key"])
            #expect(saved["key"] as? String == key.rawValue)
        case let .modifierChord(key, modifiers):
            #expect(Set(saved.keys) == ["kind", "key", "modifiers"])
            #expect(saved["kind"] as? String == "modifierChord" && saved["key"] as? String == key.rawValue)
            #expect(saved["modifiers"] as? [String] == HotkeyBinding.Modifier.allCases.filter(modifiers.contains).map(\.rawValue))
        case let .keyCombo(code, modifiers):
            #expect(Set(saved.keys) == ["kind", "keyCode", "modifiers"])
            #expect(saved["kind"] as? String == "keyCombo" && saved["keyCode"] as? Int == code)
            #expect(saved["modifiers"] as? [String] == HotkeyBinding.Modifier.allCases.filter(modifiers.contains).map(\.rawValue))
        }
    }
    let invalid = Data(#"{"kind":"keyCombo","keyCode":12,"modifiers":[]}"#.utf8)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(HotkeyBinding.self, from: invalid) }
}
