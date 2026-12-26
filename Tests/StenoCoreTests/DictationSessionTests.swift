import Foundation
import Testing
import StenoCore

private let file = URL(filePath: "/tmp/example.m4a")

private func recording() -> DictationSession {
    var session = DictationSession()
    #expect(session.handle(.toggle) == [.prepare])
    #expect(session.handle(.ready) == [.startRecording])
    #expect(session.state == .recording)
    return session
}

private func transcribing() -> DictationSession {
    var session = recording()
    let audio = RecordedAudio(file: file, duration: 0.3)
    #expect(session.handle(.toggle) == [.stopRecording])
    #expect(session.handle(.recordingFinished(audio)) == [.transcribe(audio)])
    return session
}

@Test func dictationCompletesOnce() {
    var session = transcribing()
    #expect(session.handle(.toggle) == [.pulse])
    #expect(session.state == .transcribing)
    #expect(session.handle(.transcribed("hello", cleanupEnabled: false)) == [.deliver("hello")])
    #expect(session.handle(.delivered(pastePosted: false)) == [.reset, .toast("Copied to clipboard")])
    #expect(session.handle(.delivered(pastePosted: false)).isEmpty)
    #expect(session.state == .idle)
}

@Test func successfulPasteDismissesHUDWithoutAToast() {
    var session = transcribing()
    _ = session.handle(.transcribed("hello", cleanupEnabled: false))
    #expect(session.handle(.delivered(pastePosted: true)) == [.reset])
    #expect(session.state == .idle)
}

@Test func cleanupCanBeCancelledAndFailureStillDeliversText() {
    var session = transcribing()
    #expect(session.handle(.transcribed("hello", cleanupEnabled: true)) == [.clean("hello")])
    #expect(session.state == .cleaning)
    #expect(session.handle(.toggle) == [.pulse])
    var cancelled = session
    #expect(cancelled.handle(.cancel) == [.keepCancelled, .reset])
    #expect(cancelled.handle(.cleaned("late", skipped: false)).isEmpty)
    var success = session
    #expect(success.handle(.cleaned("Hello.", skipped: false)) == [.deliver("Hello.")])
    #expect(success.handle(.delivered(pastePosted: true)) == [.reset])
    #expect(session.handle(.cleaned("hello", skipped: true)) == [.deliver("hello")])
    #expect(session.handle(.delivered(pastePosted: true)) == [.reset, .toast("Cleanup skipped")])
}

@Test func discardsShortEmptyAndFailedDictations() {
    var session = recording()
    _ = session.handle(.toggle)
    #expect(session.handle(.recordingFinished(.init(file: file, duration: 0.29))) == [.reset])
    session = transcribing()
    #expect(session.handle(.transcribed("", cleanupEnabled: false)) == [.reset, .toast("Didn't catch that")])
    session = transcribing()
    #expect(session.handle(.failure("Unavailable")) == [.reset, .error("Unavailable")])
    #expect(session.state == .idle)
}

@Test func automaticStopMatchesMenuStop() {
    for event in [DictationSession.Event.limitReached, .deviceChanged] {
        var session = recording()
        #expect(session.handle(event) == [.stopRecording])
        #expect(session.handle(event).isEmpty)
        let audio = RecordedAudio(file: file, duration: 600)
        #expect(session.handle(.recordingFinished(audio)) == [.transcribe(audio)])
    }
}

@Test func failedRecordingCanBeRetriedUntilTranscribedOrReplaced() {
    let audio = RecordedAudio(file: file, duration: 0.3)
    var session = transcribing()
    _ = session.handle(.failure("Offline"))
    #expect(session.recordingForRetry == audio)
    #expect(session.handle(.retry) == [.transcribe(audio)])
    #expect(session.state == .transcribing)
    _ = session.handle(.failure("Offline again"))

    var retry = session
    #expect(retry.handle(.retry) == [.transcribe(audio)])
    _ = retry.handle(.transcribed("hello", cleanupEnabled: false))
    #expect(retry.recordingForRetry == nil)

    _ = session.handle(.toggle)
    #expect(session.recordingForRetry == audio)
    _ = session.handle(.ready)
    #expect(session.recordingForRetry == nil)
}

@Test func cancelHandlesEveryStateAndDropsLateResults() {
    var idle = DictationSession()
    #expect(idle.handle(.cancel).isEmpty)
    var preparing = DictationSession()
    _ = preparing.handle(.toggle)
    var stopping = recording()
    _ = stopping.handle(.toggle)
    var delivering = transcribing()
    _ = delivering.handle(.transcribed("hi", cleanupEnabled: false))
    #expect(preparing.handle(.cancel) == [.reset])
    for var session in [recording(), stopping, transcribing(), delivering] {
        #expect(session.handle(.cancel) == [.keepCancelled, .reset])
        #expect(session.recordingForRetry == nil)
        #expect(session.state == .idle)
        #expect(session.handle(.transcribed("late", cleanupEnabled: false)).isEmpty)
        #expect(session.handle(.ready).isEmpty)
    }
}

@Test func aRecoveredDictationIsCopiedAndNeverPasted() {
    let audio = RecordedAudio(file: file, duration: 4)
    var session = transcribing()
    _ = session.handle(.cancel)
    #expect(session.handle(.recover(audio)) == [.transcribe(audio)])
    var plain = session
    #expect(plain.handle(.transcribed("hello", cleanupEnabled: false)) == [.copy("hello")])
    #expect(session.handle(.transcribed("hello", cleanupEnabled: true)) == [.clean("hello")])
    #expect(session.handle(.cleaned("Hello.", skipped: false)) == [.copy("Hello.")])
    #expect(session.handle(.delivered(pastePosted: false)) == [.reset, .toast("Copied to clipboard")])

    // The next dictation is pasted again.
    _ = session.handle(.toggle)
    _ = session.handle(.ready)
    _ = session.handle(.toggle)
    _ = session.handle(.recordingFinished(audio))
    #expect(session.handle(.transcribed("next", cleanupEnabled: false)) == [.deliver("next")])
}

@Test func aFailedRecoveryWaitsForRetryAndACancelledOneIsKeptAgain() {
    let audio = RecordedAudio(file: file, duration: 4)
    var session = DictationSession()
    _ = session.handle(.recover(audio))
    var cancelled = session
    #expect(cancelled.handle(.cancel) == [.keepCancelled, .reset])
    #expect(session.handle(.failure("Offline")) == [.reset, .error("Offline")])
    #expect(session.recordingForRetry == audio)
    #expect(session.handle(.retry) == [.transcribe(audio)])
    #expect(session.handle(.transcribed("hello", cleanupEnabled: false)) == [.copy("hello")])
}

@Test func recoveryNeitherInterruptsADictationNorReplacesOneWaitingForRetry() {
    let audio = RecordedAudio(file: URL(filePath: "/tmp/other.m4a"), duration: 4)
    var busy = recording()
    #expect(busy.handle(.recover(audio)).isEmpty)
    #expect(busy.state == .recording)
    var failed = transcribing()
    _ = failed.handle(.failure("Offline"))
    #expect(failed.handle(.recover(audio)).isEmpty)
    #expect(failed.recordingForRetry?.file == file)
}

@Test func aCancelledAudioMessageIsNotKept() {
    var session = DictationSession()
    _ = session.handle(.toggleAudio)
    _ = session.handle(.ready)
    #expect(session.handle(.cancel) == [.reset])
}
