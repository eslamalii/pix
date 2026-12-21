import AppKit
import AmbientCore

/// Owns Routine execution and Room drawings; Routine decisions stay in AmbientCore. Each event is sent with one time
/// observation, and the Routine's wake and the Garden's saving live here with it.
@MainActor
final class RoomComposition {
    private let playback: Playback
    private let ticker: Ticker
    private let propDrawing: RoomProps
    private let art: ArtFiles
    private var routine: Routine
    private let effects: RoutineEffects
    private var lastSaved: Routine.Saved
    private var cancelWake: (() -> Void)?
    /// Bumped with each wake asked for, so a superseded one that fires anyway can't reach the Routine.
    private var wakeGeneration = 0
    private var calendar: Calendar
    private var room: Room?
    private lazy var occasions = OccasionDrawings(art: art)
    private lazy var sky = RoomSky(occasions: occasions, ticker: ticker, art: art)
    private(set) var world: CALayer?
    /// Each monitor's code, where it rests and how tall a screen is.
    private var monitors: [(code: CALayer, home: CGFloat, height: Int)] = []

    var onTime: (Date, TimeZone) -> Void = { _, _ in }
    var onCaption: (Caption) -> Void = { _ in }
    var pix: CALayer { playback.pix }
    var step: Routine.Step? { playback.step }
    /// The frame-rate cap the Room is drawn at now.
    var fps: Int { playback.fps }
    private(set) var props: Props
    var hat: Hat? {
        get { playback.hat }
        set { playback.hat = newValue }
    }

    init(routine: Routine = Routine(timeZone: .current), effects: RoutineEffects = RoutineEffects(),
         timing: PlaybackTiming = .live, ticker: Ticker? = nil, timeZone: TimeZone = .current, art: ArtFiles = ArtFiles(),
         rhythm: TypingRhythm = TypingRhythm()) {
        self.routine = routine
        self.effects = effects
        self.art = art
        lastSaved = routine.saved
        props = routine.props(at: effects.now())
        let ticker = ticker ?? Ticker(timing: timing)
        self.ticker = ticker
        playback = Playback(timing: timing, ticker: ticker, art: art, rhythm: rhythm)
        propDrawing = RoomProps(art: art, ticker: ticker)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        playback.onFinished = { [weak self] in self?.send(.finished) }
        playback.showSkyLife = { [weak self] in self?.sky.show($0) }
        playback.showCaption = { [weak self] in self?.onCaption($0) }
        playback.showCode = { [weak self] in self?.showCode(line: $0) }
    }

    func build(in host: CALayer, geometry: RoomGeometry, room: Room) {
        if world != nil { stop() }
        self.room = room
        let start = routine.lastSpot ?? room.spot
        let world = CALayer()
        world.name = "world"
        world.anchorPoint = .zero
        world.bounds = CGRect(x: 0, y: 0, width: geometry.stripPitch * CGFloat(Art.strips.count), height: px(Art.height))
        // Every drawing owner may mutate this moving host without cross-fading its destination snapshot.
        world.actions = ["sublayers": NSNull()]
        host.addSublayer(world)
        self.world = world
        sky.build(in: world, geometry: geometry)
        var lastStrip: CALayer?
        for name in Art.strips {
            let strip = pixelCrisp(art.image("room-\(name)"))
            strip.name = "roomStrip"
            strip.frame = CGRect(x: geometry.stripX(name), y: 0, width: px(Art.stripWidth), height: px(Art.height))
            world.addSublayer(strip)
            lastStrip = strip
        }
        monitors = Art.monitors.map { monitor in
            let screen = codeScreen(in: geometry.rect(monitor, on: "desk"))
            world.addSublayer(screen.screen)
            return screen.code
        }
        occasions.build(in: world, geometry: geometry, frameRange: capped(room.fps))
        playback.fps = room.fps
        ticker.fps = room.fps
        playback.build(in: world, geometry: geometry, at: start, mood: room.mood)
        propDrawing.build(in: world, geometry: geometry)
        if let lastStrip { world.insertSublayer(propDrawing.patches, above: lastStrip) }
        withoutAnimation { world.position.x = geometry.scroll(for: start) }
        send(.sceneStarted(room))
    }

    func update(to room: Room) {
        let fpsChanged = room.fps != self.room?.fps
        self.room = room
        if fpsChanged { setFrameRate(room.fps) }
        send(.roomChanged(room))
    }

