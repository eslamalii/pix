import AppKit
import Testing
import AmbientCore
@testable import Pix

private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

/// A Room at the window on a day, with that day's Occasion Props already placed (no tour), and the clock to move.
@MainActor
private final class OccasionDay {
    let composition: RoomComposition
    let host = CALayer()

    let waits = TickerWaits()

    init(_ start: String, placedOn: String? = nil, art: ArtFiles = ArtFiles(), fps: Int = 12) {
        let zone = TimeZone(secondsFromGMT: 0)!
        let saved = Routine.Saved(occasionPropsPlacedOn: placedOn ?? String(start.prefix(10)))
        let holder = TimeHolder()
        composition = RoomComposition(
            routine: Routine(timeZone: zone, random: { 0 }, saved: saved),
            effects: RoutineEffects(now: { holder.time }, wake: { _, _ in {} }),
            timing: PlaybackTiming(transaction: { animations, _ in animations() }, after: { _, _ in {} }),
            ticker: waits.ticker, timeZone: zone, art: art)
        self.holder = holder
        holder.time = date(start)
        composition.build(in: host, geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)),
                          room: Room(spot: .window, activity: .other, mood: .content, fps: fps))
    }
    private let holder: TimeHolder
    private final class TimeHolder { var time = Date() }

    func move(to text: String) {
        holder.time = date(text)
        composition.refreshTime()
    }

    var stage: CALayer { composition.world!.sublayers!.first { $0.name == "occasionProps" }! }
    var perches: [CALayer] { stage.sublayers?.filter { $0.name == "occasionProp" } ?? [] }
    var glows: [CALayer] { stage.sublayers?.filter { $0.name == "occasionGlow" } ?? [] }
    /// The season's flickering faces and flames: after the strips it dresses, before the day's Props.
    var faces: [CALayer] { Array(stage.sublayers!.dropFirst(Art.strips.count).prefix(Halloween.glows.count)) }
    var sky: CALayer { composition.world!.sublayers!.first { $0.name == "skyBox" }!.sublayers!.first { $0.name == "skyLife" }! }
}

/// Each Occasion's perch glows: the levels they step through, and the range of their period.
private let perchGlowLooks: [(day: String, levels: [Float], lap: ClosedRange<Double>)] = [
    ("2026-10-31", [1, 0.5, 0.9, 0.6], 1.2...2), ("2026-12-25", [1, 0.3, 0.8, 0.3], 1.5...2.5), ("2027-01-01", [0.4, 1, 0.5, 1], 0.6...1)]

private func glowKey(_ layer: CALayer) -> String { "glow\(ObjectIdentifier(layer).hashValue)" }

/// Fires the ticker up to `seconds`, recording each layer's opacity every time it changes, with the time.
@MainActor
private func opacities(_ layers: [CALayer], on waits: TickerWaits, for seconds: Double) -> [[(time: Double, opacity: Float)]] {
    var seen = layers.map { [(time: waits.clock, opacity: $0.opacity)] }
    var fires = 0
    while let target = waits.targets.last, target <= seconds, fires < 100_000 {
        waits.fire()
        fires += 1
        for (i, layer) in layers.enumerated() where layer.opacity != seen[i].last!.opacity { seen[i].append((waits.clock, layer.opacity)) }
    }
    return seen
}

/// A stepping loop: only legal moves between neighbouring levels, evenly spaced, `levels.count` of them per period.
private func expectStepping(_ changes: [(time: Double, opacity: Float)], levels: [Float], lap: ClosedRange<Double>) {
    let n = levels.count
    let legal = Set((0..<n).map { [levels[$0], levels[($0 + 1) % n]] })
    #expect(zip(changes.dropFirst(), changes).allSatisfy { legal.contains([$1.opacity, $0.opacity]) })
    #expect(Set(changes.map(\.opacity)) == Set(levels))
    let at = changes.dropFirst().map(\.time), steps = zip(at.dropFirst(), at).map { $0 - $1 }
    #expect(steps.count > 2 * n && steps.allSatisfy { abs($0 - steps[0]) < 3e-3 }, "evenly spaced")
    #expect((lap.lowerBound - 0.01...lap.upperBound + 0.01).contains(steps[0] * Double(n)), "a period lasts \(steps[0] * Double(n))")
}

