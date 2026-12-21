import AppKit
import Testing
import AmbientCore
@testable import Pix

/// Pix's own art, from the repository: the tests' bundle has none.
private let repoArt = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Art")

/// A desk scene on a controlled ticker. Bursts and pauses are 2 s each (the rhythm's dice always roll 0).
@MainActor
private final class DeskScene {
    let waits = TickerWaits()
    let composition: RoomComposition
    let fps: Int
    init(fps: Int = 10, agentWorking: Bool = false) {
        self.fps = fps
        waits.ticker.fps = fps
        let zone = TimeZone(secondsFromGMT: 0)!
        composition = RoomComposition(
            routine: Routine(timeZone: zone, random: { 0 }),
            effects: RoutineEffects(now: { Date(timeIntervalSince1970: 86400 + 12 * 3600) }, wake: { _, _ in {} }),
            timing: PlaybackTiming(transaction: { animations, _ in animations() }, after: { _, _ in {} }),
            ticker: waits.ticker, timeZone: zone, art: ArtFiles(classicFolder: repoArt), rhythm: TypingRhythm(random: { 0 }))
        composition.build(in: CALayer(), geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)),
                          room: Room(spot: .desk, activity: .other, mood: .content, fps: fps, agentWorking: agentWorking))
    }

    var body: CALayer { composition.pix.sublayers![0] }
    var frames: Int { Int((1 / body.contentsRect.width).rounded()) }
    var frame: Int { Int((body.contentsRect.minX / body.contentsRect.width).rounded()) }
    var codes: [CALayer] { composition.world!.sublayers!.filter { $0.name == "monitor" }.compactMap { $0.sublayers?.first { $0.name == "code" } } }
    /// A screen's worth of lines: the code wraps after this many.
    var rows: Int { Int(codes[0].superlayer!.bounds.height) / 2 }
    /// How many lines each monitor's code has moved up (mod a screen), by its position: at rest it's at 0, half-way up its frame.
    var lines: [Int] { codes.map { Int($0.position.y / 2) } }

    /// Fires every wait up to `time`, noting the clock, the typing frame and the code's lines after each.
    func run(until time: Double, _ each: (_ time: Double) -> Void = { _ in }) {
        while let target = waits.targets.last, target <= time {
            waits.fire()
            each(waits.clock)
        }
    }
}

