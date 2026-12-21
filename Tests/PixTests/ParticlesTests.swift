import AppKit
import Testing
import AmbientCore
@testable import Pix

@MainActor
@Test func finiteFlightsRespectLifetimeStaggerAndFrameCap() throws {
    let host = CALayer()
    let origin = CGPoint(x: 10, y: 12)
    let particles = Particles.draw("heart", count: 3, every: 0.45, from: origin, in: host,
                                   rise: 10, life: 1.6, flights: 1, fps: 6)
    #expect(host.sublayers == particles)
    let flights = try particles.map { try #require($0.animation(forKey: "flight") as? CAAnimationGroup) }
    for (particle, flight) in zip(particles, flights) {
        #expect(particle.position == origin && particle.opacity == 0)
        #expect(flight.duration == 1.6 && flight.repeatCount == 1)
        #expect(flight.preferredFrameRateRange.maximum == 6)
        #expect(flight.animations?.allSatisfy { $0.duration == 1.6 } == true)
    }
    #expect(abs((flights[1].beginTime - flights[0].beginTime) - 0.15) < 0.02)
    #expect(abs((flights[2].beginTime - flights[1].beginTime) - 0.15) < 0.02)
    let steam = Particles.draw("steam", count: 1, every: 12, from: origin, in: host, fps: 12)
    let flight = try #require(steam[0].animation(forKey: "flight") as? CAAnimationGroup)
    #expect(flight.duration == 12 && flight.repeatCount == .infinity)
}

@MainActor
@Test func aRestingParticleRisesInWholePointsFadesInStepsAndRepeatsEveryPeriod() throws {
    let waits = TickerWaits()
    waits.ticker.fps = 1000
    let host = CALayer()
    let origin = CGPoint(x: 10, y: 12)
    // The resting zzz: two, every 3.5 s, rising 10 over a life of 2.5 s.
    let zs = Particles.draw("zzz", count: 2, every: 3.5, from: origin, in: host, rise: 10, life: 2.5, ticker: waits.ticker, fps: 12)
    #expect(zs.allSatisfy { $0.animation(forKey: "flight") == nil && waits.ticker.has(Particles.key($0)) })
    #expect(zs.allSatisfy { $0.position == origin && $0.opacity == 0 })  // invisible until its flight starts
    var seen: [[(time: Double, position: CGPoint, opacity: Float)]] = [[], []]
    var last = [(origin, Float(0)), (origin, Float(0))]
    while let target = waits.targets.last, target <= 8 {
        waits.fire()
        for (i, z) in zs.enumerated() where (z.position, z.opacity) != (last[i].0, last[i].1) {
            seen[i].append((waits.clock, z.position, z.opacity))
            last[i] = (z.position, z.opacity)
        }
    }
    for (i, flights) in seen.enumerated() {
        let begin = Double(i) * 3.5 / 2
        let first = flights.filter { $0.time < begin + 3.5 - 1e-9 }
        // Whole points: every position is the origin plus a whole number of points, never moving down, ending at the full rise.
        #expect(first.allSatisfy { $0.position.x == $0.position.x.rounded() && $0.position.y == $0.position.y.rounded() })
        let rises = first.map { $0.position.y - origin.y }
        #expect(rises.dropLast() == Array(rises.dropLast()).sorted() && rises.dropLast().max() == 10)
        // Sway: the same each flight, whole points, reaching one of today's 2...6 either side.
        let sway = abs(first.map { $0.position.x - origin.x }.max { abs($0) < abs($1) }!)
        #expect((2...6).contains(sway))
        // The fade: half, full, half, gone, at 0.075, 0.15, 0.8 and 1 of the life.
        let fade = first.filter { change in [0.075, 0.15, 0.8, 1].contains { f in abs(change.time - begin - f * 2.5) < 1e-6 } }
        #expect(fade.map(\.opacity) == [0.5, 1, 0.5, 0])
        #expect(first.last?.opacity == 0 && first.last?.position == origin && abs(first.last!.time - begin - 2.5) < 1e-6)
        // It repeats every period: the second flight is the first, 3.5 s later.
        let second = flights.filter { $0.time >= begin + 3.5 - 1e-9 && $0.time < begin + 7 - 1e-9 }
        #expect(second.map(\.position) == first.map(\.position) && second.map(\.opacity) == first.map(\.opacity))
        #expect(zip(first, second).allSatisfy { abs($1.time - $0.time - 3.5) < 1e-6 })
        // Ten rise steps, plus the fade's half in, half out and the end (the full-in step lands with a rise step): 13.
        #expect(first.count == 13)
    }
    #expect(abs(seen[1][0].time - seen[0][0].time - 1.75) < 0.3)  // the second starts half a period later
}

@MainActor
@Test func particleChangesNeverComeCloserThanTheCapAndAreNeverNoOps() {
    let waits = TickerWaits()
    waits.ticker.fps = 4
    let host = CALayer()
    let origin = CGPoint(x: 10, y: 12)
    let zs = Particles.draw("zzz", count: 2, every: 3.5, from: origin, in: host, rise: 10, life: 2.5, ticker: waits.ticker, fps: 4)
    var times: [Double] = []
    var before = zs.map { ($0.position, $0.opacity) }
    while let target = waits.targets.last, target <= 14 {
        waits.fire()
        let now = zs.map { ($0.position, $0.opacity) }
        #expect(zip(now, before).contains { $0 != $1 }, "a change at \(waits.clock) changed nothing")
        before = now
        times.append(waits.clock)
    }
    #expect(times.count > 10 && zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= 0.25 - 1e-9 })
}

@MainActor
@Test func removingAParticleStopsTheTickerMovingIt() {
    let waits = TickerWaits()
    let host = CALayer()
    let zs = Particles.draw("zzz", count: 2, every: 3.5, from: .zero, in: host, ticker: waits.ticker, fps: 12)
    Particles.stop(zs, on: waits.ticker)
    #expect(zs.allSatisfy { !waits.ticker.has(Particles.key($0)) })
}
