import AppKit
import AmbientCore

/// Draws rising Emote flights synchronously; callers retain ownership and completion transactions.
@MainActor
enum Particles {
    // CAEmitterLayer ignored the frame cap and tripled TouchBarServer CPU on battery; use pixel flights.
    /// `count` sprites rising from `origin` in `host`, staggered over `period`, each making flights forever on `ticker`
    /// (ADR 0002): whole points and stepped fades instead of Core Animation, which must never loop endlessly.
    static func draw(_ sprite: String, count: Int, every period: Double, from origin: CGPoint, in host: CALayer?,
                     rise: CGFloat = 8, life: Double = 2, ticker: Ticker, art: ArtFiles = ArtFiles()) -> [CALayer] {
        make(sprite, count: count, every: period, from: origin, in: host, art: art) { particle, i, sway in
            host?.addSublayer(particle)
            fly(particle, on: ticker, from: origin, sway: sway.rounded(), rise: rise, life: life, lap: max(period, life), start: Double(i) * period / Double(count))
        }
    }

    /// Like `draw`, but each sprite makes only `flights` flights, on Core Animation. Inside a Moment they must end: the
    /// Moment ends when everything it started has.
    static func drawFinite(_ sprite: String, count: Int, every period: Double, from origin: CGPoint, in host: CALayer?,
                           rise: CGFloat = 8, life: Double = 2, flights: Float, fps: Int, art: ArtFiles = ArtFiles()) -> [CALayer] {
        make(sprite, count: count, every: period, from: origin, in: host, art: art) { particle, i, sway in
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = [origin, CGPoint(x: origin.x + sway / 2, y: origin.y + rise / 2), CGPoint(x: origin.x + sway, y: origin.y + rise)]
                .map { NSValue(point: $0) }
            move.duration = life
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0, 1, 1, 0]
            fade.keyTimes = [0, 0.15, 0.6, 1]
            fade.duration = life
            let flight = CAAnimationGroup()
            flight.animations = [move, fade]
            flight.duration = max(period, life)
            flight.repeatCount = flights
            flight.beginTime = CACurrentMediaTime() + Double(i) * period / Double(count)
            flight.preferredFrameRateRange = capped(fps)
            particle.add(flight, forKey: "flight")
            host?.addSublayer(particle)
        }
    }

    /// `count` invisible sprites at `origin`, each handed to `start` with its index and its sway.
    private static func make(_ sprite: String, count: Int, every period: Double, from origin: CGPoint, in host: CALayer?, art: ArtFiles,
                             start: (CALayer, Int, CGFloat) -> Void) -> [CALayer] {
        guard host != nil else { return [] }
        return (0..<count).map { i in
            let particle = pixelCrisp(art.image("emotes"))
            particle.contentsRect = emoteSlot(sprite)
            particle.bounds = CGRect(x: 0, y: 0, width: 6, height: 6)
            particle.position = origin
            particle.opacity = 0  // invisible between flights
            start(particle, i, CGFloat.random(in: 2...6) * (Bool.random() ? 1 : -1))
            return particle
        }
    }

    /// The ticker's key for a particle `draw` gave it; removing the particle's layer means removing this too.
    static func key(_ particle: CALayer) -> String { Ticker.key("particle", for: particle) }

    static func stop(_ particles: [CALayer], on ticker: Ticker) { particles.forEach { ticker.remove(key($0)) } }

    /// One flight per `lap`, the first `start` seconds from now. Position is the straight path of today's keyframes
    /// rounded to a whole point (one step up each time the rise passes a half point; the sway follows), and the fade
    /// [0, 1, 1, 0] at [0, 0.15, 0.6, 1] of the life holds its in-between value at the middle of each ramp: half
    /// visible from 0.075, full from 0.15, half again from 0.8 (the middle of the way out), gone, and back at the
    /// origin, at the end of the life. A change is scheduled only where position or opacity actually differs.
    private static func fly(_ particle: CALayer, on ticker: Ticker, from origin: CGPoint, sway: CGFloat, rise: CGFloat, life: Double,
                            lap: Double, start: Double) {
        let steps = max(1, Int(rise))
        func state(_ f: Double) -> (step: Int, opacity: Float) {
            guard f < 1 - 1e-9 else { return (0, 0) }
            let opacity: Float = f < 0.075 - 1e-9 ? 0 : f < 0.15 - 1e-9 ? 0.5 : f < 0.8 - 1e-9 ? 1 : 0.5
            return (Int(Double(steps) * f + 0.5 + 1e-9), opacity)
        }
        var shown = state(1)
        let changes: [(at: Double, step: Int, opacity: Float)] = (((1...steps).map { (Double($0) - 0.5) / Double(steps) } + [0.075, 0.15, 0.8, 1])
            .sorted()).compactMap { f in
            let next = state(f)
            defer { shown = next }
            return next == shown ? nil : (f * life, next.step, next.opacity)
        }
        let begin = ticker.time + start
        ticker.register(key(particle)) { [weak particle] after in
            var n = max(0, Int(((after - begin) / lap).rounded(.down)))
            while true {
                for change in changes where begin + Double(n) * lap + change.at > after {
                    return Ticker.Change(due: begin + Double(n) * lap + change.at) {
                        particle?.position = CGPoint(x: origin.x + (sway * Double(change.step) / Double(steps)).rounded(), y: origin.y + CGFloat(change.step))
                        particle?.opacity = change.opacity
                    }
                }
                n += 1
            }
        }
    }
}
