import AppKit
import Testing
import AmbientCore
@testable import Pix

@MainActor
@Test func composedRoomPreservesDrawingOrderHostPolicyAndRebuildCleanup() throws {
    let composition = RoomComposition(effects: RoutineEffects(now: { Date(timeIntervalSince1970: 86400 + 12 * 3600) }))  // an ordinary day: an Occasion would start its tour
    let host = CALayer()
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    let room = Room(spot: .window, activity: .other, mood: .content, fps: 12)
    composition.build(in: host, geometry: geometry, room: room)
    let world = try #require(composition.world)
    let children = try #require(world.sublayers)
    let patches = try #require(children.firstIndex { $0.name == "propPatches" })
    let occasion = try #require(children.firstIndex { $0.name == "occasionProps" })
    let pix = try #require(children.firstIndex(of: composition.pix))
    let light = try #require(children.firstIndex { $0.name == "lampGlow" })
    let strip = try #require(children.lastIndex { $0.name == "roomStrip" })
    #expect(strip < patches && patches < occasion && occasion < pix && pix < light)
    #expect(world.actions?["sublayers"] is NSNull)
    #expect(composition.pix.actions?["sublayers"] is NSNull)
    #expect(world.position.x == geometry.scroll(for: .window))
    composition.build(in: host, geometry: geometry, room: room)
    #expect(world.superlayer == nil)
    #expect(world.sublayers?.contains(composition.pix) == false)
    #expect(host.sublayers?.count == 1)
    composition.stop()
    #expect(composition.world == nil)
    #expect(host.sublayers?.isEmpty != false)
    #expect(composition.pix.superlayer == nil)
    composition.stop()
}

@MainActor
private final class RoomExecution {
    let zone = TimeZone(secondsFromGMT: 0)!
    var time = Date(timeIntervalSince1970: 86400 + 12 * 3600)  // 2 January 1970: New Year's Day would start the Occasion tour
    var reads = 0
    let tickerWaits = TickerWaits()
    var transactions: [@MainActor () -> Void] = []
    var beats: [@MainActor () -> Void] = []
    var wakes: [@MainActor () -> Void] = []
    var deadlines: [Date] = []
    var cancellations = 0
    var garden = Garden()
    var placedOn: String?  // the day Pix has placed its Occasion Props: set, there is no tour to walk it off
    var captions: [Caption] = []
    var observations: [(Date, TimeZone)] = []
    var saves: [Routine.Saved] = []
    let host = CALayer()
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    lazy var composition: RoomComposition = {
        let composition = RoomComposition(
            routine: Routine(timeZone: zone, random: { 0 }, saved: .init(garden: garden, occasionPropsPlacedOn: placedOn), thirstRandom: { 0 }),
            effects: RoutineEffects(now: { self.reads += 1; return self.time }, wake: { deadline, work in
                self.wakes.append(work)
                self.deadlines.append(deadline)
                return { self.cancellations += 1 }
            }, save: { self.saves.append($0) }),
            timing: PlaybackTiming(transaction: { animations, completion in
                animations()
                self.transactions.append(completion)
            }, after: { _, work in
                self.beats.append(work)
                return {}
            }), ticker: tickerWaits.ticker, timeZone: zone)  // the ticker's waits stay out of `beats`
        composition.onCaption = { self.captions.append($0) }
        composition.onTime = { self.observations.append(($0, $1)) }
        return composition
    }()

    func build(at spot: Spot = .desk, mood: Mood = .content, fps: Int = 12, agentWorking: Bool = false, hot: Bool = false) {
        composition.build(in: host, geometry: geometry,
                          room: Room(spot: spot, activity: .other, mood: mood, fps: hot ? min(6, fps) : fps, agentWorking: agentWorking, hot: hot))
    }

    /// The Stroll's walk is the ticker's: fires its waits until the walk has arrived.
    func finishStroll() {
        while tickerWaits.ticker.has("strollSteps") { tickerWaits.fire() }
    }

    func finish() throws {
        let completion = try #require(transactions.last)
        completion()
    }

    func refill() throws {
        time += 30
        let wake = try #require(wakes.last)
        wake()
        #expect(composition.step == .errand(.refillMug))
        try finish() // Arrive at the coffee machine.
        #expect(composition.step == .use(.refillMug))
        try finish() // Pour.
        #expect(composition.step == .walkBack(to: .desk))
        try finish() // Return and set the mug down.
        #expect(composition.step == .idle(.desk, .content))
    }

