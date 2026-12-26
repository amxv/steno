import Testing
import StenoCore

private let start = ContinuousClock.now

@Test func aKeptValueIsGoneWhenItsWindowEnds() {
    var keep = BriefKeep<String>(for: .seconds(30))
    keep.keep("first", at: start)
    #expect(keep.holds(at: start + .seconds(29)))
    let early = keep.expire(at: start + .seconds(29))
    #expect(!early)
    #expect(!keep.holds(at: start + .seconds(30)))
    var late = keep
    let tooLate = late.take(at: start + .seconds(30))
    #expect(tooLate == nil)
    let expired = [keep.expire(at: start + .seconds(30)), keep.expire(at: start + .seconds(31))]
    #expect(expired == [true, false])
}

@Test func aTakenValueNoLongerExpires() {
    var keep = BriefKeep<String>(for: .seconds(30))
    keep.keep("first", at: start)
    let taken = [keep.take(at: start + .seconds(5)), keep.take(at: start + .seconds(6))]
    #expect(taken == ["first", nil])
    let expired = keep.expire(at: start + .seconds(40))
    #expect(!expired)
}

@Test func aSecondValueGetsItsOwnWindow() {
    var keep = BriefKeep<String>(for: .seconds(30))
    keep.keep("first", at: start)
    keep.keep("second", at: start + .seconds(20))
    let expired = keep.expire(at: start + .seconds(30))
    #expect(!expired)
    let taken = keep.take(at: start + .seconds(49))
    #expect(taken == "second")
}
