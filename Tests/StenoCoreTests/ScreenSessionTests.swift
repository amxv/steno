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
