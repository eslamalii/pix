import AppKit
import Testing
import AmbientCore
@testable import Pix

@MainActor
private final class PlaybackWaits {
    var transactions: [@MainActor () -> Void] = []
    var beats: [@MainActor () -> Void] = []
    var cancelled = 0
    var finiteFlightsInTransaction = 0
    var host: CALayer?

    var timing: PlaybackTiming {
        PlaybackTiming(transaction: { animations, completion in
            animations()
            self.transactions.append(completion)
            self.finiteFlightsInTransaction = self.host?.sublayers?.filter {
                ($0.animation(forKey: "flight")?.repeatCount ?? .infinity).isFinite
            }.count ?? 0
        }, after: { _, work in
            self.beats.append(work)
            return { self.cancelled += 1 }
        })
    }
}

@MainActor
private func playing(_ waits: PlaybackWaits, at spot: Spot = .window, ticks: TickerWaits? = nil, art: ArtFiles = ArtFiles()) -> (Playback, CALayer) {
    // The ticker waits on its own, so `waits` keeps counting only the steps' own beats and cancellations.
    let playback = Playback(timing: waits.timing, ticker: ticks?.ticker ?? Ticker(after: { _, _ in {} }, now: { 0 }), art: art)
    let world = CALayer(), geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    world.position.x = geometry.scroll(for: spot)  // as the Room composition starts it: showing the start Spot's strip
    playback.build(in: world, geometry: geometry, at: spot, mood: .content)
    waits.host = playback.pix
    return (playback, world)
}

@MainActor
@Test func interruptedWalkCannotCompleteItsReplacement() throws {
    let waits = PlaybackWaits(), ticks = TickerWaits()
    let (playback, world) = playing(waits, ticks: ticks)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.stroll(to: .left))
    let stale = try #require(ticks.works.last)
    #expect(ticks.ticker.has("strollSteps"))
    playback.run(.moment(.reaction(.wave)))
    #expect(!ticks.ticker.has("strollSteps") && !ticks.ticker.has("strollBody") && !ticks.ticker.has("strollBounce"))
    let replacement = try #require(waits.transactions.last)
    ticks.clock += 100
    stale()  // a wait that was cancelled but fires anyway
    #expect(finished == 0)
    replacement()
    replacement()
    #expect(finished == 1)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func relookKeepsWalkAndItsCompletion() throws {
    let waits = PlaybackWaits(), ticks = TickerWaits()
    let (playback, world) = playing(waits, ticks: ticks)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.stroll(to: .left))
    playback.run(.relook(.sleepy))
    #expect(playback.step == .stroll(to: .left))
    #expect(ticks.ticker.has("strollSteps") && waits.transactions.isEmpty)
    while ticks.ticker.has("strollSteps") { ticks.fire() }
    #expect(finished == 1)
    ticks.fire()
    #expect(finished == 1)
    withExtendedLifetime(world) {}
}

/// One of the record's two glints: a point in the room, not a drawing.
private func isGlint(_ layer: CALayer) -> Bool { layer.bounds.size == CGSize(width: 1, height: 1) && layer.backgroundColor != nil }

@MainActor
@Test func relookInTheMusicCornerKeepsTheRecordSpinning() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .musicCorner)
    playback.run(.idle(.musicCorner, .content))
    playback.run(.relook(.sleepy, at: .musicCorner))
    #expect(world.sublayers?.filter(isGlint).count == 2)  // the glints run on the ticker, not on "turn"
    #expect(playback.step == .idle(.musicCorner, .content))
}

@MainActor
@Test func stoppingPlaybackInvalidatesDelayedAndAnimationCallbacks() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.walk(to: .desk))  // a Spot walk: Core Animation's, with a completion to go stale
    let oldWalk = try #require(waits.transactions.last)
    playback.run(.stop(at: .left, body: nil))
    let oldBeat = try #require(waits.beats.last)
    playback.stop()
    oldWalk()
    oldBeat()
    #expect(finished == 0)
    #expect(waits.transactions.count == 1)
    #expect(waits.cancelled == 1)
    #expect(playback.pix.superlayer == nil)
    #expect(playback.pix.animationKeys()?.isEmpty != false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func momentEffectsJoinFiniteTransactionAndClearOnInterruption() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits)
    playback.run(.moment(.reaction(.pet)))
    #expect(waits.finiteFlightsInTransaction == 3)
    #expect(playback.pix.sublayers?.filter { $0.animation(forKey: "flight") != nil }.count == 3)
    playback.run(.idle(.window, .content))
    #expect(playback.pix.sublayers?.contains { $0.animation(forKey: "flight") != nil } == false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func aMomentAtTheMusicCornerKeepsTheSpinningRecordAndClearsOnStop() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    playback.run(.idle(.musicCorner, .content))
    let glints = world.sublayers?.filter(isGlint) ?? []
    #expect(glints.count == 2)
    playback.run(.moment(.reaction(.pet)))
    #expect(glints.allSatisfy { $0.superlayer === world })
    #expect(playback.pix.sublayers?.filter { $0.animation(forKey: "flight") != nil }.count == 3)
    playback.stop()
    #expect(world.sublayers?.isEmpty != false)
}