@MainActor
@Test func atTheDeskPixTypesInBurstsAndHoldsItsHandsStillInPauses() {
    let scene = DeskScene()
    let rate = Art.fps(of: "type")
    var frameChanges: [Double] = []
    var last = scene.frame
    var samples: [(time: Double, frame: Int)] = []
    scene.run(until: 12) { time in
        samples.append((time, scene.frame))
        if scene.frame != last { frameChanges.append(time); last = scene.frame }
    }
    #expect(scene.frames > 2)
    for (time, frame) in samples {
        let inBurst = time.truncatingRemainder(dividingBy: 4) < 2 - 1e-9  // bursts at 0–2, 4–6, 8–10; pauses between
        if inBurst { #expect(frame == Int(time.truncatingRemainder(dividingBy: 4) * rate + 1e-9) % scene.frames, "at \(time) frame \(scene.frame) line \(scene.lines[0])") }
        else { #expect(frame == 0, "at \(time) the hands are still") }
    }
    #expect(samples.contains { $0.time > 1 && $0.time < 2 && $0.frame != 0 })
    #expect(zip(frameChanges, frameChanges.dropFirst()).allSatisfy { $1 - $0 >= 0.1 - 1e-9 }, "never faster than the cap")
    #expect(scene.body.animation(forKey: "frames") == nil)
    scene.composition.stop()
}

@MainActor
@Test func onTheChargerAt30fpsTheTypingStillStepsAtItsArtRate() {
    let scene = DeskScene(fps: 30)
    let rate = Art.fps(of: "type")
    var changes: [Double] = []
    var last = scene.frame
    scene.run(until: 2) { time in
        if scene.frame != last { changes.append(time); last = scene.frame }
    }
    #expect(changes.count >= Int(rate) - 1, "typing moves on")
    #expect(zip(changes, changes.dropFirst()).allSatisfy { abs($1 - $0 - 1 / rate) < 1e-6 }, "a frame every 1/\(rate) s, not every 1/30")
    scene.composition.stop()
}

@MainActor
@Test func theMonitorsMoveOneLinePerBurstTogetherAndNeverInAPause() {
    let scene = DeskScene()
    var seen: [(time: Double, lines: [Int])] = []
    scene.run(until: 14) { seen.append(($0, scene.lines)) }
    for (time, lines) in seen {
        #expect(lines.count == Art.monitors.count && Set(lines).count == 1, "both monitors together")
        #expect(lines[0] == (1 + Int((time + 1e-9) / 4)) % scene.rows, "at \(time): one line at the start of each burst, none in a pause")
    }
    #expect(seen.last?.lines[0] == 4 % scene.rows)
    scene.composition.stop()
}

@MainActor
@Test func whileAnAgentWorksPixTypesNonstopAtDoubleSpeedHeldToTheCapAndTheCodeMovesALineASecond() {
    let scene = DeskScene(agentWorking: true)
    let rate = Art.fps(of: "type") * 2
    var changes: [Double] = []
    var last = scene.frame
    var visited = Set<Int>()
    scene.run(until: 10) { time in
        // The ticker may apply a change due up to a frame ahead of its fire, never one behind.
        let ahead = (0...10).map { time - 1e-6 + Double($0) / 100 }
        #expect(ahead.contains { Int($0 * rate + 1e-9) % scene.frames == scene.frame }, "at \(time) frame \(scene.frame) line \(scene.lines[0])")
        #expect(ahead.contains { (1 + Int($0 + 1e-9)) % scene.rows == scene.lines[0] }, "at \(time) frame \(scene.frame) line \(scene.lines[0])")
        visited.insert(scene.frame)
        if scene.frame != last { changes.append(time); last = scene.frame }
    }
    #expect(visited.count == scene.frames, "no pause, every frame shows")
    #expect(changes.count >= 90 && changes.count <= 101, "about 10 a second, not 16: \(changes.count)")
    #expect(zip(changes, changes.dropFirst()).allSatisfy { $1 - $0 >= 0.1 - 1e-9 })
    scene.composition.stop()
}

@MainActor
@Test func anAgentStartingAndFinishingSwitchesBetweenNonstopAndBursts() {
    let scene = DeskScene()
    scene.run(until: 5)  // in a burst (4–6)
    func moves(for seconds: Double) -> Int {
        var count = 0, last = scene.lines[0]
        scene.run(until: scene.waits.clock + seconds) { _ in
            if scene.lines[0] != last { count += 1; last = scene.lines[0] }
        }
        return count
    }
    scene.composition.update(to: Room(spot: .desk, activity: .other, mood: .content, fps: 10, agentWorking: true))
    #expect((5...7).contains(moves(for: 6)), "a line a second once an Agent works")
    scene.composition.update(to: Room(spot: .desk, activity: .other, mood: .content, fps: 10, agentWorking: false))
    #expect(moves(for: 4.5) <= 2, "back to at most a line per burst")
    scene.composition.stop()
}

@MainActor
@Test func aMomentOrAWalkTakesTheTypingAndTheMonitorsOffTheTicker() {
    let scene = DeskScene()
    scene.run(until: 1)
    let line = scene.lines[0]
    scene.composition.play(.reaction(.wave))
    #expect(scene.body.animation(forKey: "frames") != nil, "the Moment's body is a Core Animation one again")
    let rect = scene.body.contentsRect
    scene.run(until: 30)
    #expect(scene.body.contentsRect == rect && scene.lines[0] == line, "the ticker no longer touches either")
    scene.composition.stop()
}

@MainActor
@Test func theMonitorCodeStaysFullOfCodeAtEveryLineAndLoopsSeamlessly() throws {
    let scene = DeskScene()
    let code = try #require(scene.codes.first)
    let screen = try #require(code.superlayer).bounds
    let home = code.position.y
    #expect(code.animationKeys() == nil && code.frame.height == screen.height * 2)
    var positions = Set<CGFloat>()
    for line in 0...Int(screen.height) / 2 {  // one more line than a screen: the loop's start again
        scene.composition.showCode(line: line)
        let shown = code.frame
        #expect(shown.contains(screen), "at line \(line), the code no longer covers the screen")
        #expect((code.position.y - home).truncatingRemainder(dividingBy: 2) == 0, "whole lines")
        positions.insert(code.position.y)
    }
    #expect(positions.count == Int(screen.height) / 2, "every line of a screen is its own position, the last is the first again")
    #expect(code.position.y == home)
    scene.composition.stop()
}
