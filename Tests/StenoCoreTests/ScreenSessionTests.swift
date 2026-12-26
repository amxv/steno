import Foundation
import Testing
@testable import StenoCore

private func filming() -> ScreenSession {
    var session = ScreenSession()
    let counted = [session.start(), session.ready()]
    #expect(counted == [true, true])
    return session
}

@Test(arguments: [ScreenSession.Ending.clip, .download, .discard])
func onlyTheFirstWayToEndARecordingCounts(first: ScreenSession.Ending) {
    var session = filming()
    let counted = [session.end(first), session.end(first), session.end(.clip), session.end(.download), session.end(.discard)]
    #expect(counted == [true, false, false, false, false])
    session.ended()
    #expect(session.state == .saving && session.ending == first)
}

@Test func aLateClickNeitherStartsNorDiscardsARecording() {
    var idle = ScreenSession()
    let early = [idle.end(.clip), idle.end(.download), idle.end(.discard)]
    #expect(early == [false, false, false])
    #expect(idle == ScreenSession())

    // The recorder reached its limit, and the click came while the clip is transcribed.
    var over = filming()
    over.ended()
    let late = over.end(.discard)
    #expect(!late)
    #expect(over.state == .saving && over.ending == .clip)
}

@Test func aRecordingDiscardedWhileStartingDoesNotBecomeReady() {
    var session = ScreenSession()
    let counted = [session.start(), session.start(), session.end(.discard), session.ready()]
    #expect(counted == [true, false, true, false])
    session.ended()
    #expect(session.state == .saving && session.ending == .discard)
}

@Test func theNextRecordingEndsAsAClipAgain() {
    var session = filming()
    let discarded = session.end(.discard)
    session.reset()
    let started = session.start()
    session.ended()
    #expect(discarded && started)
    #expect(session.ending == .clip)
}

@Test func theMicrophoneSwitchesAsOftenAsTheUserLikesAndStartsOn() {
    var session = filming()
    #expect(session.microphone == .on)
    var seen: [ScreenSession.Microphone] = []
    for _ in 0..<5 {
        let problem = session.switchMicrophone { _ in true }
        #expect(problem == nil)
        seen.append(session.microphone)
    }
    #expect(seen == [.off, .on, .off, .on, .off])

    // Off doesn't get in the way of any ending, and doesn't last into the next recording.
    for ending in [ScreenSession.Ending.clip, .download, .discard] {
        var ended = session
        let counted = ended.end(ending)
        let late = ended.switchMicrophone { _ in
            Issue.record("Nothing is switched once the recording ends")
            return true
        }
        #expect(counted && late == nil)
        #expect(ended.microphone == .off)
        ended.reset()
        let next = [ended.start(), ended.ready()]
        #expect(next == [true, true] && ended.microphone == .on)
    }
}

@Test func withoutAccessThereIsNothingToSwitch() {
    var session = ScreenSession()
    let send: (Bool) -> Bool = { _ in
        Issue.record("There is no microphone to switch")
        return true
    }
    let idle = session.switchMicrophone(send)
    let started = session.start()
    let starting = session.switchMicrophone(send)
    let ready = session.ready(hasMicrophone: false)
    let recording = session.switchMicrophone(send)
    #expect(started && ready && idle == nil && starting == nil && recording == nil)
    #expect(session.microphone == .noAccess)
}

@Test func aSwitchTheRecorderDidNotTakeIsAProblemAndChangesNothing() throws {
    var session = filming()
    let control = RecorderControl()
    try control.input.fileHandleForReading.close()
    let off = session.switchMicrophone { control.setMicrophone(on: $0, at: 1) }
    #expect(off?.text.contains("still recording you") == true)
    #expect(session.microphone == .on)

    var muted = filming()
    _ = muted.switchMicrophone { _ in true }
    let on = muted.switchMicrophone { control.setMicrophone(on: $0, at: 2) }
    #expect(on?.text.contains("still off") == true)
    #expect(muted.microphone == .off)
}

@Test func theMomentHasADecimalPointInEveryLanguage() throws {
    let before = String(cString: setlocale(LC_NUMERIC, nil))
    defer { setlocale(LC_NUMERIC, before) }
    try #require(setlocale(LC_NUMERIC, "de_DE.UTF-8") != nil)
    #expect(String(format: "%.1f", locale: Locale(identifier: "de_DE"), 12.5) == "12,5")
    #expect(RecorderControl.line(microphone: false, at: 1_234_567.5) == "microphone off 1234567.500000\n")
}

@Test func theRecorderIsToldTheMomentOfEachSwitch() throws {
    let control = RecorderControl()
    let sent = [control.setMicrophone(on: false, at: 12.5), control.setMicrophone(on: true, at: 13.25)]
    #expect(sent == [true, true])
    #expect(control.input.fileHandleForReading.availableData == Data("microphone off 12.500000\nmicrophone on 13.250000\n".utf8))
    // A recorder that is gone is no reason to end steno.
    try control.input.fileHandleForReading.close()
    let late = control.setMicrophone(on: false, at: 14)
    #expect(!late)
}
