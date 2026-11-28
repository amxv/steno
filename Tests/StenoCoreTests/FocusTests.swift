import CoreGraphics
import Testing
import StenoCore

@Test func recordedFocusSamples() {
    // The focused elements below were sampled before v1. U12 adds field/no-field observations.
    // The Phase 5 probe also saw marker ranges, but no AXSelectedTextRange.
    let goldenGoose = FocusFacts(window: .present, role: "AXWebArea",
                                attributes: ["AXValue", "AXSelectedTextMarkerRange", "AXVisibleCharacterRange",
                                             "AXTextInputMarkedRange", "AXTextInputMarkedTextMarkerRange"])
    let dia = FocusFacts(window: .present, role: "AXGroup", subrole: "AXLandmarkRegion",
                         attributes: ["AXSelectedTextRange", "AXSelectedText", "AXValue",
                                      "AXInsertionPointLineNumber", "AXNumberOfCharacters"])
    let finderDesktop = FocusFacts(window: .absent, role: "AXGroup")
    let spotify = FocusFacts(window: .present, error: "AXFocusedUIElement AXError -25212")
    #expect(goldenGoose.verdict == .unknown)
    #expect(dia.verdict == .editable)
    #expect(finderDesktop.verdict == .notEditable)
    #expect(spotify.verdict == .unknown)
}

@Test func editableRolesAndEvidenceTakePriorityOverControlNames() {
    for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"] {
        #expect(FocusFacts(window: .present, role: role).verdict == .editable)
    }
    #expect(FocusFacts(window: .present, role: "AXGroup", subrole: "AXSearchField").verdict == .editable)
    #expect(FocusFacts(window: .present, role: "AXList", attributes: ["AXSelectedTextRange"]).verdict == .editable)
}

@Test func definiteControlsAndInconclusiveFocus() {
    for role in ["AXButton", "AXList", "AXTable", "AXOutline", "AXImage", "AXSlider", "AXToolbar"] {
        #expect(FocusFacts(window: .present, role: role, attributes: ["AXValue"]).verdict == .notEditable)
        #expect(FocusFacts(window: .present, role: role, attributes: ["AXSelectedText"]).verdict == .unknown)
    }
    #expect(FocusFacts(window: .present, role: "AXGroup").verdict == .unknown)
    #expect(FocusFacts(window: .present, role: "AXButton", error: "attribute names AXError -25204").verdict == .unknown)
    #expect(FocusFacts(window: .unknown, error: "AXFocusedWindow AXError -25205").verdict == .unknown)
}

@Test func pasteShortcutBuildsTwoTaggedEventsIgnoredByAnInProgressFnGesture() throws {
    let pair = try #require(PasteShortcut.events())
    var recognizer = HotkeyGestureRecognizer()
    _ = recognizer.handle(HotkeyEvent(.flagsChanged, code: 63, flags: HotkeyEvent.fnFlag, time: 1), active: true)
    for (event, type): (CGEvent, CGEventType) in [(pair.down, .keyDown), (pair.up, .keyUp)] {
        #expect(event.type == type)
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let marker = event.getIntegerValueField(.eventSourceUserData)
        #expect(code == 9)
        #expect(event.flags == .maskCommand)
        #expect(marker == HotkeyEvent.stenoSource)
        let simplified = HotkeyEvent(type == .keyDown ? .keyDown : .keyUp, code: code,
                                     flags: event.flags.rawValue, time: 1.1, source: marker)
        let decision = recognizer.handle(simplified, active: true)
        #expect(decision.intent == nil && !decision.swallow)
    }
    let release = HotkeyEvent(.flagsChanged, code: 63, flags: 0, time: 1.3)
    #expect(recognizer.handle(release, active: true).intent == .toggle)
}