@MainActor
@Test func interruptedStrollStopCannotStartItsRemainingBody() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.stop(at: .right, body: "stretch"))
    let initialBeat = try #require(waits.beats.last)
    initialBeat() // The initial beat ends and the glance starts.
    let glanceDone = try #require(waits.transactions.last)
    playback.run(.moment(.reaction(.wave)))
    let momentDone = try #require(waits.transactions.last)
    glanceDone()
    #expect(waits.transactions.count == 2) // No obsolete stretch starts.
    momentDone()
    #expect(finished == 1)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func aZeroDistanceWalkFinishesOnceWithoutStartingATransaction() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.walk(to: .desk))
    #expect(finished == 1)
    #expect(waits.transactions.isEmpty)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func frameCapKeepsFiniteCompletionAndRejectsItAfterInterruption() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits)
    defer { playback.stop() }
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.walk(to: .desk))
    let walkDone = try #require(waits.transactions.last)
    playback.fps = 6
    #expect(waits.transactions.count == 1)
    #expect(playback.pix.animation(forKey: "slide-position.x")?.preferredFrameRateRange.maximum == 12)
    walkDone()
    walkDone()
    #expect(finished == 1)
    playback.run(.moment(.reaction(.wave)))
    let momentDone = try #require(waits.transactions.last)
    #expect(playback.pix.sublayers?.contains { $0.animation(forKey: "frames")?.preferredFrameRateRange.maximum == 6 } == true)
    playback.fps = 10
    #expect(waits.transactions.count == 2)
    playback.run(.idle(.couch, .content))  // the couch's resting body is the ticker's, not a Core Animation loop
    momentDone()
    #expect(finished == 1)
    #expect(playback.pix.sublayers?.contains { $0.animation(forKey: "frames") != nil } == false)  // the couch's body is the ticker's now
    withExtendedLifetime(world) {}
}

@MainActor
@Test func aWalkBackFromAnotherStripScrollsTheRoomToIt() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .window)
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    playback.run(.walkBack(to: .desk))
    let slide = world.animation(forKey: "slide-position.x") as? CABasicAnimation
    #expect(slide?.toValue as? CGFloat == geometry.scroll(for: .desk))
    #expect(slide?.duration == playback.pix.animation(forKey: "slide-position.x")?.duration)
    #expect(world.position.x == geometry.scroll(for: .desk))
}

@MainActor
@Test func anErrandWalkOnOneStripDoesNotScrollTheRoom() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    playback.run(.errand(.switchLamp))
    #expect(playback.pix.animation(forKey: "slide-position.x") != nil)
    #expect(world.animation(forKey: "slide-position.x") == nil)
    #expect(world.position.x == RoomGeometry(barWidth: CGFloat(Art.stripWidth)).scroll(for: .desk))
}

@MainActor
@Test func theTourWalkToTheWindowPerchScrollsTheRoomToTheWindowStrip() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    playback.run(.tourWalk(perch: 3))
    let stand = geometry.occasionStand(perch: 3, from: geometry.rest(at: .desk).x)
    let slide = playback.pix.animation(forKey: "slide-position.x") as? CABasicAnimation
    #expect(slide?.toValue as? CGFloat == stand.x)
    #expect(world.position.x == geometry.scroll(toStripAt: stand.x))
    #expect(playback.step == .tourWalk(perch: 3))
}

@MainActor
@Test func placingAnOccasionPropFacesThePerchPlaysSwitchOnceAndFinishes() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.pix.position.x = geometry.occasionStand(perch: 0, from: geometry.rest(at: .desk).x).x
    playback.run(.placeOccasionProp(perch: 0))
    #expect(playback.step == .placeOccasionProp(perch: 0))
    let frames = playback.pix.sublayers?.compactMap { $0.animation(forKey: "frames") as? CAKeyframeAnimation }.first
    #expect(frames?.repeatCount == 1)
    #expect(CATransform3DEqualToTransform(playback.pix.transform, facingLeft))  // it came from the right of the Perch's middle
    let done = try #require(waits.transactions.last)
    done()
    done()
    #expect(finished == 1)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func aWalkOnTheDeskStripRecoversTheRoomAfterACrossStripWalkWasCutShort() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    playback.run(.walk(to: .window))  // the Room is now headed for the window strip
    playback.pix.position.x = geometry.rest(at: .desk).x  // cut short while Pix is still on the desk strip
    playback.run(.walk(to: .couch))
    #expect(world.position.x == geometry.scroll(for: .couch))
}

