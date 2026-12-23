import AppKit
import Testing
import AmbientCore
@testable import Pix

/// Pix's own art, from the repository: the tests' bundle has none.
private let repoArt = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Art")

/// Pix resting at a Spot, on a ticker whose waits and clock the test controls.
@MainActor
private final class RestScene {
    let waits = TickerWaits()
    var playback: Playback!
    let world = CALayer()
    var completions: [@MainActor () -> Void] = []
    let spot: Spot
    init(_ spot: Spot, _ mood: Mood = .content, fps: Int = 1000) {
        self.spot = spot
        waits.ticker.fps = fps
        playback = Playback(timing: PlaybackTiming(transaction: { animations, done in animations(); self.completions.append(done) }, after: { _, _ in {} }),
                            ticker: waits.ticker, art: ArtFiles(classicFolder: repoArt))
        playback.fps = fps
        playback.build(in: world, geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)), at: spot, mood: mood)
        playback.run(.idle(spot, mood))
    }

    var body: CALayer { playback.pix.sublayers![0] }
    var glow: CALayer { playback.pix.sublayers![2] }
    var frames: Int { Int((1 / body.contentsRect.width).rounded()) }
    var frame: Int { Int((body.contentsRect.minX / body.contentsRect.width).rounded()) }
    var glints: [CALayer] { world.sublayers!.filter { $0.bounds.size == CGSize(width: 1, height: 1) && $0.backgroundColor != nil } }
    var record: CGRect { RoomGeometry(barWidth: CGFloat(Art.stripWidth)).rect(Art.turntable, on: "desk") }

    /// Fires every wait up to `time`, noting the clock after each.
    func run(until time: Double, _ each: (_ time: Double) -> Void = { _ in }) {
        while let target = waits.targets.last, target <= time {
            waits.fire()
            each(waits.clock)
        }
    }
}

private let restingBodies: [(Spot, Mood, String)] = [(.couch, .content, "couch"), (.call, .content, "call"), (.musicCorner, .content, "bob"), (.musicCorner, .sleepy, "idle")]

@MainActor
@Test(arguments: restingBodies)
func theRestingBodyStepsThroughItsWholeSheetAtTheArtSpeedAndLoopsOnTheTicker(spot: Spot, mood: Mood, sheet: String) {
    let scene = RestScene(spot, mood)
    let rate = Art.fps(of: sheet)
    #expect(scene.frames > 1 && scene.body.animation(forKey: "frames") == nil)
    var visited = Set<Int>()
    var laps = 0
    var last = scene.frame
    scene.run(until: 3 * Double(scene.frames) / rate + 0.1) { time in
        #expect(scene.frame == Int(time * rate + 1e-9) % scene.frames, "at \(time)")
        visited.insert(scene.frame)
        if scene.frame == 0 && last != 0 { laps += 1 }
        last = scene.frame
    }
    #expect(visited.count == scene.frames && laps == 3)
    scene.playback.stop()
}

@MainActor
@Test(arguments: [(Spot.couch, "couch"), (.call, "call"), (.musicCorner, "bob")])
func changesNeverComeCloserThanTheFrameCap(spot: Spot, sheet: String) {
    let scene = RestScene(spot, fps: 2)  // the art's 4 a second, held to 2
    var changes: [Double] = []
    var last = scene.frame
    scene.run(until: 12) { time in
        if scene.frame != last { changes.append(time); last = scene.frame }
    }
    #expect(changes.count >= 20 && changes.count <= 25, "about 2 a second: \(changes.count)")
    #expect(zip(changes, changes.dropFirst()).allSatisfy { $1 - $0 >= 0.5 - 1e-9 })
    scene.playback.stop()
}

@MainActor
@Test func theTVFlickersThroughItsSixColoursEveryThreeSeconds() {
    let scene = RestScene(.couch)
    func tint() -> [CGFloat] { scene.glow.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }.map { [$0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent] } ?? [] }
    let expected = [color(0x79c0ff, 0.22), color(0xffffff, 0.16), color(0x5a7dff, 0.26), color(0xbfe3ff, 0.18), color(0xffd9a0, 0.14), color(0x79c0ff, 0.2)]
        .map { NSColor(cgColor: $0)!.usingColorSpace(.sRGB)! }.map { [$0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent] }
    #expect(scene.glow.animation(forKey: "tv") == nil && tint() == expected[0])
    var seen: [(Double, [CGFloat])] = []
    scene.run(until: 6.2) { seen.append(($0, tint())) }
    for (time, shown) in seen {
        #expect(shown == expected[Int((time.truncatingRemainder(dividingBy: 3) / 0.5 + 1e-9).rounded(.down)) % 6], "at \(time)")
    }
    #expect(Set(seen.map(\.1)).count == 6)
    scene.playback.stop()
}

