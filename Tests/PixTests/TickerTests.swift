import AppKit
import Testing
import AmbientCore
@testable import Pix

/// A ticker whose waits and clock the test controls.
@MainActor
final class TickerWaits {
    var delays: [Double] = []
    var works: [@MainActor () -> Void] = []
    var targets: [Double] = []
    var cancelled = 0
    var clock = 0.0
    lazy var ticker = Ticker(after: { delay, work in
        self.delays.append(delay)
        self.targets.append(self.clock + delay)
        self.works.append(work)
        return { self.cancelled += 1 }
    }, now: { self.clock })

    /// Delivers the latest wait, even if it was cancelled, with the clock at the time it was asked to fire, or `late` after it.
    func fire(late: Double = 0) {
        clock = max(clock, (targets.last ?? clock) + late)
        works.last?()
    }
}

@MainActor
@Test func theTickerWaitsForTheEarliestChangeOnly() {
    let waits = TickerWaits()
    var seen: [String] = []
    waits.ticker.loop("slow", every: 10, [(0.5, { seen.append("slow") })])
    waits.ticker.loop("fast", every: 4, [(0.5, { seen.append("fast") })])
    #expect(waits.delays == [5, 2])
    waits.fire()
    #expect(seen == ["fast"] && waits.delays == [5, 2, 3])  // slow is due at 5, 3 s after 2
    waits.fire()
    #expect(seen == ["fast", "slow"] && waits.delays.last == 1)  // fast again at 6
}

@MainActor
@Test func theTickerAsksForNothingWhileNothingIsRegistered() {
    let waits = TickerWaits()
    #expect(waits.delays.isEmpty)
    waits.ticker.loop("a", every: 2, [(0.5, {})])
    waits.ticker.remove("a")
    #expect(waits.cancelled == 1 && waits.delays.count == 1)
    waits.ticker.stop()
    #expect(waits.delays.count == 1)
}

@MainActor
@Test func changesDueWithinOneFrameLandInOneTransaction() {
    let waits = TickerWaits()
    waits.ticker.fps = 10
    var applied: [String] = []
    waits.ticker.loop("a", every: 10, [(0.5, { applied.append("a") })])
    waits.ticker.loop("b", every: 10, [(0.505, { applied.append("b") })])  // 0.05 s later: within a frame
    waits.ticker.loop("c", every: 10, [(0.52, { applied.append("c") })])  // 0.2 s later: its own wait
    waits.fire()
    #expect(Set(applied) == ["a", "b"])
    #expect(abs(waits.delays.last! - 0.2) < 1e-9)  // c, at 5.2, from 5.0
}

@MainActor
@Test func noTwoChangesLandCloserThanTheFrameRate() {
    let waits = TickerWaits()
    waits.ticker.fps = 10
    var applied: [Double] = []
    // One schedule with changes 0.02 s apart: the cap, not the schedule, spaces them.
    waits.ticker.loop("blink", every: 1, [(0.5, { applied.append(waits.clock) }), (0.52, { applied.append(waits.clock) })])
    for _ in 0..<2 { waits.fire() }
    #expect(applied.count == 2)
    #expect(applied[1] - applied[0] >= 0.1 - 1e-9)
}

@MainActor
@Test func aScheduleFasterThanTheCapStaysOnItsOwnGridInsteadOfFallingBehind() {
    let waits = TickerWaits()
    waits.ticker.fps = 10
    var applied: [Double] = []
    waits.ticker.loop("typing", every: 1.0 / 16, [(0, { applied.append(waits.clock) })])  // 16 changes a second, held to 10
    while waits.targets.last! < 2 {
        waits.fire()
    }
    #expect(applied.count >= 19 && applied.count <= 21, "about 10 a second: \(applied.count)")
    #expect(zip(applied, applied.dropFirst()).allSatisfy { $1 - $0 >= 0.1 - 1e-9 })
    // Each wait is no further ahead than a frame: the schedule isn't falling behind (it would be waiting for ever older changes).
    #expect(zip(waits.targets.dropFirst(), waits.targets).allSatisfy { $0 - $1 <= 0.1 + 1e-9 })
}

@MainActor
@Test func aChangeTheCapDelayedPastItsSuccessorStillLandsTheLatestState() {
    let waits = TickerWaits()
    waits.ticker.fps = 10
    var shown = "open"
    waits.ticker.loop("a", every: 10, [(0.5, { shown = "other" })])
    waits.ticker.loop("blink", every: 10, [(0.5, { shown = "shut" }), (0.52, { shown = "open" })])  // 0.02 s apart, the cap is 0.1
    waits.fire()
    waits.fire()
    #expect(shown == "open", "a skipped open must not leave the eyes shut")
}