    func drawing(_ name: String) -> CALayer? {
        func find(_ layer: CALayer) -> CALayer? {
            if layer.name == name { return layer }
            return layer.sublayers?.lazy.compactMap { find($0) }.first
        }
        return find(host)
    }
}

@MainActor
@Test func atTheWindowOnBatteryTheStrollTicksSixTimesASecondWhileWalksKeepTheirRate() {
    let execution = RoomExecution()
    execution.build(at: .window, fps: 10)
    #expect(execution.composition.step == .stroll(to: .left) && execution.composition.fps == 10)
    let waits = execution.tickerWaits, from = execution.composition.pix.position.x
    var ticks = 0
    while waits.clock < 30 {
        waits.fire()
        ticks += 1
    }
    #expect(Double(ticks) <= 6 * waits.clock + 1, "\(ticks) ticks in \(waits.clock) s")
    let walked = abs(execution.composition.pix.position.x - from)
    #expect(abs(walked - 6 * waits.clock) <= 1.5, "\(walked) points in \(waits.clock) s")
    execution.composition.stop()
}

@MainActor
@Test func theTickersRateFollowsTheSpotAsWellAsThePower() {
    let execution = RoomExecution()
    let ticker = execution.tickerWaits.ticker
    func room(_ spot: Spot, fps: Int) -> Room { Room(spot: spot, activity: .other, mood: .content, fps: fps) }
    execution.build(at: .window, fps: 10)
    #expect(ticker.fps == 6)
    execution.composition.update(to: room(.desk, fps: 10))
    #expect(ticker.fps == 10 && execution.composition.fps == 10)
    execution.composition.update(to: room(.window, fps: 10))
    #expect(ticker.fps == 6 && execution.composition.fps == 10)
    execution.composition.update(to: room(.window, fps: 30))
    #expect(ticker.fps == 30 && execution.composition.fps == 30)
    execution.composition.stop()
}

/// Every animation in `layer` and below that loops forever.
@MainActor
private func loops(in layer: CALayer) -> [(layer: String, key: String, animation: CAAnimation)] {
    let own = (layer.animationKeys() ?? []).compactMap { key in
        layer.animation(forKey: key).map { (layer.name ?? "unnamed", key, $0) }
    }.filter { $0.2.repeatCount == .infinity }
    return own + (layer.sublayers ?? []).flatMap { loops(in: $0) }
}

/// Nothing in the Room loops forever on Core Animation: at every Spot and Mood, with and without an Agent working,
/// with the Mac hot, on an ordinary day and in each Occasion's night. Each day has its Occasion Props already placed
/// (`placedOn`), so no tour walks Pix off and every Spot is built where it is meant to be.
@MainActor
@Test(arguments: ["2026-06-15T22:00:00Z", "2026-10-30T22:00:00Z", "2026-12-25T22:00:00Z", "2027-01-01T22:00:00Z"])
func nothingInTheRoomLoopsForeverOnCoreAnimation(time: String) {
    let spots: [Spot] = [.desk, .call, .couch, .musicCorner, .window]
    for spot in spots {
        for mood in Mood.allCases {
            for (agentWorking, hot) in [(false, false), (true, false), (false, true)] {
                let execution = RoomExecution()
                execution.time = ISO8601DateFormatter().date(from: time)!
                execution.placedOn = String(time.prefix(10))
                execution.build(at: spot, mood: mood, fps: 30, agentWorking: agentWorking, hot: hot)
                let looping = loops(in: execution.composition.world!).map { "\($0.layer) \($0.key)" }
                #expect(looping.isEmpty, "\(time) \(spot) \(mood) agent \(agentWorking) hot \(hot): \(looping)")
                execution.composition.stop()
            }
        }
    }
}