    func play(_ moment: Moment) { send(.momentArrived(moment)) }

    func refreshTime() {
        guard world != nil else { return }
        send(.minutePassed)
    }

    func timeZoneChanged(_ zone: TimeZone) { send(.timeZoneChanged(zone)) }

    @discardableResult
    private func send(_ event: Routine.Event) -> Routine.Step? {
        if case .timeZoneChanged(let zone) = event { calendar.timeZone = zone }
        let time = effects.now()
        let step = routine.handle(event, at: time)
        props = routine.props(at: time)
        askForWake()
        if routine.saved != lastSaved {
            effects.save(routine.saved)
            lastSaved = routine.saved
        }
        if world != nil {
            switch event {
            case .sceneStarted, .roomChanged, .minutePassed, .timeZoneChanged:
                sky.refresh(at: time, calendar: calendar, fps: fps)
                onTime(time, calendar.timeZone)
            default: break
            }
        }
        propDrawing.update(props, fps: fps)
        occasions.update(props)
        if let step { playback.run(step, walkBody: props.walkBody, occasion: props.occasion) }
        return step
    }

    /// Asks for `wake` at the Routine's next deadline, in place of any earlier ask.
    private func askForWake() {
        cancelWake?()
        cancelWake = nil
        wakeGeneration += 1
        let mine = wakeGeneration
        guard let deadline = routine.nextWake else { return }
        cancelWake = effects.wake(deadline) { [weak self] in
            guard let self, wakeGeneration == mine else { return }
            send(.wake)
        }
    }

    private func setFrameRate(_ fps: Int) {
        playback.fps = fps
        ticker.fps = fps
        if let world { recap(world, fps: fps) }
    }

    func stop() {
        send(.sceneStopped)
        guard let world else { return }
        playback.stop()
        ticker.stop()
        sky.stop()
        propDrawing.stop()
        world.removeFromSuperlayer()
        monitors = []
        self.world = nil
        room = nil
    }

    /// Re-adds everything that loops forever in `layer` and below with a new frame-rate cap (an added animation is
    /// read-only, so each is a copy). Every drawing caps its animations as it starts them; this is the one place a cap
    /// change reaches them. Finite animations keep theirs: they carry Step completion and end soon anyway.
    private func recap(_ layer: CALayer, fps: Int) {
        for key in layer.animationKeys() ?? [] {
            guard let animation = layer.animation(forKey: key)?.copy() as? CAAnimation, animation.repeatCount == .infinity else { continue }
            animation.preferredFrameRateRange = capped(fps)
            layer.add(animation, forKey: key)
        }
        for sublayer in layer.sublayers ?? [] { recap(sublayer, fps: fps) }
    }

    /// Moves every monitor's code up to `line` lines (2 points each), wrapping after a whole screen.
    func showCode(line: Int) {
        withoutAnimation {
            for monitor in monitors { monitor.code.position.y = monitor.home + CGFloat(line * 2 % monitor.height) }
        }
    }

    /// A screen of lines of "code", which only moves when Playback asks (`showCode`).
    private func codeScreen(in rect: CGRect) -> (screen: CALayer, code: (code: CALayer, home: CGFloat, height: Int)) {
        let screen = CALayer()
        screen.name = "monitor"
        screen.frame = rect
        screen.masksToBounds = true
        let lines = CALayer()
        lines.name = "code"
        lines.frame = CGRect(x: 0, y: -rect.height, width: rect.width, height: rect.height * 2)  // a screen below, as it moves up one
        let palette: [UInt32] = [0x7ee787, 0x79c0ff, 0xff7b72, 0xd2a8ff, 0xe3b341]
        let rows = Int(rect.height) / 2
        let pattern = (0..<rows).map { _ in (indent: Int.random(in: 1...4), length: Int.random(in: 3...16), color: palette.randomElement()!) }
        for copy in 0..<2 {  // two identical halves: moving up by one half (a screen) loops seamlessly
            for (row, line) in pattern.enumerated() {
                let bar = CALayer()
                bar.frame = CGRect(x: px(line.indent), y: rect.height * CGFloat(copy) + px(row * 2),
                                   width: px(min(line.length, Int(rect.width) - line.indent - 1)), height: px(1))
                bar.backgroundColor = color(line.color)
                lines.addSublayer(bar)
            }
        }
        screen.addSublayer(lines)
        return (screen, (lines, lines.position.y, Int(rect.height)))
    }

}
