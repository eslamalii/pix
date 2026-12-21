import AppKit
import AmbientCore

/// The sky's colors for each time of day.
private extension Daylight {
    var sky: (top: UInt32, bottom: UInt32) {
        switch self {
        case .dawn: (0x6e5aa8, 0xffb37a)
        case .day: (0x4aa3ff, 0xbfe3ff)
        case .dusk: (0x5b3f8f, 0xff8a5c)
        case .night: (0x0b1026, 0x24305e)
        }
    }
}

/// The window sky's drawings on the ticker, keeping their keys so all come off it before the layers go.
@MainActor
final class SkyCycles {
    private let ticker: Ticker
    private var keys: [String] = []

    init(ticker: Ticker) { self.ticker = ticker }

    /// Plays `appearance(f)` on a sky drawing's layer on the ticker forever, tracking the key for `clear`.
    func cycle<Appearance: Equatable & Sendable>(_ layer: CALayer, _ name: String, every lap: Double, offset: Double, samples: Int,
                                        appearance: (Double) -> Appearance, apply: @escaping @MainActor (CALayer, Appearance) -> Void) {
        let key = Ticker.key(name, for: layer)
        keys.append(key)
        ticker.cycle(key, every: lap, offset: offset, samples: samples, appearance: appearance) { [weak layer] appearance in
            if let layer { apply(layer, appearance) }
        }
    }

    /// The sky's layers are going: nothing may change them now.
    func clear() {
        keys.forEach(ticker.remove)
        keys = []
    }
}

/// Owns the visible window's sky and all conditions that invalidate its drawings.
/// Playback supplies visibility; the destination Spot never decides what is visible.
@MainActor
final class RoomSky {
    private struct Conditions: Equatable {
        var daylight: Daylight
        var snows: Bool
        var treats: OccasionDrawings.SkyTreats?
        var fps: Int
    }

    private let sky = CAGradientLayer(), skyBox = CALayer(), skyLife = CALayer()
    private let occasions: OccasionDrawings
    private let art: ArtFiles
    private let cycles: SkyCycles
    private var conditions: Conditions?
    private var drawn: Conditions?
    private var visible = false
    private var fps = 12

    init(occasions: OccasionDrawings, ticker: Ticker, art: ArtFiles = ArtFiles()) {
        self.occasions = occasions
        cycles = SkyCycles(ticker: ticker)
        self.art = art
    }

    func build(in world: CALayer, geometry: RoomGeometry) {
        skyBox.name = "skyBox"
        skyLife.name = "skyLife"
        skyBox.frame = geometry.rect(Art.windowPane, on: "window")
        skyBox.masksToBounds = true
        sky.frame = skyBox.bounds
        skyLife.frame = skyBox.bounds
        skyBox.sublayers = [sky, skyLife]
        world.addSublayer(skyBox)
        drawn = nil
    }

    func refresh(at time: Date, calendar: Calendar, fps: Int) {
        self.fps = fps
        let daylight = Daylight(hour: calendar.component(.hour, from: time))
        withoutAnimation { sky.colors = [color(daylight.sky.bottom), color(daylight.sky.top)] }
        let treats = occasions.paint(daylight, at: time, calendar: calendar)
        conditions = Conditions(daylight: daylight, snows: Occasion.snows(inMonth: calendar.component(.month, from: time)),
                                treats: treats, fps: fps)
        drawIfNeeded()
    }

    func show(_ visible: Bool) {
        self.visible = visible
        if visible {
            drawIfNeeded()
        } else {
            clearSkyLife()
            drawn = nil
        }
    }

    func stop() {
        show(false)
        skyBox.removeFromSuperlayer()
        conditions = nil
    }

    /// Removes the sky's drawings and, with them, what the ticker changes: it must never touch a removed layer.
    private func clearSkyLife() {
        cycles.clear()
        skyLife.sublayers = nil
    }

    private struct Appearance: Equatable {
        var position: CGPoint
        var opacity: Float = 1
    }

    /// Plays `appearance(f)` on the ticker (ADR 0002) forever; see `Ticker.cycle`.
    private func cycle(_ layer: CALayer, every lap: Double, offset: Double, samples: Int, appearance: (Double) -> Appearance) {
        cycles.cycle(layer, "sky", every: lap, offset: offset, samples: samples, appearance: appearance) {
            $0.position = $1.position
            $0.opacity = $1.opacity
        }
    }

    private func drawIfNeeded() {
        guard visible, let conditions, conditions != drawn else { return }
        fillSky(for: conditions.daylight, treats: conditions.treats)
        drawn = conditions
    }

