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
private func playing(_ waits: PlaybackWaits, at spot: Spot = .window) -> (Playback, CALayer) {
    // The ticker waits on its own, so `waits` keeps counting only the steps' own beats and cancellations.
    let playback = Playback(timing: waits.timing, ticker: Ticker(after: { _, _ in {} }, now: { 0 }))
    let world = CALayer(), geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    world.position.x = geometry.scroll(for: spot)  // as the Room composition starts it: showing the start Spot's strip
    playback.build(in: world, geometry: geometry, at: spot, mood: .content)
    waits.host = playback.pix
    return (playback, world)
}

@MainActor
@Test func interruptedWalkCannotCompleteItsReplacement() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.stroll(to: .left))
    let old = try #require(waits.transactions.last)
    playback.run(.moment(.reaction(.wave)))
    let replacement = try #require(waits.transactions.last)
    old()
    #expect(finished == 0)
    replacement()
    replacement()
    #expect(finished == 1)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func relookKeepsWalkAndItsCompletion() throws {
    let waits = PlaybackWaits()
    let (playback, world) = playing(waits)
    var finished = 0
    playback.onFinished = { finished += 1 }
    playback.run(.stroll(to: .left))
    let completion = try #require(waits.transactions.last)
    let before = try #require(playback.pix.animation(forKey: "slide-position.x"))
    playback.run(.relook(.sleepy))
    #expect(playback.step == .stroll(to: .left))
    #expect(playback.pix.animation(forKey: "slide-position.x")?.duration == before.duration)
    #expect(waits.transactions.count == 1)
    completion()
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
    playback.run(.stroll(to: .left))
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
    playback.run(.stroll(to: .left))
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
