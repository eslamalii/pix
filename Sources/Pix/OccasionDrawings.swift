import AppKit
import AmbientCore

/// The Room's Occasion drawings: it decides the Occasion season once, from the time and calendar it is given, dresses
/// and undresses the Room, and supplies the window's sky treats. The season is Halloween's (see AmbientCore's Halloween):
/// its Occasion Props laid over each strip, the jack-o'-lantern faces and candle flames flickering from dusk, and the
/// moon and bats in the window at night. It also draws the day's Occasion Props on their Perches, as Pix places them on
/// its Occasion tour, each with a glow from dusk, and gives the window the day's own night-sky treat; at the day's end
/// they go and its art is dropped.
/// RoomSky owns the window sky lifetime and never names an Occasion.
@MainActor
final class OccasionDrawings {
    /// What the window's sky treats are now, held by RoomSky only to compare and hand back to `fillSky`.
    struct SkyTreats: Equatable {
        fileprivate enum Season { case halloween }
        fileprivate let season: Season?
        fileprivate let occasion: Occasion?
    }

    private let art: ArtFiles
    private var inSeason = false
    /// The Occasion drawings' place among the world's layers, over the Room and under Pix: it dresses and undresses in here.
    private weak var stage: CALayer?
    private var geometry: RoomGeometry?
    private let ticker: Ticker
    /// The glows' look, and the ticker keys of the sky's treats (RoomSky clears the sky's layers; see `clearSky`).
    private struct Glow {
        let layer: CALayer
        let levels: [Float]
        let lap: Double, offset: Double
        var key: String { Ticker.key("glow", for: layer) }
    }
    private var skyKeys: [String] = []
    private var props: [CALayer] = [], glows: [Glow] = []
    /// The day's Occasion Props, one layer per Perch, and whose they are.
    private var perchProps: [CALayer] = []
    private var perchOccasion: Occasion?
    private var perchGlows: [Glow] = []
    /// How many Perches' Props show.
    private var perchesShown = 0
    /// Dusk or night: dark enough for the glows.
    private var dark = false

    init(art: ArtFiles = ArtFiles(), ticker: Ticker) {
        self.art = art
        self.ticker = ticker
    }

    /// Takes its place over the Room's strips, under Pix, and lays the Occasion Props there in the season.
    func build(in world: CALayer, geometry: RoomGeometry) {
        let stage = CALayer()
        stage.name = "occasionProps"
        stage.frame = world.bounds
        world.addSublayer(stage)
        (self.stage, self.geometry) = (stage, geometry)
        if let over = perchOccasion { art.dropOccasionPropSheet(over) }  // a Room rebuilt after the day ended
        (glows + perchGlows).forEach { ticker.remove($0.key) }
        clearSky()
        (props, glows, perchProps, perchGlows, perchOccasion) = ([], [], [], [], nil)  // the last Room's drawings went with it
        inSeason = false
    }

    /// The day's Occasion Props: all four Perches' layers while today is an Occasion, the first `occasionPropsShown` visible;
    /// none otherwise.
    func update(_ props: Props) {
        guard let stage, let geometry else { return }
        if perchOccasion != props.occasion {
            (perchProps + perchGlows.map(\.layer)).forEach { $0.removeFromSuperlayer() }
            perchGlows.forEach { ticker.remove($0.key) }
            if let over = perchOccasion { art.dropOccasionPropSheet(over) }  // the day's art leaves with the day
            perchOccasion = props.occasion
            (perchProps, perchGlows) = ([], [])
            if let occasion = props.occasion {
                let sheet = art.occasionPropSheet(occasion)
                withoutAnimation {
                    perchProps = Art.perches.indices.map { perch in
                        let layer = pixelCrisp(sheet)
                        layer.name = "occasionProp"
                        layer.frame = geometry.occasionPropRect(perch: perch)
                        layer.contentsRect = slot(perch, of: Art.perches.count)
                        layer.isHidden = true
                        stage.addSublayer(layer)
                        return layer
                    }
                    perchGlows = Art.perches.indices.map { perch in
                        let light = perchGlow(for: occasion, around: geometry.occasionPropRect(perch: perch))
                        stage.addSublayer(light.layer)
                        return light
                    }
                }
            }
        }
        perchesShown = props.occasionPropsShown
        withoutAnimation {
            for (perch, layer) in perchProps.enumerated() { layer.isHidden = perch >= perchesShown }
            showPerchGlows()
        }
    }

    /// A placed Prop glows from dusk until dawn.
    private func showPerchGlows() {
        for (perch, light) in perchGlows.enumerated() { shine(light, perch < perchesShown && dark) }
    }