    /// Stars and a rare shooting star at night, drifting clouds by day, and snow in winter, clipped to the window pane.
    private func fillSky(for daylight: Daylight, treats: OccasionDrawings.SkyTreats?) {
        clearSkyLife()
        let pane = skyBox.bounds
        switch daylight {
        case .night:
            for _ in 0..<Int(pane.width / 20) {  // one star per 20 points of window
                let star = pixelCrisp(art.image("emotes"))
                star.contentsRect = emoteSlot("star")
                star.frame = CGRect(x: .random(in: 0...(pane.width - 8)), y: .random(in: 4...(pane.height - 8)), width: 8, height: 8)
                star.name = "star"
                // 0.3 up to 1 and back over a random 2-5 s, in four steps of opacity.
                let levels: [Float] = [0.3, 0.55, 0.8, 1, 0.8, 0.55]
                cycle(star, every: .random(in: 2...5), offset: .random(in: 0...5), samples: 6) {
                    Appearance(position: star.position, opacity: levels[Int($0 * 6 + 1e-9) % 6])
                }
                skyLife.addSublayer(star)
            }
            let streak = CALayer()
            streak.name = "shootingStar"
            streak.bounds = CGRect(x: 0, y: 0, width: 4, height: 1)
            streak.backgroundColor = color(0xffffff)
            let every = Double.random(in: 90...120)  // a rare treat, for under a second
            let from = CGPoint(x: pane.width * 0.2, y: pane.height - 2), to = CGPoint(x: pane.width * 0.6, y: 4)
            let flight = 0.007  // of the lap
            let points = Int(max(abs(to.x - from.x), abs(to.y - from.y)).rounded(.up))
            cycle(streak, every: every, offset: .random(in: 0...every), samples: Int((4 * Double(points) / flight).rounded(.up))) { f in
                let g = f / flight
                guard g < 1 else { return Appearance(position: to, opacity: 0) }  // gone; nothing moves until the next flight
                return Appearance(position: CGPoint(x: (from.x + (to.x - from.x) * g).rounded(), y: (from.y + (to.y - from.y) * g).rounded()),
                            opacity: Float(1 - (g * 4).rounded(.down) / 4))
            }
            skyLife.addSublayer(streak)
        case .day, .dawn:
            for i in 0..<3 {
                let cloud = pixelCrisp(art.image("cloud"))
                cloud.frame = CGRect(x: 0, y: CGFloat(4 + i * 4), width: Art.cloud.width, height: Art.cloud.height)
                cloud.name = "cloud"
                let run = Int((pane.width + 2 * Art.cloud.width).rounded())  // a whole point per step, a lap of the pane in 50-90 s
                let duration = Double.random(in: 50...90)
                cycle(cloud, every: duration, offset: .random(in: 0...90), samples: 2 * run) { f in
                    Appearance(position: CGPoint(x: -Art.cloud.width + CGFloat(Int(Double(run) * f + 0.5 + 1e-9)), y: cloud.position.y))
                }
                skyLife.addSublayer(cloud)
            }
        case .dusk:
            break
        }
        if conditions?.snows == true { letItSnow(in: pane) }
        occasions.fillSky(treats, at: daylight, in: skyLife, cycles: cycles)
    }

    /// Flakes drifting down past the window: one per 24 points of it, or per 48 below full frame rate (on battery).
    private func letItSnow(in pane: CGRect) {
        for _ in 0..<Int(pane.width / (fps < 12 ? 48 : 24)) {
            let flake = CALayer()
            flake.bounds = CGRect(x: 0, y: 0, width: 1, height: 1)
            flake.backgroundColor = color(0xffffff, 0.85)
            let x = CGFloat.random(in: 0...pane.width)
            flake.name = "flake"
            let sway = CGFloat.random(in: -3...3), mid = pane.height / 2
            let duration = Double.random(in: 6...10)
            cycle(flake, every: duration, offset: .random(in: 0...10), samples: 8 * (Int(pane.height) + 2)) { f in
                let down = f < 0.5 ? (pane.height + 1 + (mid - pane.height - 1) * 2 * f) : (mid + (-1 - mid) * (2 * f - 1))
                return Appearance(position: CGPoint(x: (x + (f < 0.5 ? sway * 2 * f : sway * (2 - 2 * f))).rounded(), y: down.rounded()), opacity: 1)
            }
            skyLife.addSublayer(flake)
        }
    }

}