@MainActor
@Test func walkingToASpotAndOnAnErrandLoopsNothingForeverAndKeepsTheFpsCap() throws {
    for (fps, other) in [(30, Spot.window), (10, .couch)] {
        let execution = RoomExecution()
        execution.build(at: .desk, fps: fps)
        defer { execution.composition.stop() }
        let world = try #require(execution.composition.world)
        execution.composition.update(to: Room(spot: other, activity: .other, mood: .content, fps: fps))  // a walk to a Spot
        #expect(execution.composition.step == .walk(to: other))
        try expectFiniteWalk(in: world, execution.composition.pix, fps: fps)
    }
    let execution = RoomExecution()
    execution.build(at: .desk, fps: 30)
    defer { execution.composition.stop() }
    execution.time += 30
    let wake = try #require(execution.wakes.last)
    wake()
    #expect(execution.composition.step == .errand(.refillMug))  // walking to the coffee machine
    try expectFiniteWalk(in: execution.composition.world!, execution.composition.pix, fps: 30)
}

/// A walk's animations repeat a finite number of times (the bounce and the body cover the walk) at the fps cap.
@MainActor
private func expectFiniteWalk(in world: CALayer, _ pix: CALayer, fps: Int) throws {
    #expect(loops(in: world).isEmpty, "\(loops(in: world).map(\.key))")
    let body = try #require(pix.sublayers?.first)
    for (layer, key) in [(body, "frames"), (pix, "bounce"), (pix, "slide-position.x")] {
        let animation = try #require(layer.animation(forKey: key), "\(key) is walking")
        #expect(animation.repeatCount.isFinite && animation.preferredFrameRateRange.maximum == Float(fps), "\(key): \(animation.repeatCount) at \(animation.preferredFrameRateRange.maximum)")
    }
}

@MainActor
@Test(arguments: [Spot.window, .desk])
func noOccasionDrawingLoopsInCoreAnimationInTheHalloweenSeason(at spot: Spot) throws {
    let execution = RoomExecution()
    execution.time = ISO8601DateFormatter().date(from: "2026-10-30T22:00:00Z")!
    execution.build(at: spot)
    defer { execution.composition.stop() }
    let world = try #require(execution.composition.world)
    let sky = try #require(world.sublayers?.first { $0.name == "skyBox" }?.sublayers?.first { $0.name == "skyLife" })
    #expect(spot != .window || sky.sublayers?.contains { ["bat", "bulb", "burst"].contains($0.name ?? "") } == true, "the window has its treats")
    #expect(loops(in: world).isEmpty, "\(loops(in: world).map { "\($0.layer) \($0.key)" })")
}

@MainActor
@Test(arguments: [Spot.couch, .call, .musicCorner])
func atTheOtherSpotsTheRestingBodyTheTVAndTheRecordAreNoCoreAnimationLoops(at spot: Spot) throws {
    let execution = RoomExecution()
    execution.build(at: spot)
    defer { execution.composition.stop() }
    let world = try #require(execution.composition.world)
    let keys = loops(in: world).map(\.key)
    #expect(!keys.contains("frames") && !keys.contains("tv") && !keys.contains("turn"), "\(keys)")
}

@MainActor
@Test func composedRefillUpdatesMugAndSteamAndMinuteCanRemoveSteamWithoutANewStep() throws {
    let execution = RoomExecution()
    execution.build()
    defer { execution.composition.stop() }
    try execution.refill()
    #expect(execution.composition.props.mugSteams)
    #expect(execution.drawing("mugGone")?.isHidden == true)
    #expect(execution.drawing("deskSteam") != nil)
    let oldSteam = try #require(execution.drawing("deskSteam"))
    execution.composition.update(to: Room(spot: .desk, activity: .other, mood: .content, fps: 6))
    #expect(execution.drawing("deskSteam") === oldSteam)  // a new cap re-caps the steam rather than redrawing it
    let step = execution.composition.step
    execution.time = Date(timeIntervalSince1970: 86400 + 17 * 3600)
    execution.composition.refreshTime()
    #expect(execution.composition.step == step)
    #expect(!execution.composition.props.mugSteams)
    #expect(execution.drawing("deskSteam") == nil)
}

@MainActor
@Test func composedInterruptionRejectsOldCompletionAndRestoresDeskSteam() throws {
    let execution = RoomExecution()
    execution.build()
    defer { execution.composition.stop() }
    try execution.refill()
    execution.composition.play(.reaction(.wave))
    let obsolete = try #require(execution.transactions.last)
    execution.composition.play(.reaction(.pet))
    #expect(execution.drawing("deskSteam") == nil)
    obsolete()
    #expect(execution.composition.step == .moment(.reaction(.pet)))
    try execution.finish()
    #expect(execution.composition.step == .idle(.desk, .content))
    #expect(execution.drawing("deskSteam") != nil)
    #expect(execution.captions.count == 2)
}