@MainActor
@Test(arguments: perchGlowLooks)
func eachOccasionsPlacedPropsGlowAtNightInStepsAndNotByDay(look: (day: String, levels: [Float], lap: ClosedRange<Double>)) {
    let night = OccasionDay(look.day + "T22:00:00Z", fps: 1000)
    defer { night.composition.stop() }
    #expect(night.glows.count == 4)
    #expect(night.glows.allSatisfy { !$0.isHidden && night.waits.ticker.has(glowKey($0)) && $0.animationKeys() == nil })
    for changes in opacities(night.glows, on: night.waits, for: 30) { expectStepping(changes, levels: look.levels, lap: look.lap) }
    let glows = night.glows
    night.move(to: look.day + "T12:00:00Z")
    #expect(glows.count == 4 && glows.allSatisfy { $0.isHidden && !night.waits.ticker.has(glowKey($0)) }, "nothing is scheduled by day")
    night.move(to: look.day + "T18:00:00Z")  // dusk
    #expect(glows.allSatisfy { !$0.isHidden && night.waits.ticker.has(glowKey($0)) })
}

@MainActor
@Test func theSeasonsFacesAndFlamesFlickerInStepsFromDuskAndAreOffTheTickerByDay() {
    let day = OccasionDay("2026-10-30T22:00:00Z", fps: 1000)
    defer { day.composition.stop() }
    let faces = day.faces
    #expect(faces.count == Halloween.glows.count && faces.allSatisfy { !$0.isHidden && day.waits.ticker.has(glowKey($0)) })
    for changes in opacities(faces, on: day.waits, for: 30) { expectStepping(changes, levels: [1, 0.5, 0.9, 0.6], lap: 1.2...2) }
    day.move(to: "2026-10-30T12:00:00Z")
    #expect(faces.allSatisfy { $0.isHidden && !day.waits.ticker.has(glowKey($0)) })
}

@MainActor
@Test func leavingTheSeasonOrTheDayTakesTheGlowsOffTheTickerForGood() {
    let season = OccasionDay("2026-11-01T22:00:00Z")  // the season's last night, and no Occasion
    defer { season.composition.stop() }
    let faces = season.faces
    #expect(!faces.isEmpty && faces.allSatisfy { season.waits.ticker.has(glowKey($0)) })
    let occasion = OccasionDay("2026-12-25T22:00:00Z")
    defer { occasion.composition.stop() }
    let glows = occasion.glows
    #expect(glows.count == 4 && glows.allSatisfy { occasion.waits.ticker.has(glowKey($0)) })
    for (day, layers, then) in [(season, faces, "2026-11-02T22:00:00Z"), (occasion, glows, "2026-12-28T22:00:00Z")] {
        let before = layers.map(\.opacity)
        day.move(to: then)
        #expect(layers.allSatisfy { $0.superlayer == nil && !day.waits.ticker.has(glowKey($0)) })
        day.waits.clock += 60
        day.waits.works.forEach { $0() }  // whatever was waited for fires late
        #expect(layers.map(\.opacity) == before)
    }
}

@MainActor
@Test func aGlowShowsOnlyOnceItsPropIsPlaced() {
    let zone = TimeZone(secondsFromGMT: 0)!
    let time = date("2026-10-31T22:00:00Z")
    let composition = RoomComposition(
        routine: Routine(timeZone: zone, random: { 0 }),  // not placed yet: the tour starts
        effects: RoutineEffects(now: { time }, wake: { _, _ in {} }),
        timing: PlaybackTiming(transaction: { animations, _ in animations() }, after: { _, _ in {} }), timeZone: zone)
    composition.build(in: CALayer(), geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)),
                      room: Room(spot: .desk, activity: .other, mood: .content, fps: 12))
    defer { composition.stop() }
    let stage = composition.world!.sublayers!.first { $0.name == "occasionProps" }!
    let glows = stage.sublayers!.filter { $0.name == "occasionGlow" }
    #expect(glows.count == 4 && glows.allSatisfy(\.isHidden))
}