    /// A glow for one of the Occasion's Props: a flickering amber for Halloween's, twinkling warm lights for the holidays',
    /// quick gold sparkles for the New Year's.
    private func perchGlow(for occasion: Occasion, around rect: CGRect) -> Glow {
        let light = switch occasion {
        case .halloween: pointOfLight(in: rect, color(0xffa140, 0.3), [1, 0.5, 0.9, 0.6, 1], 1.2...2, key: "flicker")
        case .holidays: pointOfLight(in: rect, color(0xff7360, 0.3), [1, 0.3, 0.8, 0.3, 1], 1.5...2.5, key: "twinkle")
        case .newYear: pointOfLight(in: rect, color(0xffd24d, 0.35), [0.4, 1, 0.5, 1, 0.4], 0.6...1, key: "sparkle")
        }
        light.layer.name = "occasionGlow"
        return light
    }

    /// A point of light around `rect`, hidden until shown, its opacity stepping evenly through `values` (a closed loop: the
    /// last is the first) over a random period, forever, while shown.
    private func pointOfLight(in rect: CGRect, _ tint: CGColor, _ values: [Double], _ length: ClosedRange<Double>, key: String) -> Glow {
        let light = CALayer()
        light.frame = rect.insetBy(dx: -1, dy: -1)
        light.backgroundColor = tint
        light.isHidden = true
        return Glow(layer: light, levels: values.dropLast().map(Float.init), lap: .random(in: length), offset: .random(in: 0...2))
    }

    /// Shows or hides a glow; only a shown one is on the ticker, so a glow by day schedules nothing.
    private func shine(_ glow: Glow, _ on: Bool) {
        guard glow.layer.isHidden == on else { return }
        glow.layer.isHidden = !on
        guard on else { return ticker.remove(glow.key) }
        let n = glow.levels.count
        ticker.cycle(glow.key, every: glow.lap, offset: glow.offset, samples: n, appearance: { glow.levels[Int($0 * Double(n) + 1e-9) % n] }) {
            [weak layer = glow.layer] in layer?.opacity = $0
        }
    }

    /// Every minute: the faces and flames glow from dusk until dawn, and the Room dresses or undresses the moment the
    /// season starts or ends, even with Pix on the bar at midnight. Returns the sky's treats now (nil out of season), to
    /// hand to `fillSky` once the sky draws.
    func paint(_ daylight: Daylight, at time: Date, calendar: Calendar) -> SkyTreats? {
        let now = Halloween.inSeason(on: time, calendar: calendar)
        if now != inSeason {
            inSeason = now
            if now { dress() } else { undress() }
        }
        dark = daylight == .dusk || daylight == .night
        withoutAnimation {
            for glow in glows { shine(glow, dark) }
            showPerchGlows()
        }
        let occasion = Occasion(on: time, calendar: calendar)
        return inSeason || occasion != nil ? SkyTreats(season: inSeason ? .halloween : nil, occasion: occasion) : nil
    }

    private func dress() {
        guard let stage, let geometry else { return }
        withoutAnimation {
            for strip in Art.strips {
                let layer = pixelCrisp(art.halloweenImage("room-\(strip)"))
                layer.frame = CGRect(x: geometry.stripX(strip), y: 0, width: CGFloat(Art.stripWidth), height: CGFloat(Art.height))
                stage.addSublayer(layer)
                props.append(layer)
            }
            for glow in Halloween.glows {
                let light = pointOfLight(in: geometry.rect(glow.rect, on: glow.strip), color(0xffa140, 0.3), [1, 0.5, 0.9, 0.6, 1], 1.2...2, key: "flicker")
                stage.addSublayer(light.layer)
                glows.append(light)
            }
        }
    }

    private func undress() {
        for layer in props + glows.map(\.layer) { layer.removeFromSuperlayer() }
        glows.forEach { ticker.remove($0.key) }
        (props, glows) = ([], [])
    }

    /// The window's treats at night: the season's moon and bats, and the Occasion's own.
    func fillSky(_ treats: SkyTreats?, at daylight: Daylight, in sky: CALayer) {
        guard let treats, daylight == .night else { return }
        if treats.season == .halloween { moonAndBats(in: sky) }
        switch treats.occasion {
        case .holidays?: coloredLights(in: sky)
        case .newYear?: fireworks(in: sky)
        case .halloween?, nil: break  // Halloween's is the season's
        }
    }

    /// RoomSky removed the sky's layers: nothing may change them now.
    func clearSky() {
        skyKeys.forEach(ticker.remove)
        skyKeys = []
    }