@MainActor
@Test func registeringAKeyAgainReplacesItAndRemovingDropsIt() {
    let waits = TickerWaits()
    var seen: [String] = []
    waits.ticker.loop("a", every: 2, [(0.5, { seen.append("old") })])
    waits.ticker.loop("a", every: 4, [(0.5, { seen.append("new") })])
    #expect(waits.delays.last == 2)
    waits.fire()
    #expect(seen == ["new"])
    waits.ticker.remove("a")
    waits.fire()  // the cancelled wait is delivered anyway
    #expect(seen == ["new"])
}

@MainActor
@Test func aStoppedTickerAppliesNothingEvenIfACancelledWaitFires() {
    let waits = TickerWaits()
    var seen = 0
    waits.ticker.loop("a", every: 2, [(0.5, { seen += 1 })])
    let stale = waits.works[0]
    waits.ticker.stop()
    stale()
    #expect(seen == 0 && waits.cancelled == 1)
    waits.ticker.loop("a", every: 2, [(0.5, { seen += 1 })])  // starts fresh, from time 0
    #expect(waits.delays.last == 1)
    stale()
    #expect(seen == 0)
    waits.fire()
    #expect(seen == 1)
}

@MainActor
@Test func aNewFrameRateChangesTheNextWaitWithoutARebuild() {
    let waits = TickerWaits()
    waits.ticker.fps = 10
    var applied = 0
    waits.ticker.loop("blink", every: 1, [(0.5, { applied += 1 }), (0.52, { applied += 1 })])
    waits.fire()
    #expect(abs(waits.delays.last! - 0.1) < 1e-9)  // the second change waits out the frame
    waits.ticker.fps = 5
    #expect(abs(waits.delays.last! - 0.2) < 1e-9)
}

@MainActor
@Test func breathAndBlinkShowTodaysFramesAtTodaysTimesAndAreNotAnimations() throws {
    let waits = TickerWaits()
    waits.ticker.fps = 1000  // no cap to speak of: the times are the loops' own
    let playback = Playback(ticker: waits.ticker)
    let world = CALayer()
    playback.build(in: world, geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)), at: .desk, mood: .content)
    playback.run(.idle(.desk, .content))
    let pix = playback.pix
    let body = try #require(pix.sublayers?.first), face = try #require(pix.sublayers?.dropFirst().first)  // Playback.build's order
    func rise() -> Double { (body.value(forKeyPath: "transform.translation.y") as? Double) ?? .nan }
    let open = face.contentsRect
    let count = Art.faces.count
    let shut = CGRect(x: CGFloat(count - 1) / CGFloat(count), y: 0, width: 1 / CGFloat(count), height: 1)
    var time = 0.0
    var seen: [(time: Double, rise: Double, shut: Bool)] = []
    while time < 9.7 {
        time += waits.delays.last!
        waits.fire()
        seen.append((time, rise(), face.contentsRect == shut))
    }
    func state(at t: Double) -> (rise: Double, shut: Bool)? { seen.last { $0.time <= t + 1e-9 }.map { ($0.rise, $0.shut) } }
    #expect(state(at: 1.4)?.rise ?? 0 == 0 && state(at: 1.5)?.rise == 1 && state(at: 2.9)?.rise == 1 && state(at: 3.0)?.rise == 0)
    #expect(state(at: 3.0)?.shut == false && state(at: 0.31 * 9.7)?.shut == true && state(at: 0.326 * 9.7)?.shut == false)
    #expect(state(at: 0.78 * 9.7)?.shut == true && state(at: 0.795 * 9.7)?.shut == false)
    #expect(face.contentsRect == open)
    for layer in [pix, body, face] {
        #expect(layer.animation(forKey: "breath") == nil && layer.animation(forKey: "blink") == nil)
    }
    playback.run(.walk(to: .window))
    #expect(rise() == 0)  // walking doesn't breathe
    playback.stop()
    withExtendedLifetime(world) {}
}

@MainActor
@Test func theRoomsFrameRateReachesTheTickerWithoutARebuildAndStoppingSilencesIt() {
    let waits = TickerWaits()
    let composition = RoomComposition(effects: RoutineEffects(now: { Date(timeIntervalSince1970: 86400 + 12 * 3600) }, wake: { _, _ in {} }),
                                      timing: PlaybackTiming(transaction: { animations, _ in animations() }, after: { _, _ in {} }),
                                      ticker: waits.ticker)
    composition.build(in: CALayer(), geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)),
                      room: Room(spot: .couch, activity: .other, mood: .content, fps: 12))
    waits.ticker.remove("restingBody")  // the couch's own loops (tested in RestingLooksTests) would add waits of their own
    waits.ticker.remove("tv")
    for _ in 0..<2 { waits.fire() }  // the breath at 1.5 s, then the breath and the blink's shut eyes together at 3 s
    #expect(abs(waits.delays.last! - 0.1622) < 0.001)  // the eyes open 0.155 s later
    composition.update(to: Room(spot: .couch, activity: .other, mood: .content, fps: 3))
    #expect(abs(waits.delays.last! - 1.0 / 3) < 0.001)  // not sooner than a frame at the new rate
    let stale = waits.works.last!
    let asked = waits.delays.count
    composition.stop()
    stale()
    #expect(waits.delays.count == asked)
}