@MainActor
@Test func composedPastimeShowsSkyThenGreetingBeforeQueuedMoment() throws {
    let execution = RoomExecution()
    execution.composition.play(.greeting(.hello, after: .gaze))
    execution.build()
    defer { execution.composition.stop() }
    #expect(execution.composition.step == .pastime(.gaze))
    #expect(execution.drawing("skyLife")?.sublayers?.filter { $0.name == "cloud" }.count == 3)
    execution.composition.play(.reaction(.pet))
    let beat = try #require(execution.beats.last)
    beat()
    #expect(execution.composition.step == .moment(.greeting(.hello, after: .gaze)))
    try execution.finish()
    #expect(execution.composition.step == .moment(.reaction(.pet)))
    try execution.finish()
    #expect(execution.composition.step == .walk(to: .desk))
    try execution.finish()
    #expect(execution.composition.step == .idle(.desk, .content))
}

@MainActor
@Test func composedRebuildPreservesPropsAndRejectsOldWorkAndPendingMoments() throws {
    let execution = RoomExecution()
    execution.build()
    try execution.refill()
    let garden = execution.composition.props.thirstyPlants
    execution.composition.play(.reaction(.wave))
    let obsolete = try #require(execution.transactions.last)
    let oldWake = try #require(execution.wakes.last)
    let oldWorld = try #require(execution.composition.world)
    execution.composition.stop()
    execution.composition.play(.greeting(.hello, after: .gaze))
    execution.composition.stop() // Hiding before drawings exist also drops a waiting Greeting.
    execution.build()
    defer { execution.composition.stop() }
    obsolete()
    oldWake()
    #expect(oldWorld.superlayer == nil)
    #expect(execution.host.sublayers?.count == 1)
    #expect(execution.composition.step == .idle(.desk, .content))
    #expect(execution.composition.props.mugSteams)
    #expect(execution.composition.props.thirstyPlants == garden)
    #expect(execution.drawing("deskSteam") != nil)
    #expect(execution.captions.count == 1)
    #expect(execution.saves.count == 1)
}

@MainActor
@Test func composedTimeRefreshSharesObservationAndFrameRateUpdateKeepsBusyStep() throws {
    let execution = RoomExecution()
    execution.build(at: .window)
    defer { execution.composition.stop() }
    execution.time += 3600
    var reads = execution.reads
    execution.composition.refreshTime()
    #expect(execution.reads == reads + 1)
    #expect(execution.observations.last?.0 == execution.time)
    reads = execution.reads
    let zone = TimeZone(secondsFromGMT: 9 * 3600)!
    execution.composition.timeZoneChanged(zone)
    #expect(execution.reads == reads + 1)
    #expect(execution.observations.last?.1 == zone)
    #expect(execution.drawing("skyLife")?.sublayers?.contains { $0.name == "star" } == true)
    let step = execution.composition.step
    let transactions = execution.transactions.count
    execution.composition.update(to: Room(spot: .window, activity: .other, mood: .content, fps: 6))
    #expect(execution.composition.step == step)
    #expect(execution.transactions.count == transactions)
    execution.finishStroll()
    let beat = try #require(execution.beats.last)
    beat()
    #expect(execution.transactions.last != nil)
    // The glance started after the busy walk takes the new cap.
    #expect(execution.composition.pix.sublayers?.contains { $0.animation(forKey: "glance")?.preferredFrameRateRange.maximum == 6 } == true)
}

@MainActor
@Test func composedSynchronousWalkCompletionSettlesBeforeBuildReturns() {
    let zone = TimeZone(secondsFromGMT: 0)!
    let composition = RoomComposition(routine: Routine(timeZone: zone),
        effects: RoutineEffects(now: { Date(timeIntervalSince1970: 86400 + 12 * 3600) }),
        timing: PlaybackTiming(transaction: { animations, completion in animations(); completion() }, after: { _, _ in {} }), timeZone: zone)
    let host = CALayer()
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    composition.build(in: host, geometry: geometry, room: Room(spot: .window, activity: .other, mood: .content, fps: 12))
    composition.stop()
    composition.build(in: host, geometry: geometry, room: Room(spot: .desk, activity: .coding, mood: .content, fps: 12))
    #expect(composition.step == .idle(.desk, .content))
    #expect(composition.pix.position.x == geometry.rest(at: .desk).x)
    composition.stop()
}