@MainActor
@Test func aFidgetPlaysItsLookOnceAndThenFinishes() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .window)
    var finished = 0
    playback.onFinished = { finished += 1 }
    let before = waits.transactions.count
    playback.run(.fidget(.wave))
    #expect(waits.transactions.count == before + 1)  // the Look's body plays as one finite transaction
    #expect(finished == 0)
    let bodyEnds = try #require(waits.transactions.last)
    bodyEnds()
    bodyEnds()
    #expect(finished == 1)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func theTourWalkToTheWindowPerchBringsTheWindowsSkyLifeIntoView() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    var shown: [Bool] = []
    playback.showSkyLife = { shown.append($0) }
    playback.run(.tourWalk(perch: 0))  // the bookcase, on the desk strip
    #expect(shown.isEmpty)
    playback.run(.tourWalk(perch: 3))  // the windowsill
    #expect(shown == [true])
    withExtendedLifetime(world) {}
}

/// What lets OccasionDrawings shine only the glows in view.
@MainActor
@Test func playbackSaysWhereTheRoomRestsScrolledToAndNilWhileItScrolls() {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits, at: .desk)
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    var scrolls: [CGFloat?] = []
    playback.onScroll = { scrolls.append($0) }
    playback.run(.pastime(.gaze))  // found at the window: no walk there
    #expect(scrolls == [geometry.scroll(for: .window)])
    playback.run(.walk(to: .desk))
    #expect(scrolls == [geometry.scroll(for: .window), nil])
    playback.run(.idle(.desk, .content))
    #expect(scrolls.last == geometry.scroll(for: .desk))
    withExtendedLifetime(world) {}
}

// MARK: - The Stroll on the ticker

/// Pix's own art, from the repository: the tests' bundle has none, and a walk of one frame has no legs to time.
private let repoArt = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Art")

/// A Stroll's walk from the window, on a ticker whose clock the test controls.
@MainActor
private final class StrollScene {
    let waits = PlaybackWaits(), ticks = TickerWaits()
    let playback: Playback
    let world: CALayer
    let from: CGFloat
    let to: CGFloat
    var finished = 0

    init(fps: Int) {
        ticks.ticker.fps = fps
        (playback, world) = playing(waits, ticks: ticks, art: ArtFiles(classicFolder: repoArt))
        playback.fps = fps
        from = playback.pix.position.x
        to = RoomGeometry(barWidth: CGFloat(Art.stripWidth)).strollEnd(.left)
        playback.onFinished = { [unowned self] in finished += 1 }
        playback.run(.stroll(to: .left))
    }

    /// Fires waits (the walk's frames and bounce are due between its steps) until Pix has moved or arrived.
    func nextStep() {
        let before = x
        while walking && x == before { ticks.fire() }
    }

    var walking: Bool { ticks.ticker.has("strollSteps") }
    var x: CGFloat { playback.pix.position.x }
    var body: CALayer { playback.pix.sublayers![0] }
    var frame: Int { Int((body.contentsRect.minX / body.contentsRect.width).rounded()) }
}

@MainActor
@Test(arguments: [12, 10, 6])
func theStrollMovesOnePointAStepAtThePaceTheFpsAllows(fps: Int) {
    let scene = StrollScene(fps: fps)
    let pace = Double(fps), length = abs(scene.to - scene.from)
    var steps = 0, last = scene.x
    while scene.walking {
        scene.nextStep()
        steps += 1
        // The ticker applies what is due within a frame of its earliest wait, and waits out the cap, so a step lands
        // within a frame either side of its time.
        let due = Double(steps) / pace
        #expect(abs(scene.ticks.clock - due) < 1 / pace + 1e-6, "step \(steps) is due at \(due)")
        #expect(abs(abs(scene.x - last) - min(1, length - CGFloat(steps - 1))) < 1e-6)  // a whole point, bar the last fraction
        #expect(scene.finished == (scene.walking ? 0 : 1))
        last = scene.x
    }
    #expect(steps == Int(length.rounded(.up)) && scene.x == scene.to)
    scene.ticks.fire()
    #expect(scene.finished == 1)
}