@MainActor
@Test func aKeyRegisteredMidWaitIsWaitedForFromTheClockAndTheOldLoopKeepsItsTime() {
    let waits = TickerWaits()
    var seen: [(String, Double)] = []
    waits.ticker.loop("breath", every: 3, [(0.5, { seen.append(("breath", waits.clock)) })])
    #expect(waits.delays == [1.5])
    waits.clock = 0.7  // 0.7 s into the wait
    waits.ticker.loop("blink", every: 10, [(0.1, { seen.append(("blink", waits.clock)) })])  // due at 0.7 + 1 = 1.7
    #expect(waits.delays.count == 1)  // not earlier than the wait it already has: that wait is kept
    waits.ticker.loop("tick", every: 10, [(0.05, { seen.append(("tick", waits.clock)) })])  // due at 0.7 + 0.5 = 1.2
    #expect(abs(waits.delays.last! - 0.5) < 1e-9)  // from the clock, not from the last fire
    waits.fire()
    #expect(seen.map(\.0) == ["tick"] && abs(seen[0].1 - 1.2) < 1e-9)
    waits.fire()
    #expect(seen.map(\.0) == ["tick", "breath"] && abs(seen[1].1 - 1.5) < 1e-9)  // at its original time
}

/// Two schedules due together, each dropping or replacing the other: whichever runs first, the other's collected change
/// never does (a Dictionary's order differs from one launch to the next, so neither test says which).
@MainActor
@Test(arguments: [false, true])
func aChangeThatRemovesOrReplacesAnotherScheduleDropsItsChangeFromTheSameBatch(replaces: Bool) {
    let waits = TickerWaits()
    var ran = 0
    for (key, other) in [("a", "b"), ("b", "a")] {
        waits.ticker.loop(key, every: 10, [(0.5, {
            ran += 1
            if replaces { waits.ticker.loop(other, every: 10, [(0.9, {})]) } else { waits.ticker.remove(other) }
        })])
    }
    waits.fire()
    #expect(ran == 1)
}

@MainActor
@Test func stoppingFromInsideAChangeLeavesNoCapOnTheNextStart() {
    let waits = TickerWaits()
    waits.ticker.fps = 1
    waits.ticker.loop("a", every: 10, [(0.5, { waits.ticker.stop() })])
    waits.fire()  // at 5 s
    waits.ticker.loop("b", every: 1, [(0.5, {})])
    #expect(waits.delays.last == 0.5)
}

@MainActor
@Test func aTickerFromPlaybacksTimingReadsItsClockToo() {
    var clock = 100.0
    var timing = PlaybackTiming.live
    timing.now = { clock }
    let ticker = Ticker(timing: timing)
    clock = 103
    #expect(ticker.time == 3)
}

@MainActor
@Test func aCycleThatNeverChangesDropsTheOlderScheduleUnderItsKey() {
    let ticker = TickerWaits().ticker
    ticker.cycle("a", every: 2, offset: 0, samples: 2, appearance: { $0 < 0.5 }) { _ in }
    #expect(ticker.has("a"))
    ticker.cycle("a", every: 2, offset: 0, samples: 2, appearance: { _ in true }) { _ in }
    #expect(!ticker.has("a"))
}

/// Real time, so only order and arrival are asserted: a loaded machine may be late, never early.
@MainActor
private func eventually(_ done: () -> Bool) async throws {
    for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    #expect(done())
}

@MainActor
@Test func theLiveTickerWaitFiresAgainAndAgainFromInsideItsOwnWork() async throws {
    let wait = try #require(PlaybackTiming.live.tickerAfter)
    var fired: [Int] = []
    _ = wait(0.01) {
        fired.append(1)
        _ = wait(0.01) { fired.append(2) }
    }
    try await eventually { fired == [1, 2] }
}

@MainActor
@Test func aCancelledOrReplacedLiveWaitNeverFiresAndAnOldCancelLeavesTheNewerWait() async throws {
    let wait = try #require(PlaybackTiming.live.tickerAfter)
    var fired: [String] = []
    let cancel = wait(0.01) { fired.append("cancelled") }
    cancel()
    try await Task.sleep(for: .milliseconds(50))
    #expect(fired.isEmpty)
    let old = wait(0.01) { fired.append("replaced") }
    _ = wait(0.05) { fired.append("new") }
    old()
    try await eventually { !fired.isEmpty }
    #expect(fired == ["new"])
}
