import Foundation
import Testing
import StenoCore

private let fn = HotkeyEvent.fnFlag
private func flags(_ down: Bool, _ time: Double) -> HotkeyEvent {
    HotkeyEvent(.flagsChanged, code: 63, flags: down ? fn : 0, time: time)
}
private func globe(_ down: Bool, _ time: Double, repeated: Bool = false) -> HotkeyEvent {
    HotkeyEvent(down ? .keyDown : .keyUp, code: 179, flags: down ? fn : 0, time: time, isRepeat: repeated)
}
private func intents(_ events: [HotkeyEvent]) -> [HotkeyIntent] {
    var recognizer = HotkeyGestureRecognizer()
    return events.compactMap {
        let decision = recognizer.handle($0, active: false)
        #expect(!decision.swallow)
        return decision.intent
    }
}

@Test func fnFiresOnceOnReleaseOnlyWithinTheTimeLimit() {
    #expect(intents([flags(true, 0)]).isEmpty)
    #expect(intents([flags(true, 0), flags(true, 0.3), flags(false, 1), flags(false, 1.1)]) == [.toggle])
    #expect(intents([flags(true, 2), flags(false, 3.001)]).isEmpty)
    #expect(intents([flags(false, 0), flags(false, 0.1)]).isEmpty)
}

@Test func otherKeysAndModifiersDisqualifyFn() {
    for kind: HotkeyEvent.Kind in [.keyDown, .keyUp, .flagsChanged] {
        let event = HotkeyEvent(kind, code: kind == .flagsChanged ? 56 : 123, flags: fn, time: 0.1)
        #expect(intents([flags(true, 0), event, flags(false, 0.2)]).isEmpty)
        #expect(intents([event, flags(false, 0.2)]).isEmpty)
    }
    let withShift = HotkeyEvent(.flagsChanged, code: 63, flags: fn | (1 << 17), time: 0)
    #expect(intents([withShift, flags(false, 0.1)]).isEmpty)
}

@Test func globeFormsCoalesceInEitherOrderAndIgnoreRepeat() {
    #expect(intents([globe(true, 0), globe(true, 0.05, repeated: true), globe(false, 0.2)]) == [.toggle])
    for starts in [[flags(true, 0), globe(true, 0.01)], [globe(true, 0), flags(true, 0.01)]] {
        for ends in [[flags(false, 0.1), globe(false, 0.11)], [globe(false, 0.1), flags(false, 0.11)]] {
            #expect(intents(starts + ends) == [.toggle])
        }
    }
}

@Test func backToBackGlobeRepresentationsToggleOncePerPhysicalTap() {
    for gap in [0.007, 0.023] {
        let events = [flags(true, 0), flags(false, 0.1), globe(true, 0.101), globe(false, 0.1 + gap),
                      flags(true, 0.4), flags(false, 0.5), globe(true, 0.501), globe(false, 0.5 + gap)]
        #expect(intents(events) == [.toggle, .toggle])
    }
}

@Test func escapeOnlyConsumesTheActiveCancellationPress() {
    var recognizer = HotkeyGestureRecognizer()
    let down = HotkeyEvent(.keyDown, code: 53, flags: 0, time: 0)
    let repeated = HotkeyEvent(.keyDown, code: 53, flags: 0, time: 0.1, isRepeat: true)
    let up = HotkeyEvent(.keyUp, code: 53, flags: 0, time: 0.2)
    #expect(!recognizer.handle(down, active: false).swallow)
    #expect(!recognizer.handle(up, active: false).swallow)
    let cancel = recognizer.handle(down, active: true)
    #expect(cancel.intent == .cancel && cancel.swallow)
    let repetition = recognizer.handle(repeated, active: false)
    #expect(repetition.intent == nil && repetition.swallow)
    #expect(recognizer.handle(up, active: false).swallow)
    #expect(!recognizer.handle(down, active: false).swallow)
}

@Test func appTaggedEventsAreInvisibleToGestures() {
    let tagged = HotkeyEvent(.keyDown, code: 9, flags: 1 << 20, time: 0.1, source: HotkeyEvent.stenoSource)
    #expect(intents([flags(true, 0), tagged, flags(false, 0.2)]) == [.toggle])
    let fakeDown = HotkeyEvent(.flagsChanged, code: 63, flags: fn, time: 0, source: HotkeyEvent.stenoSource)
    #expect(intents([fakeDown, flags(false, 0.1)]).isEmpty)
}

@Test func diagnosticsNeverIdentifyOrdinaryTyping() {
    for code in 0...255 where !(54...63).contains(code) && code != 179 {
        #expect(HotkeyEvent(.keyDown, code: code, flags: 0xf, time: 0).diagnostic.description == "other key down")
        #expect(HotkeyEvent(.keyUp, code: code, flags: 0xf, time: 1).diagnostic.description == "other key up")
    }
    #expect(flags(true, 1).diagnostic == .modifier(.flagsChanged, 63, fn))
    #expect(globe(true, 1).diagnostic == .modifier(.keyDown, 179, fn))
}

@Test func hotkeyDefaultsLoadFromOlderSettingsAndRoundTrip() throws {
    for json in ["{}", #"{"hotkey":{}}"#, #"{"hotkey":{"kind":"modifierTap","key":"fn"}}"#] {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.hotkey == HotkeyBinding())
        let encoded = try JSONSerialization.jsonObject(with: JSONEncoder().encode(settings.hotkey)) as? [String: String]
        #expect(encoded == ["kind": "modifierTap", "key": "fn"])
    }
}