@MainActor
@Test func theRecordsTwoGlintsStepOnePointAtATimeHalfATurnApart() {
    let scene = RestScene(.musicCorner)
    let record = scene.record, width = Int(record.width)
    let glints = scene.glints
    #expect(glints.count == 2 && glints.allSatisfy { $0.animationKeys() == nil })
    func points() -> [Int] { glints.map { Int($0.frame.minX - record.minX) } }
    #expect(points() == [0, width / 2])
    var times: [Double] = []
    var last = points()
    scene.run(until: 3.7) { time in
        let now = points()
        #expect(now == [0, width / 2].map { ($0 + Int((time * Double(width) / 1.2 + 1e-9).rounded(.down))) % width }, "at \(time)")
        #expect(zip(last, now).allSatisfy { ($1 - $0 + width) % width <= 1 }, "one point at a time")
        if now != last { times.append(time) }
        last = now
    }
    #expect(times.count == Int(3.7 * Double(width) / 1.2))
    #expect(zip(times, times.dropFirst()).allSatisfy { abs($1 - $0 - 1.2 / Double(width)) < 1e-6 })
    scene.playback.stop()
}

@MainActor
@Test func theRecordsGlintsAreHeldToTheFrameCapToo() {
    let scene = RestScene(.musicCorner, fps: 5)
    var times: [Double] = []
    var last = scene.glints.map(\.frame)
    scene.run(until: 6) { time in
        let now = scene.glints.map(\.frame)
        if now != last { times.append(time) }
        last = now
    }
    #expect(!times.isEmpty && zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= 0.2 - 1e-9 })
    scene.playback.stop()
}

@MainActor
@Test func aRelookAtTheSameSpotAndLookCarriesOnWhereTheLoopsAre() {
    let scene = RestScene(.couch)
    scene.run(until: 1.1)
    let (rect, tint) = (scene.body.contentsRect, scene.glow.backgroundColor)
    let asked = scene.waits.delays.count
    scene.playback.run(.relook(.cheerful, at: .couch))
    #expect(scene.body.contentsRect == rect && scene.glow.backgroundColor == tint)
    scene.run(until: 1.6)
    #expect(scene.waits.delays.count > asked && scene.frame == Int(scene.waits.clock * Art.fps(of: "couch") + 1e-9) % scene.frames, "no restart: the clock decides the frame")
    scene.playback.stop()
}

@MainActor
@Test func aNewSpeedRestartsTheRestingSheet() {
    let scene = RestScene(.couch)
    scene.run(until: 1 / Art.fps(of: "couch"))
    #expect(scene.frame == 1)
    var look = RestLook(spot: .couch, mood: .content)
    look.speedUp = 2
    scene.playback.run(.relook(.couch, look))
    #expect(scene.frame == 0, "from the first frame")
    scene.run(until: scene.waits.clock + 0.5 / Art.fps(of: "couch") + 1e-6)
    #expect(scene.frame == 1, "at twice the rate")
    scene.playback.stop()
}

private let restingKeys = ["restingBody", "tv", "glint0", "glint1"]

@MainActor
@Test(arguments: [(Spot.couch, Routine.Step.walk(to: .desk)), (.musicCorner, .walk(to: .desk)), (.call, .moment(.reaction(.wave))),
                  (.musicCorner, .errand(.switchLamp)), (.couch, .idle(.window, .content)), (.musicCorner, .idle(.couch, .content))])
func leavingTheSpotTakesEveryRestingLoopOffTheTicker(spot: Spot, then: Routine.Step) {
    let scene = RestScene(spot)
    let glints = scene.glints
    scene.playback.run(then)
    for key in restingKeys {
        let stays = then == .idle(.couch, .content) && (key == "restingBody" || key == "tv")  // the couch's own, from the music corner
        #expect(scene.waits.ticker.has(key) == stays, "\(key) after \(then)")
    }
    #expect(glints.allSatisfy { $0.superlayer == nil })
    #expect(scene.glow.backgroundColor == color(0x79c0ff, 0.22) || then == .idle(.couch, .content), "the screens' blue again")
    scene.playback.stop()
}

@MainActor
@Test func stoppingPlaybackTakesThemAllOffTheTicker() {
    for spot in [Spot.couch, .call, .musicCorner] {
        let scene = RestScene(spot)
        scene.playback.stop()
        #expect(restingKeys.allSatisfy { !scene.waits.ticker.has($0) }, "at \(spot)")
    }
}

@MainActor
@Test(arguments: [(Spot.couch, Moment.reaction(.wave)), (.call, .reaction(.pet)), (.musicCorner, .reaction(.jump))])
func aMomentAtTheseSpotsPlaysOnCoreAnimationCompletesAndThenTheRestingLookComesBack(spot: Spot, moment: Moment) {
    let scene = RestScene(spot)
    var finished = 0
    scene.playback.onFinished = { finished += 1 }
    scene.run(until: 1)
    scene.playback.run(.moment(moment))
    #expect(scene.body.animation(forKey: "frames")?.repeatCount != .infinity && scene.body.animation(forKey: "frames") != nil)
    #expect(!scene.waits.ticker.has("restingBody"))
    scene.completions.last?()
    #expect(finished == 1)
    scene.playback.run(.idle(spot, .content))
    #expect(scene.waits.ticker.has("restingBody") && scene.body.animation(forKey: "frames") == nil)
    let start = scene.waits.clock
    var frames = Set<Int>()
    scene.run(until: start + 3) { _ in frames.insert(scene.frame) }
    #expect(frames.count == scene.frames, "the whole sheet again")
    scene.playback.stop()
}