/// Real timers fire a few ms late; at 10 and 6 fps a step is due once per cap, so lateness must not pile up.
@MainActor
@Test(arguments: [30, 10, 6])
func aStrollOnLateTimersNeverSkipsAPoint(fps: Int) {
    let scene = StrollScene(fps: fps)
    var last = scene.x, longest: CGFloat = 0
    while scene.walking {
        scene.ticks.fire(late: 0.004)
        longest = max(longest, abs(scene.x - last))
        last = scene.x
    }
    #expect(longest <= 1 + 1e-6)
    #expect(scene.x == scene.to && scene.finished == 1)
}

@MainActor
@Test func theStrollsWalkBodyAndFootstepBounceStepWithItOnTheTicker() {
    let scene = StrollScene(fps: 12)
    let frames = Int((1 / scene.body.contentsRect.width).rounded())
    var visited = Set<Int>(), ups = 0, wasUp = false
    while scene.ticks.clock < 3 && scene.walking {
        scene.ticks.fire()
        visited.insert(scene.frame)
        let up = scene.playback.pix.position.y == px(Art.floor) + 1
        if up && !wasUp { ups += 1 }
        wasUp = up
    }
    #expect(visited.count == frames && ups >= 2)
    #expect(scene.body.animation(forKey: "frames") == nil && scene.playback.pix.animation(forKey: "bounce") == nil)
}

@MainActor
@Test func theStrollsWalkBodyAndBounceKeepTheArtSpeedWhenTheCapAllows() {
    let scene = StrollScene(fps: 1000)
    let frames = Int((1 / scene.body.contentsRect.width).rounded()), rate = Art.fps(of: "walk")
    var ups: [Double] = [], wasUp = false
    while scene.ticks.clock < 2 && scene.walking {
        scene.ticks.fire()
        let time = scene.ticks.clock, up = scene.playback.pix.position.y == px(Art.floor) + 1
        #expect(scene.frame == Int(time * rate + 1e-9) % frames, "frame at \(time)")
        if up && !wasUp { ups.append(time) }
        wasUp = up
    }
    // A footstep is half the walk cycle, and Pix is up for the last third of it, as `bounce(stepEvery:)` has it.
    let step = Double(frames) / 2
    #expect(ups.count >= 3 && ups.allSatisfy { abs(($0 * rate).truncatingRemainder(dividingBy: step) - step * 2 / 3) < 1e-6 })
}

/// The walk body's lap on the ticker, averaged over several so the cap's one-frame grouping evens out.
@MainActor
private func walkLap(_ scene: StrollScene, laps: Int = 5) throws -> Double {
    var starts: [Double] = [], last = scene.frame
    while starts.count <= laps && scene.walking {
        scene.ticks.fire()
        if scene.frame < last { starts.append(scene.ticks.clock) }
        last = scene.frame
    }
    try #require(starts.count == laps + 1)
    return (starts[laps] - starts[0]) / Double(laps)
}

/// The walk's lap at the art speed.
@MainActor
private func artLap(_ scene: StrollScene) -> Double { Double(Int((1 / scene.body.contentsRect.width).rounded())) / Art.fps(of: "walk") }

@MainActor
@Test(arguments: [10, 6])
func aSlowerStrollSlowsItsLegsWithIt(fps: Int) throws {
    let scene = StrollScene(fps: fps)
    let expected = artLap(scene) * 12 / Double(fps)
    let lap = try walkLap(scene)
    #expect(abs(lap - expected) < 1 / Double(fps) / 5 + 1e-6, "\(lap) for \(expected)")
}

@MainActor
@Test func aStrollThatLosesTheChargerMidWaySlowsItsLegsFromTheFloor() throws {
    let scene = StrollScene(fps: 30)
    for _ in 0..<20 { scene.nextStep() }
    while scene.playback.pix.position.y == px(Art.floor) { scene.ticks.fire() }  // mid-bounce, Pix up
    scene.playback.fps = 6
    scene.ticks.ticker.fps = 6
    #expect(scene.playback.pix.position.y == px(Art.floor))
    let lap = try walkLap(scene)
    #expect(abs(lap - artLap(scene) * 2) < 1.0 / 30 + 1e-6, "\(lap) for \(artLap(scene) * 2)")
}

@MainActor
@Test func theStrollsWalkLeavesNoEndlessAnimationOnPixOrItsBody() {
    let scene = StrollScene(fps: 12)
    for layer in [scene.playback.pix] + (scene.playback.pix.sublayers ?? []) {
        #expect((layer.animationKeys() ?? []).allSatisfy { layer.animation(forKey: $0)?.repeatCount.isFinite == true })
    }
    #expect(scene.playback.pix.animation(forKey: "slide-position.x") == nil && scene.waits.transactions.isEmpty)
    #expect(scene.walking && scene.ticks.ticker.has("strollBody") && scene.ticks.ticker.has("strollBounce"))
}