@MainActor
@Test func composedWakeIsReplacedByEachEventAndCannotReachTheRoutineOnceSupersededOrStopped() throws {
    let execution = RoomExecution()
    execution.build(at: .window)
    let first = try #require(execution.wakes.first)
    #expect(execution.deadlines.first == execution.time + 30)
    let cancellations = execution.cancellations
    execution.composition.refreshTime()
    #expect(execution.cancellations == cancellations + 1)
    execution.time = try #require(execution.deadlines.first)
    let reads = execution.reads
    first() // Deliberately deliver despite cancellation.
    #expect(execution.reads == reads)
    let current = try #require(execution.wakes.last)
    current()
    #expect(execution.reads == reads + 1)
    // A due wake during a Stroll is held for arrival, without another step.
    execution.finishStroll()
    #expect(execution.composition.step == .fidget(.gaze))
    try execution.finish()
    let beforeStop = try #require(execution.wakes.last)
    execution.composition.stop()
    let afterStop = execution.reads
    beforeStop()
    #expect(execution.reads == afterStop)
}

@MainActor
@Test func composedMinuteRefreshesPropsWithOneTimeObservationAndKeepsAnUnchangedGarden() {
    let execution = RoomExecution()
    execution.build()
    defer { execution.composition.stop() }
    #expect(execution.saves.count == 1) // Newly adopted plants are kept.
    let step = execution.composition.step
    let reads = execution.reads
    execution.time += 3 * 3600
    execution.composition.refreshTime()
    #expect(execution.composition.step == step)
    #expect(execution.reads == reads + 1)
    #expect(execution.composition.props.thirstyPlants == Set(Art.plantProps.map(Plant.init)))
    #expect(execution.saves.count == 1)
}

@MainActor
@Test func composedCareSavesTheGardenOnceAndANewCompositionRestoresIt() throws {
    let execution = RoomExecution()
    execution.garden.adopt(Art.plantProps.map(Plant.init), at: execution.time - 4 * 3600, random: { 0 })
    execution.build()
    defer { execution.composition.stop() }
    #expect(execution.saves.isEmpty)
    execution.time += 30
    let wake = try #require(execution.wakes.last)
    wake()
    let plant = Plant(strip: "desk", x: 404)
    #expect(execution.composition.step == .errand(.waterPlant(plant)))
    try execution.finish() // Arrive at the plant: from the desk, on its right, facing it.
    #expect(execution.composition.pix.position.x == 424)
    #expect(CATransform3DEqualToTransform(execution.composition.pix.transform, facingLeft))
    #expect(execution.saves.isEmpty)
    try execution.finish() // Water it.
    #expect(execution.saves.count == 1)
    #expect(!execution.composition.props.thirstyPlants.contains(plant))
    try execution.finish() // Return home.
    #expect(execution.saves.count == 1)
    let restored = RoomExecution()
    restored.garden = execution.saves[0].garden
    #expect(!restored.composition.props.thirstyPlants.contains(plant))
}

@MainActor
@Test func anOrdinaryMinuteTickSavesNothing() {
    let execution = RoomExecution()
    execution.build()
    defer { execution.composition.stop() }
    let saves = execution.saves.count
    execution.time += 60
    execution.composition.refreshTime()
    #expect(execution.saves.count == saves)
}

@MainActor
@Test func startingTheOccasionTourSavesTheDayOnce() {
    let execution = RoomExecution()
    execution.time = Date(timeIntervalSince1970: 1_793_448_000)  // 2026-10-31 12:00 UTC, Halloween
    execution.garden.adopt(Art.plantProps.map(Plant.init), at: execution.time, random: { 0 })  // nothing else to save
    execution.build()
    defer { execution.composition.stop() }
    #expect(execution.composition.step == .tourWalk(perch: 0))
    #expect(execution.saves.count == 1)
    #expect(execution.saves[0].occasionPropsPlacedOn == "2026-10-31")
}