@MainActor
@Test func crossingMidnightOutOfHalloweenTheDaysPropsAndGlowsLeaveTheSeasonStaysAndTheDaysArtIsReleased() throws {
    let fixture = try ArtFixture()
    defer { fixture.remove() }
    let cells = Art.perches.count * Art.occasionProp
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.2)
    let art = ArtFiles(classicFolder: fixture.classic)
    let day = OccasionDay("2026-10-31T22:00:00Z", art: art)
    defer { day.composition.stop() }
    #expect(day.perches.count == 4 && day.glows.count == 4)
    let seasonal = day.stage.sublayers!.count - (day.perches.count + day.glows.count)  // the strips and the flickering faces and flames
    #expect(seasonal == Art.strips.count + Halloween.glows.count)
    #expect(day.sky.sublayers?.filter { $0.name == "bat" }.count == 3)
    let before = try #require(art.occasionPropSheet(.halloween)?.dataProvider?.data as Data?)

    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.5)
    day.move(to: "2026-10-31T23:00:00Z")  // later the same day: still cached
    #expect((art.occasionPropSheet(.halloween)?.dataProvider?.data as Data?) == before, "the sheet was dropped mid-day")
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.2)

    day.move(to: "2026-11-01T00:00:00Z")
    #expect(day.perches.isEmpty && day.glows.isEmpty)
    #expect(day.stage.sublayers?.count == seasonal)
    #expect(day.sky.sublayers?.filter { $0.name == "bat" }.count == 3)
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.8)
    let after = try #require(art.occasionPropSheet(.halloween)?.dataProvider?.data as Data?)
    #expect(after != before, "the day's art stayed cached")
}

@MainActor
@Test func crossingMidnightOutOfTheSeasonItsPropsAndGlowsLeaveTheRoom() {
    let day = OccasionDay("2026-11-01T22:00:00Z")
    defer { day.composition.stop() }
    #expect(day.stage.sublayers?.count == Art.strips.count + Halloween.glows.count)
    day.move(to: "2026-11-02T00:00:00Z")
    #expect(day.stage.sublayers?.isEmpty != false)
    #expect(day.sky.sublayers?.contains { $0.name == "bat" } == false)
}

@MainActor
@Test func theDaysArtLoadsOnlyOnAnOccasionDay() throws {
    let fixture = try ArtFixture()
    defer { fixture.remove() }
    let cells = Art.perches.count * Art.occasionProp
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.2)
    let day = OccasionDay("2026-11-05T12:00:00Z", placedOn: "2026-10-31", art: ArtFiles(classicFolder: fixture.classic))
    defer { day.composition.stop() }
    #expect(day.perches.isEmpty && day.glows.isEmpty)
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.8)
    let latest = try #require(ArtFiles(classicFolder: fixture.classic).occasionPropSheet(.halloween)?.dataProvider?.data as Data?)
    day.move(to: "2026-10-31T12:00:00Z")  // the first load, so it reads the file as it is now
    let image = try #require(day.perches.first?.contents) as! CGImage
    #expect((image.dataProvider?.data as Data?) == latest)
}

@MainActor
@Test func aRoomRebuiltAfterTheOccasionHasEndedReleasesTheDaysArtToo() throws {
    let fixture = try ArtFixture()
    defer { fixture.remove() }
    let cells = Art.perches.count * Art.occasionProp
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.2)
    let art = ArtFiles(classicFolder: fixture.classic)
    let day = OccasionDay("2026-10-31T22:00:00Z", art: art)
    defer { day.composition.stop() }
    let before = try #require(art.occasionPropSheet(.halloween)?.dataProvider?.data as Data?)
    day.composition.stop()
    day.move(to: "2026-11-01T00:00:00Z")  // the scene is off while midnight passes
    day.composition.build(in: day.host, geometry: RoomGeometry(barWidth: CGFloat(Art.stripWidth)),
                          room: Room(spot: .window, activity: .other, mood: .content, fps: 12))
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.8)
    let after = try #require(art.occasionPropSheet(.halloween)?.dataProvider?.data as Data?)
    #expect(after != before, "the rebuilt Room kept the ended day's art cached")
}

@MainActor
@Test(arguments: ["2026-10-31T22:00:00Z", "2026-12-25T22:00:00Z", "2027-01-01T22:00:00Z"])
func noOccasionDrawingLoopsInCoreAnimationAtTheWindowAtNightOnAnOccasion(time: String) {
    let day = OccasionDay(time)
    defer { day.composition.stop() }
    func loops(in layer: CALayer) -> [String] {
        let own = (layer.animationKeys() ?? []).filter { layer.animation(forKey: $0)?.repeatCount == .infinity }.map { "\(layer.name ?? "unnamed") \($0)" }
        return own + (layer.sublayers ?? []).flatMap(loops)
    }
    #expect(day.sky.sublayers?.contains { ["bat", "bulb", "burst"].contains($0.name ?? "") } == true && !day.glows.isEmpty)
    #expect(loops(in: day.composition.world!).isEmpty, "\(loops(in: day.composition.world!))")
}