@MainActor
@Test func aMomentMidStrollDropsTheWalkFromTheTickerAndAStaleStepNeverFinishesTheReplacement() throws {
    let scene = StrollScene(fps: 12)
    for _ in 0..<30 { scene.nextStep() }
    let stood = scene.x, stale = try #require(scene.ticks.works.last)
    scene.playback.run(.moment(.reaction(.wave)))
    #expect(scene.x == stood && scene.playback.pix.position.y == px(Art.floor))
    for key in ["strollSteps", "strollBody", "strollBounce"] { #expect(!scene.ticks.ticker.has(key)) }
    scene.ticks.clock += 100
    stale()
    #expect(scene.x == stood && scene.finished == 0)
    let momentDone = try #require(scene.waits.transactions.last)
    momentDone()
    #expect(scene.finished == 1)
}

@MainActor
@Test func aSecondStrollWalkContinuesFromWherePixStands() {
    let scene = StrollScene(fps: 12)
    for _ in 0..<24 { scene.nextStep() }
    let stood = scene.x
    scene.playback.run(.stroll(to: .right))
    #expect(scene.x == stood)
    scene.nextStep()
    #expect(abs(scene.x - stood) == 1)
}

private let windowLook = RestLook(spot: .window, mood: .content)

/// The last step drops the bounce from the ticker: a bounce due with it must not run after and leave Pix in the air.
@MainActor
@Test(arguments: [6, 10])
func aFinishedStrollLeavesPixOnTheFloorWhenTheStopStartsAtOnce(fps: Int) {
    // Every start a point apart, so the last step meets every phase of the bounce.
    for end in [WindowEnd.left, .right] {
        for shift in 0..<12 {
            let scene = StrollScene(fps: fps)
            scene.playback.onFinished = { [unowned scene] in scene.playback.run(.stop(at: end, body: nil, windowLook)) }
            scene.playback.pix.position.x += CGFloat(shift)
            scene.playback.run(.stroll(to: end))
            while scene.walking { scene.ticks.fire() }
            #expect(scene.playback.pix.position.y == px(Art.floor), "\(end), \(shift) points over")
        }
    }
}

/// Only a committed layer tree has a presentation that lags the model, so this one is hosted in a window.
@MainActor
@Test func theStopAfterAStrollStandsWhereTheStrollEnded() {
    _ = NSApplication.shared
    let scene = StrollScene(fps: 12)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 30), styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView!.wantsLayer = true
    window.contentView!.layer!.addSublayer(scene.world)
    window.orderFront(nil)
    defer { window.close() }
    func commit() {
        CATransaction.flush()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.001))
    }
    commit()
    #expect(scene.playback.pix.presentation() != nil, "the tree isn't committed: this test would prove nothing")
    scene.playback.onFinished = { [unowned scene] in scene.playback.run(.stop(at: .left, body: nil, windowLook)) }
    while scene.walking {
        scene.nextStep()
        commit()
    }
    #expect(scene.x == scene.to)
}

@MainActor
@Test(arguments: [10, 6])
func aStrollThatLosesTheChargerMidWayStillMovesAPointAStepAndArrivesOnce(fps: Int) {
    let scene = StrollScene(fps: 30)
    for _ in 0..<20 { scene.nextStep() }
    scene.playback.fps = fps
    scene.ticks.ticker.fps = fps
    var last = scene.x
    while scene.walking {
        scene.nextStep()
        #expect(abs(scene.x - last) <= 1 + 1e-6)
        last = scene.x
    }
    scene.ticks.fire()
    #expect(scene.finished == 1 && scene.x == scene.to)
}

@MainActor
@Test func aStrollThatGetsTheChargerMidWaySpeedsUp() {
    let scene = StrollScene(fps: 6)
    for _ in 0..<20 { scene.nextStep() }
    scene.playback.fps = 30
    scene.ticks.ticker.fps = 30
    let start = scene.ticks.clock, from = scene.x
    for _ in 0..<60 { scene.nextStep() }
    #expect(abs(abs(scene.x - from) - 60) < 1e-6)
    #expect(abs(scene.ticks.clock - start - 5) < 0.1, "12 points a second: \(scene.ticks.clock - start)")
    while scene.walking { scene.nextStep() }
    #expect(scene.finished == 1 && scene.x == scene.to)
}