@MainActor
@Test func theDaysOccasionPropsAreFourClassicCellsShownAsPixPlacesThemAndRedrawnByARebuild() throws {
    let fixture = try ArtFixture()
    defer { fixture.remove() }
    let cells = Art.perches.count * Art.occasionProp
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.classic, width: cells, height: Art.occasionProp, shade: 0.2)
    try fixture.draw(Art.occasionPropSheet("halloween"), in: fixture.skin, width: cells, height: Art.occasionProp, shade: 0.9)  // a Skin's own sheet: never shown
    let art = ArtFiles(classicFolder: fixture.classic, skin: fixture.skin)
    // What the sheet looks like loaded from the Classic folder alone, and from the Skin's folder alone.
    let classicBytes = try #require(ArtFiles(classicFolder: fixture.classic).occasionPropSheet(.halloween)?.dataProvider?.data as Data?)
    let skinBytes = try #require(ArtFiles(classicFolder: fixture.skin).occasionPropSheet(.halloween)?.dataProvider?.data as Data?)
    #expect(classicBytes != skinBytes)
    let zone = TimeZone(secondsFromGMT: 0)!
    var time = ISO8601DateFormatter().date(from: "2026-11-05T12:00:00Z")!
    var pending: [@MainActor () -> Void] = []
    let composition = RoomComposition(
        routine: Routine(timeZone: zone, random: { 0 }),
        effects: RoutineEffects(now: { time }, wake: { _, _ in {} }),
        timing: PlaybackTiming(transaction: { animations, completion in animations(); pending.append(completion) }, after: { _, _ in {} }),
        timeZone: zone, art: art)
    let host = CALayer()
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    let room = Room(spot: .desk, activity: .coding, mood: .content, fps: 12)
    func perches() throws -> [CALayer] {
        let stage = try #require(composition.world?.sublayers?.first { $0.name == "occasionProps" })
        return stage.sublayers?.filter { $0.name == "occasionProp" } ?? []
    }
    func finishStep() { pending.removeLast()() }

    composition.build(in: host, geometry: geometry, room: room)  // an ordinary day
    #expect(try perches().isEmpty)
    composition.stop()

    time = ISO8601DateFormatter().date(from: "2026-10-31T12:00:00Z")!
    composition.build(in: host, geometry: geometry, room: room)  // the tour starts at once
    #expect(composition.step == .tourWalk(perch: 0))
    var layers = try perches()
    #expect(layers.count == 4)
    for (index, layer) in layers.enumerated() {
        #expect(layer.frame == geometry.occasionPropRect(perch: index))
        #expect(layer.contentsRect == slot(index, of: 4))
        #expect(layer.magnificationFilter == .nearest)
        let image = try #require(layer.contents) as! CGImage
        #expect(image.width == cells)
        #expect((image.dataProvider?.data as Data?) == classicBytes)
        #expect((image.dataProvider?.data as Data?) != skinBytes)
        #expect(layer.isHidden)
    }
    finishStep()  // at Perch 0
    #expect(composition.step == .placeOccasionProp(perch: 0))
    #expect(layers.map(\.isHidden) == [true, true, true, true])
    finishStep()  // placed
    #expect(composition.props.occasionPropsShown == 1)
    #expect(layers.map(\.isHidden) == [false, true, true, true])
    finishStep()
    finishStep()
    #expect(layers.map(\.isHidden) == [false, false, true, true])

    composition.build(in: host, geometry: geometry, room: room)  // a rebuild mid-tour draws what was placed
    layers = try perches()
    #expect(layers.count == 4 && layers.allSatisfy { !$0.isHidden })

    time = ISO8601DateFormatter().date(from: "2026-11-05T12:00:00Z")!
    composition.refreshTime()
    #expect(try perches().isEmpty)  // an ordinary day again: the Props are gone
    composition.stop()
}

@MainActor
@Test(arguments: [(Spot.couch, Mood.sleepy), (.musicCorner, .content), (.desk, .content)])
func restingParticlesAndTheMugsSteamAreNoCoreAnimationLoops(spot: Spot, mood: Mood) throws {
    let execution = RoomExecution()
    execution.build(at: spot)
    defer { execution.composition.stop() }
    execution.composition.update(to: Room(spot: spot, activity: .other, mood: mood, fps: 6))
    if spot == .desk { try execution.refill() }
    let world = try #require(execution.composition.world)
    let keys = loops(in: world).map(\.key)
    #expect(!keys.contains("flight"), "\(keys)")
    if spot == .desk { #expect(execution.drawing("deskSteam") != nil) }
}