    /// Plays `appearance(f)` on a sky treat's layer on the ticker forever, tracking the key for `clearSky`.
    func cycle<Appearance: Equatable & Sendable>(_ layer: CALayer, _ name: String, every lap: Double, offset: Double, samples: Int,
                                        appearance: (Double) -> Appearance, apply: @escaping @MainActor (CALayer, Appearance) -> Void) {
        let key = Ticker.key(name, for: layer)
        skyKeys.append(key)
        ticker.cycle(key, every: lap, offset: offset, samples: samples, appearance: appearance) { [weak layer] appearance in
            if let layer { apply(layer, appearance) }
        }
    }

    /// A string of coloured lights across the top of the pane, each twinkling in four steps of brightness.
    private func coloredLights(in sky: CALayer) {
        let palette: [UInt32] = [0xff5a4d, 0xffd24d, 0x5ad17a, 0x5aa8ff]
        let levels: [Float] = [1, 0.65, 0.3, 0.65]
        for n in 0..<Int(sky.bounds.width / 8) {
            let bulb = CALayer()
            bulb.frame = CGRect(x: CGFloat(n * 8 + 3), y: sky.bounds.height - 4, width: 2, height: 2)
            bulb.backgroundColor = color(palette[n % palette.count])
            bulb.name = "bulb"
            cycle(bulb, "bulb", every: .random(in: 1...2), offset: .random(in: 0...2), samples: 4, appearance: { levels[Int($0 * 4 + 1e-9) % 4] }) {
                $0.opacity = $1
            }
            sky.addSublayer(bulb)
        }
    }

    /// A few gold bursts, each swelling a whole point at a time and fading in steps, over and over.
    private func fireworks(in sky: CALayer) {
        let pane = sky.bounds
        let levels: [Float] = [1, 0.8, 0.4, 0]
        for (across, up) in [(0.2, 0.4), (0.5, 0.65), (0.8, 0.5)] as [(CGFloat, CGFloat)] {
            let burst = CALayer()
            burst.name = "burst"
            burst.backgroundColor = color(0xffd24d)
            let center = CGPoint(x: pane.width * across, y: pane.height * up)
            struct Appearance: Equatable { var size: CGFloat, opacity: Float }
            cycle(burst, "burst", every: .random(in: 2...3), offset: .random(in: 0...3), samples: 100, appearance: { f in
                // Scale 0.2 to 1.5 of 4 points over the first half and held, opacity 1 to 0.8 to 0 (keyTimes 0, 0.5, 1).
                let size = 4 * (0.2 + 1.3 * min(2 * f, 1)), fade = f < 0.5 ? 1 - 0.4 * f : 1.6 * (1 - f)
                return Appearance(size: size.rounded(), opacity: levels.min { abs(Double($0) - fade) < abs(Double($1) - fade) }!)
            }, apply: { burst, appearance in
                burst.frame = CGRect(x: (center.x - appearance.size / 2).rounded(), y: (center.y - appearance.size / 2).rounded(), width: appearance.size, height: appearance.size)
                burst.opacity = appearance.opacity
            })
            sky.addSublayer(burst)
        }
    }

    /// The orange moon, and three bats flapping across the window.
    private func moonAndBats(in sky: CALayer) {
        let pane = sky.bounds
        let moon = pixelCrisp(art.halloweenImage("moon"))
        moon.frame = CGRect(origin: CGPoint(x: pane.width * 0.72, y: pane.height - Halloween.moon.height - 3), size: Halloween.moon)
        sky.addSublayer(moon)
        let beats = [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
        for height: CGFloat in [0.75, 0.5, 0.62] {
            let bat = pixelCrisp(art.halloweenImage("bat"))
            bat.name = "bat"
            bat.bounds = CGRect(origin: .zero, size: Halloween.bat)
            cycle(bat, "flap", every: 0.4, offset: 0, samples: 2, appearance: { beats[Int($0 * 2 + 1e-9) % 2] }) { $0.contentsRect = $1 }
            // Across the pane in 3 points of rise and fall, a whole point at a time, over a random 9-14 s.
            let y = pane.height * height, wide = Halloween.bat.width, size = Halloween.bat
            let path = [CGPoint(x: -wide, y: y), CGPoint(x: pane.width / 2, y: y + 3), CGPoint(x: pane.width + wide, y: y - 1)]
            let samples = 4 * Int(pane.width + 2 * wide)
            cycle(bat, "fly", every: .random(in: 9...14), offset: .random(in: 0...14), samples: samples, appearance: { f in
                let (from, to, t) = f < 0.5 ? (path[0], path[1], 2 * f) : (path[1], path[2], 2 * f - 1)
                return CGPoint(x: (from.x + (to.x - from.x) * t - size.width / 2).rounded(), y: (from.y + (to.y - from.y) * t - size.height / 2).rounded())
            }) { $0.position = CGPoint(x: $1.x + size.width / 2, y: $1.y + size.height / 2) }
            sky.addSublayer(bat)
        }
    }
}
