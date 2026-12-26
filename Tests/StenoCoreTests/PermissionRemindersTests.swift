import StenoCore
import Testing

@Test func aMissingPermissionIsExplainedOnceAndThenOnlyMentioned() {
    var reminders = PermissionReminders()
    let first = [reminders.remind(of: .microphone, granted: false), reminders.remind(of: .microphone, granted: false),
                 reminders.remind(of: .accessibility, granted: false), reminders.remind(of: .microphone, granted: false)]
    #expect(first == [.full, .brief, .full, .brief])

    // Turned on and lost again.
    let again = [reminders.remind(of: .microphone, granted: true), reminders.remind(of: .microphone, granted: false),
                 reminders.remind(of: .accessibility, granted: false)]
    #expect(again == [nil, .full, .brief])
}

private func delivered(_ reminder: Reminder?, skipped: Bool = false) -> [DictationSession.Effect] {
    var session = DictationSession()
    _ = session.handle(.toggle)
    _ = session.handle(.ready)
    _ = session.handle(.toggle)
    _ = session.handle(.recordingFinished(.init(file: .init(filePath: "/tmp/example.m4a"), duration: 4)))
    _ = session.handle(.transcribed("hello", cleanupEnabled: skipped))
    if skipped { _ = session.handle(.cleaned("hello", skipped: true)) }
    return session.handle(.delivered(pastePosted: false, blocked: reminder))
}

@Test func aDictationSaysWhenStenoMayNotPaste() {
    let full = Problem("Copied to clipboard and in Recent. steno isn't allowed to paste it.", missing: .accessibility)
    #expect(delivered(.full) == [.reset, .error(full.text, .accessibility)])
    #expect(delivered(.brief) == [.reset, .toast("Copied to clipboard, Accessibility is off")])
    #expect(delivered(nil) == [.reset, .toast("Copied to clipboard")])
    let skipped = Problem("Copied to clipboard and in Recent. steno isn't allowed to paste it. Cleanup skipped.", missing: .accessibility)
    #expect(delivered(.full, skipped: true) == [.reset, .error(skipped.text, .accessibility)])
    #expect(delivered(.brief, skipped: true) == [.reset, .toast("Copied to clipboard, Accessibility is off. Cleanup skipped.")])
}

@Test func aRecordingWithoutAMicrophoneSaysWhatToDo() {
    #expect(Problem.noMicrophone.page == .microphone)
    #expect(Problem.noMicrophone.text.hasSuffix("→ Microphone, then record again."))
}

@Test func aFinishedClipSaysWhereItIsAndWhatIsMissing() {
    func notice(_ delivery: ClipNotice.Delivery, _ words: ClipNotice.Words) -> ClipNotice { .init(delivery, length: "0:14", words: words) }
    #expect(notice(.pasted, .included) == .done("Pasted, 0:14"))
    #expect(notice(.copied(), .included) == .done("Copied, 0:14"))
    #expect(notice(.pasted, .none) == .done("Pasted, 0:14, no microphone"))
    #expect(notice(.downloaded, .none) == .done("Saved to Downloads, 0:14, no microphone"))
    #expect(notice(.pasted, .late) == .done("Pasted, 0:14. Your words will be on the clipboard"))
    #expect(notice(.copied(.brief), .included) == .done("Copied, 0:14, Accessibility is off"))
    #expect(notice(.copied(.full), .included) == .problem(Problem("Copied, 0:14. steno isn't allowed to paste it.", missing: .accessibility)))
    #expect(notice(.copied(.full), .late) == .problem(Problem("Copied, 0:14. steno isn't allowed to paste it. Your words will be on the clipboard.",
                                                              missing: .accessibility)))
    #expect(notice(.pasted, .failed("Offline")) == .problem(Problem("Copied without your words. Offline")))
    #expect(notice(.downloaded, .failed("Offline")) == .problem(Problem("Saved to Downloads, copied without your words. Offline")))
    let refused = Problem("The disk is full.")
    guard case .problem(let problem) = notice(.downloadFailed(refused), .none) else { Issue.record("Not a problem"); return }
    #expect(problem.text.hasSuffix("steno.\nThe disk is full.") && problem.page == nil)
}
