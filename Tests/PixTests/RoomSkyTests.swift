import AppKit
import Testing
import AmbientCore
@testable import Pix

private func skyTime(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }
private var skyCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}

@MainActor
private func windowSky(ticker: Ticker = TickerWaits().ticker) -> (sky: RoomSky, world: CALayer, life: CALayer) {
    let world = CALayer()
    let occasions = OccasionDrawings(ticker: ticker)
    let sky = RoomSky(occasions: occasions, ticker: ticker)
    let geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    sky.build(in: world, geometry: geometry)
    occasions.build(in: world, geometry: geometry)
    let box = world.sublayers!.first { $0.name == "skyBox" }!
    return (sky, world, box.sublayers!.first { $0.name == "skyLife" }!)
}

@MainActor
@Test func visibleSkyReusesUnchangedDrawingsAndClearsWhenHidden() throws {
    let (sky, world, life) = windowSky()
    let time = skyTime("2026-10-21T12:00:00Z")
    sky.refresh(at: time, calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.isEmpty != false)
    sky.show(true)
    let cloud = try #require(life.sublayers?.first)
    #expect(life.sublayers?.count == 3)
    sky.refresh(at: time + 60, calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.first === cloud)
    sky.show(false)
    #expect(life.sublayers?.isEmpty != false)
    sky.refresh(at: skyTime("2026-12-01T12:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.isEmpty != false)
    sky.show(true)
    #expect(life.sublayers?.contains { $0.name == "flake" } == true)
    sky.stop()
    #expect(life.sublayers?.isEmpty != false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func snowChangesAtMidnightWithoutADaylightChange() {
    let (sky, world, life) = windowSky()
    sky.show(true)
    sky.refresh(at: skyTime("2026-11-30T23:59:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "flake" } == false)
    sky.refresh(at: skyTime("2026-12-01T00:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.filter { $0.name == "flake" }.count == 10)
    sky.refresh(at: skyTime("2027-02-01T00:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "flake" } == false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func visibleSkyHasNoAnimationsToCapAndThinsTheSnowOnBattery() {
    let (sky, world, life) = windowSky()
    let time = skyTime("2026-12-01T12:00:00Z")
    sky.show(true)
    sky.refresh(at: time, calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.filter { $0.name == "flake" }.count == 10)
    sky.refresh(at: time, calendar: skyCalendar, fps: 6)
    #expect(life.sublayers?.filter { $0.name == "flake" }.count == 5)
    #expect(life.sublayers?.allSatisfy { ($0.animationKeys() ?? []).isEmpty } == true, "the ticker moves the sky")
    withExtendedLifetime(world) {}
}

@MainActor
@Test func halloweenSkyEntersAndLeavesItsSeasonWhileVisible() {
    let (sky, world, life) = windowSky()
    sky.show(true)
    sky.refresh(at: skyTime("2026-10-23T23:59:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "bat" } == false)
    sky.refresh(at: skyTime("2026-10-24T00:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.filter { $0.name == "bat" }.count == 3)
    sky.refresh(at: skyTime("2026-11-02T00:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "bat" } == false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func changingTimeZoneUpdatesTheSkyAtTheSameInstant() {
    let (sky, world, life) = windowSky()
    let time = skyTime("2026-10-21T12:00:00Z")
    sky.show(true)
    sky.refresh(at: time, calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "cloud" } == true)
    var calendar = skyCalendar
    calendar.timeZone = TimeZone(secondsFromGMT: 10 * 3600)!
    sky.refresh(at: time, calendar: calendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "star" } == true)
    #expect(life.sublayers?.contains { $0.name == "cloud" } == false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test(arguments: [("2026-12-25T22:00:00Z", "bulb", true), ("2026-12-27T22:00:00Z", "bulb", false), ("2026-12-25T12:00:00Z", "bulb", false),
                  ("2027-01-01T22:00:00Z", "burst", true), ("2027-01-02T22:00:00Z", "burst", false), ("2027-01-01T12:00:00Z", "burst", false)])
func anOccasionsOwnTreatShowsInTheWindowAtNightOnItsDay(time: String, key: String, shown: Bool) {
    let (sky, world, life) = windowSky()
    sky.show(true)
    sky.refresh(at: skyTime(time), calendar: skyCalendar, fps: 12)
    #expect((life.sublayers?.contains { $0.name == key } == true) == shown)
    let other = key == "bulb" ? "burst" : "bulb"  // each Occasion draws only its own
    #expect(life.sublayers?.contains { $0.name == other } == false)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func halloweenKeepsTheSeasonsMoonAndBatsAndAddsNothingElse() {
    let (sky, world, life) = windowSky()
    sky.show(true)
    sky.refresh(at: skyTime("2026-10-31T22:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.filter { $0.name == "bat" }.count == 3)
    #expect(life.sublayers?.contains { $0.name == "bulb" || $0.name == "burst" } == false)
    sky.refresh(at: skyTime("2026-10-31T12:00:00Z"), calendar: skyCalendar, fps: 12)
    #expect(life.sublayers?.contains { $0.name == "bat" } == false)
    withExtendedLifetime(world) {}
}

/// Fires the ticker up to `seconds` and records each layer's look every time it changes, with the time.
@MainActor
private func watch(_ layers: [CALayer], on waits: TickerWaits, for seconds: Double) -> [[(time: Double, position: CGPoint, opacity: Float)]] {
    var seen = layers.map { [(time: waits.clock, position: $0.position, opacity: $0.opacity)] }
    while let target = waits.targets.last, target <= seconds {
        waits.fire()
        for (i, layer) in layers.enumerated() where (layer.position, layer.opacity) != (seen[i].last!.position, seen[i].last!.opacity) {
            seen[i].append((waits.clock, layer.position, layer.opacity))
        }
    }
    return seen
}

@MainActor
private func skyWatching(_ time: String, fps: Int = 1000) -> (waits: TickerWaits, sky: RoomSky, life: CALayer, world: CALayer) {
    let waits = TickerWaits()
    waits.ticker.fps = fps
    let (sky, world, life) = windowSky(ticker: waits.ticker)
    sky.show(true)
    sky.refresh(at: skyTime(time), calendar: skyCalendar, fps: fps)
    return (waits, sky, life, world)
}

@MainActor
@Test func starsTwinkleInFourStepsUpAndDownOverTheirPeriod() throws {
    let (waits, _, life, world) = skyWatching("2026-10-21T22:00:00Z")
    let stars = try #require(life.sublayers?.filter { $0.name == "star" })
    #expect(stars.count == Int(life.bounds.width / 20))
    let levels: [Float] = [0.3, 0.55, 0.8, 1, 0.8, 0.55]
    for star in stars { #expect(waits.ticker.has("sky\(ObjectIdentifier(star).hashValue)")) }
    for changes in watch(stars, on: waits, for: 30) {
        #expect(changes.count > 6 && changes.allSatisfy { levels.contains($0.opacity) })
        let at = changes.dropFirst().map(\.time), steps = zip(at.dropFirst(), at).map { $0 - $1 }
        // Six evenly spaced changes per period (2...5 s), each to the next level along 0.3, 0.55, 0.8, 1, 0.8, 0.55.
        #expect(steps.allSatisfy { abs($0 - steps[0]) < 3e-3 && (2.0 / 6 - 3e-3...5.0 / 6 + 3e-3).contains($0) })
        let ups = [Float(0.3): [Float(0.55)], 0.55: [0.8, 0.3], 0.8: [1, 0.55], 1: [0.8]]
        #expect(zip(changes.dropFirst(), changes).allSatisfy { ups[$1.opacity]!.contains($0.opacity) })
        #expect(Set(changes.map(\.opacity)) == [0.3, 0.55, 0.8, 1])
    }
    withExtendedLifetime(world) {}
}

@MainActor
@Test func theShootingStarSchedulesNothingBetweenFlightsAndFliesInWholePointsFadingOut() throws {
    let (waits, _, life, world) = skyWatching("2026-10-21T22:00:00Z")
    let streak = try #require(life.sublayers?.first { $0.name == "shootingStar" })
    let watched = watch([streak], on: waits, for: 400)[0], seen = watched.dropFirst()
    let width = life.bounds.width, height = life.bounds.height
    // Flights: changes less than a second apart belong together; a flight is one gap shorter than a second at most.
    var flights: [[(time: Double, position: CGPoint, opacity: Float)]] = []
    for change in seen {
        if let last = flights.last?.last, change.time - last.time < 1 { flights[flights.count - 1].append(change) } else { flights.append([change]) }
    }
    // The offset is random, so the watch may begin or end during a flight; one seen only in part doesn't count.
    if watched[0].opacity > 0 { flights.removeFirst() }
    if watched.last!.opacity > 0 { flights.removeLast() }
    #expect(flights.count >= 3)
    for flight in flights {
        #expect(flight.last!.time - flight[0].time < 1 && flight[0].opacity == 1 && flight.last!.opacity == 0)
        #expect(flight.allSatisfy { $0.position.x == $0.position.x.rounded() && $0.position.y == $0.position.y.rounded() })
        #expect(flight[0].position == CGPoint(x: (width * 0.2).rounded(), y: height - 2))
        #expect(flight.last!.position == CGPoint(x: width * 0.6, y: 4))
        #expect(zip(flight.dropFirst(), flight).allSatisfy { $0.position.x >= $1.position.x && $0.position.y <= $1.position.y + 0 && $0.opacity <= $1.opacity || $0.opacity == $1.opacity })
        #expect(Set(flight.map(\.opacity)).isSuperset(of: [1, 0.75, 0.5, 0.25, 0]))
    }
    for (a, b) in zip(flights.dropFirst(), flights) { #expect((90 - 1e-3...120 + 1e-3).contains(a[0].time - b[0].time)) }
    withExtendedLifetime(world) {}
}

@MainActor
@Test func cloudsMoveOnePointPerStepAtTheirSpeedAndLoop() throws {
    let (waits, _, life, world) = skyWatching("2026-10-21T12:00:00Z")
    let clouds = try #require(life.sublayers?.filter { $0.name == "cloud" })
    #expect(clouds.count == 3)
    let run = life.bounds.width + 2 * Art.cloud.width
    for changes in watch(clouds, on: waits, for: 200) {
        let xs = changes.map(\.position.x)
        let wraps = zip(xs.dropFirst(), xs).filter { $0 < $1 }
        #expect(!wraps.isEmpty && wraps.allSatisfy { $0 == -Art.cloud.width && $1 == life.bounds.width + Art.cloud.width })
        #expect(zip(xs.dropFirst(), xs).filter { $0 > $1 }.allSatisfy { $0 - $1 == 1 })
        let steps = zip(changes.dropFirst(2), changes.dropFirst()).filter { $0.position.x > $1.position.x && $1.position.x > -Art.cloud.width }.map { $0.time - $1.time }  // (the step off the start is half as long)
        let duration = steps.reduce(0, +) / Double(steps.count) * Double(run)
        #expect((50 - 1e-2...90 + 1e-2).contains(duration), "a lap lasts \(duration)")
        #expect(steps.allSatisfy { abs($0 - steps[0]) < 3e-3 })  // at 1000 fps, changes within a millisecond share a firing
    }
    withExtendedLifetime(world) {}
}

@MainActor
@Test func flakesFollowThePathInWholePointsAndLoop() throws {
    let (waits, _, life, world) = skyWatching("2026-12-01T12:00:00Z")
    let flakes = try #require(life.sublayers?.filter { $0.name == "flake" })
    let height = life.bounds.height
    for changes in watch(flakes, on: waits, for: 25) {
        #expect(changes.allSatisfy { $0.position.x == $0.position.x.rounded() && $0.position.y == $0.position.y.rounded() })
        let drops = zip(changes.dropFirst(), changes)
        let wraps = drops.filter { $0.position.y > $1.position.y }
        #expect(!wraps.isEmpty && wraps.allSatisfy { $0.position.y == height + 1 && $1.position.y == -1 })
        #expect(drops.filter { $0.position.y < $1.position.y }.allSatisfy { abs($0.position.x - $1.position.x) <= 1 && $1.position.y - $0.position.y <= 1 + 1e-9 })
        #expect(zip(changes.dropFirst(), changes).filter { $0.time - $1.time < 1e-9 }.isEmpty)  // never two at once
        let laps = changes.indices.filter { $0 > 0 && changes[$0].position.y > changes[$0 - 1].position.y }
        if laps.count >= 2 { #expect((6 - 1e-3...10 + 1e-3).contains(changes[laps[1]].time - changes[laps[0]].time)) }
    }
    withExtendedLifetime(world) {}
}

@MainActor
@Test(arguments: [30, 12])
func theSameNumberOfFlakesFallAtTwelveAndThirty(fps: Int) {
    let (_, _, life, world) = skyWatching("2026-12-01T12:00:00Z", fps: fps)
    #expect(life.sublayers?.filter { $0.name == "flake" }.count == 10)
    withExtendedLifetime(world) {}
}

@MainActor
@Test func hidingOrStoppingTheSkyRemovesEverythingTheTickerChanges() throws {
    for stop in [false, true] {
        let (waits, sky, life, world) = skyWatching("2026-12-01T22:00:00Z")
        let layers = try #require(life.sublayers?.filter { ["star", "shootingStar", "flake"].contains($0.name ?? "") })
        #expect(!layers.isEmpty && layers.allSatisfy { waits.ticker.has("sky\(ObjectIdentifier($0).hashValue)") })
        if stop { sky.stop() } else { sky.show(false) }
        #expect(layers.allSatisfy { !waits.ticker.has("sky\(ObjectIdentifier($0).hashValue)") })
        let before = layers.map { ($0.position, $0.opacity) }
        waits.clock += 60
        waits.works.forEach { $0() }
        #expect(zip(layers, before).allSatisfy { ($0.position, $0.opacity) == $1 })
        withExtendedLifetime(world) {}
    }
}

@MainActor
@Test func theWindowsOwnDrawingsAreNoCoreAnimationLoops() throws {
    for time in ["2026-10-21T22:00:00Z", "2026-10-21T12:00:00Z", "2026-12-01T12:00:00Z", "2026-12-01T22:00:00Z"] {
        let (_, _, life, world) = skyWatching(time, fps: 6)
        let own = try #require(life.sublayers?.filter { ["star", "shootingStar", "cloud", "flake"].contains($0.name ?? "") })
        #expect(own.count >= 3 && own.allSatisfy { ($0.animationKeys() ?? []).isEmpty }, "\(time)")
        withExtendedLifetime(world) {}
    }
}

private struct Seen: Equatable {
    var opacity: Float
    var frame: CGRect
    var contentsRect: CGRect
}

/// Fires the ticker up to `seconds` and records each layer's look every time it changes, with the time.
@MainActor
private func seen(_ layers: [CALayer], on waits: TickerWaits, for seconds: Double) -> [[(time: Double, look: Seen)]] {
    func look(_ layer: CALayer) -> Seen { Seen(opacity: layer.opacity, frame: layer.frame, contentsRect: layer.contentsRect) }
    var all = layers.map { [(time: waits.clock, look: look($0))] }
    var fires = 0
    while let target = waits.targets.last, target <= seconds, fires < 100_000 {
        waits.fire()
        fires += 1
        for (i, layer) in layers.enumerated() where look(layer) != all[i].last!.look { all[i].append((waits.clock, look(layer))) }
    }
    return all
}

@MainActor
@Test func coloredLightsTwinkleInFourStepsOverTheirPeriod() throws {
    let (waits, _, life, world) = skyWatching("2026-12-25T22:00:00Z")
    let bulbs = try #require(life.sublayers?.filter { $0.name == "bulb" })
    #expect(bulbs.count == Int(life.bounds.width / 8))
    for changes in seen(bulbs, on: waits, for: 30) {
        let levels: [Float] = [1, 0.65, 0.3, 0.65]
        let legal = Set((0..<4).map { [levels[$0], levels[($0 + 1) % 4]] })
        #expect(zip(changes.dropFirst(), changes).allSatisfy { legal.contains([$1.look.opacity, $0.look.opacity]) })
        #expect(Set(changes.map(\.look.opacity)) == [1, 0.65, 0.3])
        let at = changes.dropFirst().map(\.time), steps = zip(at.dropFirst(), at).map { $0 - $1 }
        #expect(steps.count > 8 && steps.allSatisfy { abs($0 - steps[0]) < 3e-3 && (0.25 - 3e-3...0.5 + 3e-3).contains($0) })  // four per 1-2 s
    }
    withExtendedLifetime(world) {}
}

@MainActor
@Test func fireworksSwellInWholePointsAndFadeInStepsOverTheirPeriod() throws {
    let (waits, _, life, world) = skyWatching("2027-01-01T22:00:00Z")
    let bursts = try #require(life.sublayers?.filter { $0.name == "burst" })
    #expect(bursts.count == 3)
    for changes in seen(bursts, on: waits, for: 40) {
        let looks = changes.map(\.look)
        #expect(looks.allSatisfy { $0.frame.width == $0.frame.height && $0.frame.width == $0.frame.width.rounded() && $0.frame.origin.x == $0.frame.origin.x.rounded() && $0.frame.origin.y == $0.frame.origin.y.rounded() })
        #expect(Set(looks.map(\.frame.width)) == [1, 2, 3, 4, 5, 6])  // 0.2 to 1.5 of 4 points
        #expect(Set(looks.map(\.opacity)) == [1, 0.8, 0.4, 0])
        // Each lap restarts at the smallest, brightest burst, and from there nothing shrinks or brightens until the next.
        let starts = changes.indices.filter { $0 > 0 && changes[$0].look.frame.width < changes[$0 - 1].look.frame.width }
        #expect(starts.count >= 10)
        for (a, b) in zip(starts, starts.dropFirst()) {
            #expect(changes[a].look.frame.width == 1 && changes[a].look.opacity == 1)
            #expect(zip(changes[a..<b].dropFirst(), changes[a..<b]).allSatisfy { $0.look.frame.width >= $1.look.frame.width && $0.look.opacity <= $1.look.opacity })
            #expect((2 - 1e-3...3 + 1e-3).contains(changes[b].time - changes[a].time), "a period lasts \(changes[b].time - changes[a].time)")
        }
    }
    withExtendedLifetime(world) {}
}

@MainActor
@Test func batsFlapEveryTwoTenthsAndFlyInWholePointsAcrossThePaneAndLoop() throws {
    let (waits, _, life, world) = skyWatching("2026-10-31T22:00:00Z")
    let bats = try #require(life.sublayers?.filter { $0.name == "bat" })
    #expect(bats.count == 3)
    let size = Halloween.bat, width = life.bounds.width
    for changes in seen(bats, on: waits, for: 40) {
        let flaps = zip(changes.dropFirst(), changes).filter { $0.look.contentsRect != $1.look.contentsRect }
        #expect(flaps.count > 150 && Set(changes.map(\.look.contentsRect.origin.x)).count == 2)
        let flapTimes = Set(changes.indices.dropFirst().filter { changes[$0].look.contentsRect != changes[$0 - 1].look.contentsRect }.map { (changes[$0].time * 1000).rounded() / 1000 })
        #expect(flapTimes.contains { abs($0 - 0.2) < 2e-3 } && flapTimes.contains { abs($0 - 0.4) < 2e-3 })
        let origins = changes.map(\.look.frame.origin)
        #expect(origins.allSatisfy { $0.x == $0.x.rounded() && $0.y == $0.y.rounded() })
        let moves = changes.indices.dropFirst().filter { changes[$0].look.frame.origin != changes[$0 - 1].look.frame.origin }
        let wraps = moves.filter { origins[$0].x < origins[$0 - 1].x }
        #expect(!wraps.isEmpty && wraps.allSatisfy { origins[$0].x == (-1.5 * size.width).rounded() && origins[$0 - 1].x >= width + size.width / 2 - 1 })
        #expect(moves.filter { !wraps.contains($0) }.allSatisfy { origins[$0].x - origins[$0 - 1].x <= 1 })  // a point at a time
        if wraps.count >= 2 {
            let lap = changes[wraps[1]].time - changes[wraps[0]].time
            #expect((9 - 1e-2...14 + 1e-2).contains(lap), "a lap lasts \(lap)")
        }
    }
    withExtendedLifetime(world) {}
}

@MainActor
@Test(arguments: ["2026-10-31T22:00:00Z", "2026-12-25T22:00:00Z", "2027-01-01T22:00:00Z"])
func clearingTheSkyTakesTheOccasionsTreatsOffTheTicker(time: String) throws {
    for stop in [false, true] {
        let (waits, sky, life, world) = skyWatching(time)
        let treats = try #require(life.sublayers?.filter { ["bat", "bulb", "burst"].contains($0.name ?? "") })
        let keys = treats.flatMap { layer in ["flap", "fly", "bulb", "burst"].map { $0 + "\(ObjectIdentifier(layer).hashValue)" } }
        #expect(!treats.isEmpty && treats.allSatisfy { $0.animationKeys() == nil } && keys.contains { waits.ticker.has($0) })
        if stop { sky.stop() } else { sky.show(false) }
        #expect(keys.allSatisfy { !waits.ticker.has($0) })
        let before = treats.map { ($0.opacity, $0.frame, $0.contentsRect) }
        waits.clock += 60
        waits.works.forEach { $0() }
        #expect(zip(treats, before).allSatisfy { ($0.opacity, $0.frame, $0.contentsRect) == $1 })
        withExtendedLifetime(world) {}
    }
}
