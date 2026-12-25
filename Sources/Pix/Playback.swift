import AppKit
import AmbientCore
import os

private let log = Logger(subsystem: appID, category: "playback")

/// Performs the Routine's steps. Owns interruption, completion and the effects that live with each step.
/// Routine decisions remain in AmbientCore; Core Animation and its finite-effect completion stay here.
@MainActor
final class Playback {
    let pix = CALayer()
    private let body = pixelCrisp(nil), face = pixelCrisp(nil), faceGlow = CALayer(), emote = pixelCrisp(nil)
    private let hatLayer = pixelCrisp(nil)
    private var bodySheet = "idle"
    private var faceHome: CGPoint = .zero
    private weak var world: CALayer?
    private var geometry = RoomGeometry(barWidth: CGFloat(Art.stripWidth))
    private var ambient: [CALayer] = []
    private var momentParticles: [CALayer] = []
    private var token = 0
    private var completed = false
    private var delayed: [() -> Void] = []
    private let timing: PlaybackTiming
    private let ticker: Ticker
    private let art: ArtFiles
    private let rhythm: TypingRhythm
    private struct Resting: Equatable {
        var sheet: String
        var speedUp: Double
    }
    /// The resting body the ticker is stepping now; nil when none is.
    private var resting: Resting?
    /// The body Pix walks in during this step: with the mug held out in front while it carries it.
    private var walkBody = "walk"
    private(set) var step: Routine.Step?
    /// Where the Stroll's walk is headed, while "strollSteps" is on the ticker.
    private var strollEnd: CGFloat = 0
    /// The cap for animations started from now on (nothing loops on Core Animation). The ticker has its own.
    private(set) var fps = 12
    var hat: Hat? { didSet { showHat() } }
    var onFinished: () -> Void = {}
    var showSkyLife: (Bool) -> Void = { _ in }
    /// Where the Room rests scrolled to (its world's x); nil while it scrolls.
    var onScroll: (CGFloat?) -> Void = { _ in }
    var showCaption: (Caption) -> Void = { _ in }
    /// Called, from a ticker change, with how many lines the monitors' code has moved up in all: one more at the start
    /// of each typing burst.
    var showCode: (Int) -> Void = { _ in }
    private var codeLine = 0
    private var frameRange: CAFrameRateRange { capped(fps) }

    /// `ticker` runs every endless change; without one, Playback makes its own from `timing`.
    init(timing: PlaybackTiming = .live, ticker: Ticker? = nil, art: ArtFiles = ArtFiles(), rhythm: TypingRhythm = TypingRhythm()) {
        self.rhythm = rhythm
        self.timing = timing
        self.ticker = ticker ?? Ticker(timing: timing)
        self.art = art
    }

    /// `fps` caps finite motion, `endless` the ticker. A new ticker pace also re-paces a Stroll that is walking, legs and all.
    func setFrameRate(_ fps: Int, endless: Int) {
        let pace = RoomGeometry.strollPace(fps: ticker.fps)
        self.fps = fps
        ticker.fps = endless
        guard ticker.has("strollSteps"), RoomGeometry.strollPace(fps: endless) != pace else { return }
        withoutAnimation { pix.position.y = px(Art.floor) }  // a new bounce moves Pix only at its first change
        stroll(to: strollEnd, token: token)
    }

    func build(in world: CALayer, geometry: RoomGeometry, at spot: Spot, mood: Mood) {
        self.world = world
        self.geometry = geometry
        codeLine = 0
        pix.name = "pix"
        pix.anchorPoint = CGPoint(x: 0.5, y: 0)
        // Particles come and go mid-walk. By default that cross-fades Pix from a snapshot taken at the walk's end.
        pix.actions = ["sublayers": NSNull()]
        pix.bounds = CGRect(x: 0, y: 0, width: px(Art.frame), height: px(Art.frame))
        body.frame = pix.bounds
        let screen = Art.faceScreen
        face.frame = CGRect(x: px(screen.minX), y: px(CGFloat(Art.frame) - screen.maxY), width: px(screen.width), height: px(screen.height))
        body.name = "body"
        face.name = "face"
        face.contents = art.image("pix-face")
        faceHome = face.position
        faceGlow.frame = face.frame  // the monitors' light on the face-screen, at the desk
        faceGlow.backgroundColor = color(0x79c0ff, 0.22)
        // Beside the head, not above it: Pix's head is 3 points from the top of the bar.
        emote.frame = CGRect(x: pix.bounds.width - 4, y: pix.bounds.height - px(Art.emote) - 4, width: px(Art.emote), height: px(Art.emote))
        emote.contents = art.image("emotes")
        emote.opacity = 0
        // Over the head, rising into the free rows above the frame.
        hatLayer.name = "hat"
        hatLayer.frame = CGRect(x: px(Art.hat.minX), y: px(CGFloat(Art.frame) - Art.hat.maxY), width: px(Art.hat.width), height: px(Art.hat.height))
        showHat()
        for sublayer in [body, face, faceGlow, hatLayer, emote] { pix.addSublayer(sublayer) }
        world.addSublayer(pix)

        place(at: geometry.rest(at: spot), facing: CATransform3DIdentity)
        blink(in: mood)
    }

    func stop() {
        _ = takeOver()
        clearAmbient()
        ticker.remove("tv")
        for layer in [pix, body, face, faceGlow, emote, hatLayer] { layer.removeAllAnimations() }
        ticker.remove("breath")
        ticker.remove("blink")
        pix.removeFromSuperlayer()
        world = nil
        step = nil
    }

    private func finish() {
        guard !completed else { return }
        completed = true
        onFinished()
    }

    private func transaction(token mine: Int, then completion: @escaping @MainActor () -> Void, animations: () -> Void) {
        timing.transaction(animations) { [weak self] in
            guard let self, self.token == mine, !self.completed else { return }
            completion()
        }
    }

    /// The hat, from the skin when it draws that one, otherwise Pix's own; hidden for a body that can't wear it.
    private func showHat() {
        withoutAnimation {
            hatLayer.isHidden = hat == nil || !Art.wearsHat(bodySheet)
            guard let hat, let drawing = art.hat(hat) else { return }
            (hatLayer.contents, hatLayer.contentsRect) = (drawing.image, drawing.rect)
        }
    }

    /// Starts a new step: stale completions and rests stop, and Pix freezes where it stands.
    private func takeOver() -> Int {
        token += 1
        completed = false
        stopResting()
        delayed.forEach { $0() }
        delayed = []
        let x = current(pix, "position.x") as? CGFloat ?? pix.position.x
        withoutAnimation { pix.position.x = x }
        pix.removeAnimation(forKey: "slide-position.x")
        pix.removeAnimation(forKey: "hop")
        pix.removeAnimation(forKey: "bounce")
        if stopStrolling() { withoutAnimation { pix.position.y = px(Art.floor) } }
        look(0)
        emote.removeAllAnimations()
        momentParticles.forEach { $0.removeFromSuperlayer() }
        momentParticles = []
        return token
    }

    func run(_ step: Routine.Step, walkBody: String = "walk", occasion: Occasion? = nil) {
        guard world != nil else { return }
        self.walkBody = walkBody
        // Relook changes the active step's appearance; it does not replace its lifetime.
        switch step {
        case .relook: break
        case .walk, .idle, .moment, .fidget, .errand, .use, .walkBack, .dropNeedle, .pastime, .stroll, .stop, .tourWalk,
             .placeOccasionProp:
            self.step = step
        }
        switch step {
        case .walk(let spot):
            walk(.spot(spot))
        case .idle(let spot, let look):
            idle(at: spot, look: look)
        case .moment(let moment):
            log.notice("moment: \(String(describing: moment), privacy: .public)")
            playMoment(moment.look)
        case .fidget(let fidget):
            log.info("fidget: \(fidget.rawValue, privacy: .public)")
            if let look = fidget.look(on: occasion) {
                perform(look.body, loops: look.loops, emote: look.emote) { view, duration in view.playExtra(look.extra, loops: look.loops, for: duration) }
            } else {
                _ = takeOver()
                finish()  // refill and admire are Errands, so the Routine never hands them to Playback as a Fidget step
            }
        case .errand(let errand):
            log.info("errand: \(errand.body, privacy: .public)")
            walk(.errand(to: geometry.standingPoint(for: errand, from: pix.position.x).x))
        case .use(let errand):  // already at the Prop, so on the side it came from
            withoutAnimation { pix.transform = geometry.standingPoint(for: errand, from: pix.position.x).facingLeft ? facingLeft : CATransform3DIdentity }
            perform(errand.body, loops: 1)
        case .walkBack(let spot):
            walk(.errand(to: geometry.rest(at: spot).x))
        case .tourWalk(let perch):
            log.info("tour walk: \(perch)")
            if Art.perches[perch].strip == Art.spot(.window).strip { showSkyLife(true) }  // the window comes into view, as on a walk to it
            walk(.errand(to: geometry.occasionStand(perch: perch, from: pix.position.x).x))
        case .placeOccasionProp(let perch):  // already at the Perch, on the side it came from
            log.info("place occasion prop: \(perch)")
            withoutAnimation { pix.transform = geometry.occasionStand(perch: perch, from: pix.position.x).facingLeft ? facingLeft : CATransform3DIdentity }
            perform("switch", loops: 1)
        case .dropNeedle:
            withoutAnimation { faceGlow.isHidden = true }
            place(at: geometry.rest(at: .musicCorner), facing: CATransform3DIdentity)
            perform("needle", loops: 1)
        case .stroll(let end, let restLook):
            log.info("stroll: \(String(describing: end), privacy: .public)")
            apply(restLook, at: .window)
            walk(.stroll(to: geometry.strollEnd(end)))
        case .stop(let end, let body, let restLook):
            log.info("stop: \(String(describing: end), privacy: .public)")
            stop(body: body, restLook: restLook)
        case .relook(let spot, let restLook):
            log.info("relook")
            apply(restLook, at: spot)
        case .pastime(let pastime):
            log.info("pastime: \(pastime.rawValue, privacy: .public)")
            found(at: pastime)
        }
    }

    /// The resting loop for the Spot and Look, plus its particles.
    private func idle(at spot: Spot, look: RestLook) {
        log.info("idle: \(spot.rawValue, privacy: .public) · \(look.mood.rawValue, privacy: .public)")
        _ = takeOver()
        apply(look, at: spot)
        place(at: geometry.rest(at: spot), facing: CATransform3DIdentity)
        breathe(true)
    }

    /// The scene opens with Pix at the Pastime's place, doing it for two seconds; then the step is finished.
    private func found(at pastime: Pastime) {
        guard let world else { return }
        let mine = takeOver()
        withoutAnimation { world.position.x = geometry.scroll(for: pastime.spot) }
        onScroll(world.position.x)
        place(at: geometry.place(of: pastime), facing: CATransform3DIdentity)
        if pastime == .doze {
            apply(RestLook(spot: .couch, mood: .sleepy), at: .couch)  // the TV's glow and the 💤
        } else {
            resetRestingEffects()
            showSkyLife(pastime == .gaze)
        }
        rest(pastime.body, speedUp: 1)  // loops on the ticker until a body takes over
        breathe(true)
        after(2, token: mine) { [weak self] in self?.finish() }
    }

    /// Applies the at-rest Look carried by the Step: face, glow, sky life, particles, the Spot's own (the spinning record
    /// in the music corner) and body.
    private func apply(_ look: RestLook, at spot: Spot) {
        blink(in: look.mood)
        clearAmbient()
        withoutAnimation { faceGlow.isHidden = !look.faceGlows }
        if spot == .couch { tvLight() } else { stopTVLight() }
        showSkyLife(spot == .window)
        if let world { onScroll(world.position.x) }
        for particle in look.particles {
            ambient += particle == "zzz" ? Particles.draw(particle, count: 2, every: 3.5, from: besideHead, in: pix, rise: 10, life: 2.5, ticker: ticker, art: art)
                                         : Particles.draw(particle, count: 2, every: 2.5, from: besideHead, in: pix, rise: 8, ticker: ticker, art: art)
        }
        if spot == .musicCorner, let world {
            let record = geometry.rect(Art.turntable, on: "desk")
            ambient += spinningRecord(record)
            ambient += Particles.draw("note", count: 3, every: 2.4, from: CGPoint(x: record.midX, y: record.maxY), in: world, rise: 10, ticker: ticker, art: art)
        }
        if look.body == "type" {
            type(speedUp: look.speedUp, agentWorking: look.agentWorking)
        } else if let body = look.body {
            rest(body, speedUp: look.speedUp)
        }
    }

    /// A Moment's body, Emote, Caption and extra.
    private func playMoment(_ look: MomentLook) {
        showCaption(look.caption)
        perform(look.body, loops: look.loops, emote: look.emote) { view, duration in view.playExtra(look.extra, loops: look.loops, for: duration) }
    }

    /// Runs a Look's extra over a body that plays `loops` times in `duration` seconds.
    private func playExtra(_ extra: Extra?, loops: Float, for duration: Double) {
        switch extra {
        case .hop: hop(every: duration / Double(loops), times: loops)
        case .hearts: burst("heart")
        case .zzz: burst("zzz")
        case .steam: steam(for: duration)
        case .turnAway: turnAway()
        case nil: break
        }
    }

    /// Plays a body once, with optional extras; when it ends, the step is finished.
    private func perform(_ sheet: String, loops: Float, emote symbol: String? = nil, extras: ((Playback, Double) -> Void)? = nil) {
        let mine = takeOver()
        transaction(token: mine, then: { [weak self] in self?.finish() }) {
            let duration = setBody(sheet, loops: loops)  // finite, so the completion fires when it ends
            if let symbol { showEmote(symbol, for: duration) } else { emote.removeAllAnimations() }
            extras?(self, duration)
        }
    }

    /// The Stroll's stop at an end: a beat looking back, a look around (one way, the other, then back at the user), then
    /// the end's body, or standing a while. A Moment or a Fidget that takes over drops the remaining work;
    /// when the sequence ends, the step is finished.
    private func stop(body: String?, restLook: RestLook) {
        let mine = takeOver()
        apply(restLook, at: .window)
        rest("idle", speedUp: 1)  // loops on the ticker until the next body takes over
        breathe(true)
        look(-1)
        after(0.5, token: mine) { [weak self] in
            guard let self else { return }
            let facing = pix.position.x < (geometry.stripX("window") + CGFloat(Art.stripWidth) / 2) ? CATransform3DIdentity : facingLeft
            withoutAnimation { pix.transform = facing }
            look(0)
            transaction(token: mine, then: { [weak self] in
                guard let self else { return }
                if let body {
                    self.perform(body, loops: 1)
                } else {
                    self.after(2.5, token: mine) { [weak self] in self?.finish() }
                }
            }) { glance() }
        }
    }

    /// Runs `work` after `seconds`, unless a newer step has taken over by then.
    private func after(_ seconds: Double, token mine: Int, _ work: @escaping @MainActor () -> Void) {
        delayed.append(timing.after(seconds) { [weak self] in
            guard let self, self.token == mine, !self.completed else { return }
            work()
        })
    }

    private enum WalkKind {
        case spot(Spot)
        case errand(to: CGFloat)
        case stroll(to: CGFloat)

        var speedUp: Double {
            switch self {
            case .spot, .errand: 1.3
            case .stroll: 1
            }
        }
    }

    /// Clears any ambient particles and face glow from resting at a Spot.
    private func resetRestingEffects() {
        clearAmbient()
        stopTVLight()
        withoutAnimation { faceGlow.isHidden = true }
    }

    /// Pix walks: to a Spot, on an Errand (to or from a Prop), or along the Stroll; any walk to another strip scrolls the Room.
    private func walk(_ kind: WalkKind) {
        guard let world else { return }
        let mine = takeOver()
        breathe(false)
        withoutAnimation { pix.position.y = px(Art.floor) }

        let fromX = pix.position.x
        let toX: CGFloat
        let duration: Double

        switch kind {
        case .spot(let spot):
            resetRestingEffects()
            if spot == .window { showSkyLife(true) }  // the window comes into view during the walk
            toX = geometry.rest(at: spot).x
            duration = geometry.walkDuration(from: fromX, to: toX)

        case .errand(let to):
            resetRestingEffects()
            toX = to
            duration = RoomGeometry.errandWalkDuration(from: fromX, to: toX)

        case .stroll(let to):
            toX = to
            duration = RoomGeometry.strollDuration(from: fromX, to: toX, fps: ticker.fps)
        }

        guard abs(toX - fromX) >= 1 else { return finish() }
        // The Room scrolls to the end's strip unless it already shows (or is headed to) it, even if a cut-short walk left it elsewhere.
        let strip = geometry.scroll(toStripAt: toX)
        let scrollTarget = abs(world.position.x - strip) >= 0.5 ? strip : nil
        if scrollTarget != nil { onScroll(nil) }

        withoutAnimation {
            pix.transform = toX < fromX ? facingLeft : CATransform3DIdentity
        }
        if case .stroll = kind {
            stroll(to: toX, token: mine)
            if let scrollTarget {
                slide(world, keyPath: "position.x", to: scrollTarget, duration: duration)
            }
            return
        }
        startWalking(speedUp: kind.speedUp, for: duration)  // outside the completion's transaction: the move's alone ends the walk

        transaction(token: mine, then: { [weak self] in
            guard let self else { return }
            self.pix.removeAnimation(forKey: "bounce")
            self.look(0)
            self.finish()
        }) {
            slide(pix, keyPath: "position.x", to: toX, duration: duration)
            if let scrollTarget {
                slide(world, keyPath: "position.x", to: scrollTarget, duration: duration)
            }
        }
    }

    /// The Stroll's walk on the ticker: one whole point a step at the fps' pace, the walk body and the footstep bounce
    /// stepping with it. The last step finishes the walk (once, and only if nothing has taken over).
    private func stroll(to toX: CGFloat, token mine: Int) {
        look(1)
        let frames = showSheet(walkBody)
        body.removeAnimation(forKey: "frames")
        // A slower pace takes slower strides, or the feet slide.
        let cycle = Double(frames) / Art.fps(of: walkBody) * RoomGeometry.strollFullPace / RoomGeometry.strollPace(fps: ticker.fps)
        loopBody("strollBody", every: cycle, frames: frames)
        let pix = pix
        let bob: (CGFloat) -> @MainActor () -> Void = { rise in { pix.position.y = px(Art.floor) + rise } }
        ticker.loop("strollBounce", every: cycle / 2, [(0, bob(0)), (2.0 / 3, bob(1))])  // as `bounce(stepEvery:)`: a step is half the cycle, up for its last third
        stepStroll(to: toX, token: mine)
    }

    /// The Stroll's steps from where Pix stands, at the pace the fps allows now.
    private func stepStroll(to toX: CGFloat, token mine: Int) {
        strollEnd = toX
        let pix = pix, fromX = pix.position.x, pace = RoomGeometry.strollPace(fps: ticker.fps)
        let start = ticker.time, steps = Int(abs(toX - fromX).rounded(.up)), sign: CGFloat = toX < fromX ? -1 : 1
        ticker.register("strollSteps") { [weak self] after in
            let step = Int(((after - start) * pace + 1e-9).rounded(.down)) + 1
            guard step <= steps else { return nil }
            return Ticker.Change(due: start + Double(step) / pace) {
                if step < steps { pix.position.x = fromX + sign * CGFloat(step) }
                guard step == steps, let self, self.token == mine, !self.completed else { return }
                pix.position.x = toX
                self.stopStrolling()
                pix.position.y = px(Art.floor)
                self.look(0)
                self.finish()
            }
        }
    }

    /// Drops the Stroll's walk from the ticker; whether it was walking.
    @discardableResult
    private func stopStrolling() -> Bool {
        let walking = ticker.has("strollSteps") || ticker.has("strollBody")
        for key in ["strollSteps", "strollBody", "strollBounce"] { ticker.remove(key) }
        return walking
    }

    private func place(at point: CGPoint, facing: CATransform3D) {
        withoutAnimation {
            pix.position = point
            pix.transform = facing
        }
    }

    private func turnAway() {
        withoutAnimation { pix.transform = CATransform3DEqualToTransform(pix.transform, facingLeft) ? CATransform3DIdentity : facingLeft }
    }

    /// Shows a body sheet and steps through its frames (as many as the image is wide) at the contract's speed.
    /// Returns how long it plays.
    @discardableResult
    private func setBody(_ sheet: String, loops: Float, speedUp: Double = 1) -> Double {
        stopResting()
        let frames = showSheet(sheet)
        let step = CAKeyframeAnimation(keyPath: "contentsRect")
        step.values = (0..<frames).map { NSValue(rect: slot($0, of: frames)) }
        step.calculationMode = .discrete
        step.duration = Double(frames) / (Art.fps(of: sheet) * speedUp)
        step.repeatCount = loops
        step.preferredFrameRateRange = frameRange
        body.add(step, forKey: "frames")
        return step.duration * Double(loops)
    }

    /// How many passes of a body sheet cover `seconds` (nothing on Core Animation repeats forever).
    private func loops(of sheet: String, covering seconds: Double, speedUp: Double = 1) -> Float {
        Float((seconds * Art.fps(of: sheet) * speedUp / Double(frameCount(of: sheet))).rounded(.up))
    }

    private func frameCount(of sheet: String) -> Int { max(1, (art.image("pix-\(sheet)")?.width ?? Art.frame) / Art.frame) }

    /// Shows a body sheet on its first frame; returns how many frames it has.
    private func showSheet(_ sheet: String) -> Int {
        let image = art.image("pix-\(sheet)"), frames = frameCount(of: sheet)
        let hatChanges = Art.wearsHat(sheet) != Art.wearsHat(bodySheet)
        bodySheet = sheet
        if hatChanges { showHat() }
        withoutAnimation {
            body.contents = image
            body.contentsRect = slot(0, of: frames)  // what shows between animations
        }
        return frames
    }

    private func stopResting() {
        ticker.remove("typing")
        ticker.remove("restingBody")
        resting = nil
    }

    /// A resting body (couch, call, music corner) loops its whole sheet on the ticker at the contract's speed. Already
    /// resting in it at this speed, it carries on (a new Mood is no restart).
    private func rest(_ sheet: String, speedUp: Double) {
        let next = Resting(sheet: sheet, speedUp: speedUp)
        guard resting != next else { return }
        stopResting()
        let frames = showSheet(sheet)
        body.removeAnimation(forKey: "frames")
        resting = next
        loopBody("restingBody", every: Double(frames) / (Art.fps(of: sheet) * speedUp), frames: frames)
    }

    /// Steps the body through its sheet's `frames` on the ticker, once per `period`.
    private func loopBody(_ key: String, every period: Double, frames: Int) {
        ticker.loop(key, every: period, (0..<frames).map { frame in
            (at: Double(frame) / Double(frames), apply: { @MainActor [body] in body.contentsRect = slot(frame, of: frames) })
        })
    }

    /// Pix types at the desk the way people do (`TypingRhythm`): in bursts the ticker steps the typing sheet at the
    /// contract's speed (doubled, and nonstop, while an Agent works), in pauses the hands hold the first frame. Each
    /// burst's start moves the monitors' code a line. Already typing at this speed, it carries on (a new Mood is no restart).
    private func type(speedUp: Double, agentWorking: Bool) {
        guard resting != Resting(sheet: "type", speedUp: speedUp) else { return }
        stopResting()
        let frames = showSheet("type")
        body.removeAnimation(forKey: "frames")
        resting = Resting(sheet: "type", speedUp: speedUp)
        let rate = Art.fps(of: "type") * speedUp
        var rhythm = rhythm
        var queue: [Ticker.Change] = []
        var started = false, wasTyping = false
        var stretchStart = 0.0, runStart = 0.0  // a run is bursts back to back: one steady frame clock through them
        var line = codeLine
        // A change the cap skips must not lose its line, so every change carries the code's line as it stands then.
        func show(_ frame: Int) -> @MainActor () -> Void {
            let line = line
            return { [weak self, body] in
                body.contentsRect = slot(frame, of: frames)
                guard let self, line != codeLine else { return }
                codeLine = line
                showCode(line)
            }
        }
        ticker.register("typing") { after in
            if !started { (started, stretchStart) = (true, after) }
            while queue.isEmpty {
                let stretch = rhythm.next(agentWorking: agentWorking)
                if stretch.typing {
                    if !wasTyping { runStart = stretchStart }
                    var step = Int((stretchStart - runStart) * rate + 1e-9)
                    line += 1
                    queue.append(Ticker.Change(due: stretchStart, apply: show(step % frames)))
                    step += 1
                    while runStart + Double(step) / rate < stretchStart + stretch.duration - 1e-9 {
                        queue.append(Ticker.Change(due: runStart + Double(step) / rate, apply: show(step % frames)))
                        step += 1
                    }
                } else {
                    queue.append(Ticker.Change(due: stretchStart, apply: show(0)))
                }
                wasTyping = stretch.typing
                stretchStart += stretch.duration
            }
            return queue.removeFirst()
        }
    }

    /// A 1-point rise and fall every 3 seconds, so Pix is never perfectly still.
    private func breathe(_ on: Bool) {
        func rise(_ points: Double) -> @MainActor () -> Void { { [body] in body.setValue(points, forKeyPath: "transform.translation.y") } }
        withoutAnimation { rise(0)() }
        guard on else { return ticker.remove("breath") }
        ticker.loop("breath", every: 3, [(0, rise(0)), (0.5, rise(1))])
    }

    /// Shows the Mood's face, closing the eyes for a moment at two irregular points every ~10 s.
    private func blink(in mood: Mood) {
        let count = Art.faces.count
        let open = slot(Art.faces.firstIndex(of: mood.rawValue) ?? 0, of: count), shut = slot(count - 1, of: count)
        withoutAnimation { face.contentsRect = open }
        func show(_ rect: CGRect) -> @MainActor () -> Void { { [face] in face.contentsRect = rect } }
        ticker.loop("blink", every: 9.7, [(0.31, show(shut)), (0.326, show(open)), (0.78, show(shut)), (0.795, show(open))])
    }

    /// Each jump crouches, rises and lands in a squash, in time with the jump sheet's four frames. The crouch and
    /// squash frames have shorter legs, so Pix drops a point for them: its feet stay on the floor and its head dips.
    private func hop(every jump: Double, times: Float) {
        let floor = pix.position.y  // the floor, or the couch's seat
        let hop = CAKeyframeAnimation(keyPath: "position.y")
        hop.values = [floor - 1, floor - 1, floor + 3, floor - 1, floor - 1]
        hop.keyTimes = [0, 0.25, 0.5, 0.75, 1]
        hop.duration = jump
        hop.repeatCount = times
        hop.preferredFrameRateRange = frameRange
        pix.add(hop, forKey: "hop")
    }

    /// The walk cycle with its bounce, eyes leading; both repeat enough to cover the walk's `duration`.
    private func startWalking(speedUp: Double, for duration: Double) {
        look(1)
        let passes = loops(of: walkBody, covering: duration, speedUp: speedUp)
        let cycle = setBody(walkBody, loops: passes, speedUp: speedUp) / Double(passes)
        bounce(stepEvery: cycle / 2, for: duration)
    }

    /// Up a point on every footstep while walking. The head never moves inside a frame, so the bob happens here:
    /// each step is three walk frames, and Pix is up on the third, as one foot passes the other.
    private func bounce(stepEvery step: Double, for duration: Double) {
        let bob = CAKeyframeAnimation(keyPath: "position.y")
        bob.values = [px(Art.floor), px(Art.floor) + 1]
        bob.keyTimes = [0, NSNumber(value: 2.0 / 3), 1]
        bob.calculationMode = .discrete
        bob.duration = step
        bob.repeatCount = Float((duration / step).rounded(.up))
        bob.preferredFrameRateRange = frameRange
        pix.add(bob, forKey: "bounce")
    }

    /// Moves Pix's eyes `offset` points toward its front (1 leads a walk, -1 looks back, 0 looks at the user).
    private func look(_ offset: CGFloat) {
        face.removeAnimation(forKey: "glance")
        withoutAnimation { face.position.x = faceHome.x + offset }
    }

    /// At the end of a stroll Pix stops and looks around: one way, the other, then back at the user.
    private func glance() {
        let around = CAKeyframeAnimation(keyPath: "position.x")
        around.values = [faceHome.x - 1, faceHome.x + 1, faceHome.x]
        around.keyTimes = [0, 0.4, 0.8, 1]
        around.calculationMode = .discrete
        around.duration = 1.5
        around.preferredFrameRateRange = frameRange
        face.add(around, forKey: "glance")
    }

    private func showEmote(_ name: String, for duration: Double) {
        withoutAnimation { emote.contentsRect = emoteSlot(name) }
        let pop = CAKeyframeAnimation(keyPath: "opacity")
        pop.values = [0, 1, 1, 0]
        pop.keyTimes = [0, 0.1, 0.85, 1]
        pop.duration = duration
        pop.preferredFrameRateRange = frameRange
        emote.add(pop, forKey: "emote")
    }

    // MARK: - Using the Room

    /// The screen's light on Pix's face while it watches from the couch: soft blues and whites, changing like a TV's.
    private func tvLight() {
        guard !ticker.has("tv") else { return }  // already on: a relook is no restart
        let colors = [color(0x79c0ff, 0.22), color(0xffffff, 0.16), color(0x5a7dff, 0.26), color(0xbfe3ff, 0.18),
                      color(0xffd9a0, 0.14), color(0x79c0ff, 0.2)]
        withoutAnimation { faceGlow.backgroundColor = colors[0] }
        ticker.loop("tv", every: 3, colors.enumerated().map { index, tint in
            (at: Double(index) / 6, apply: { @MainActor [faceGlow] in faceGlow.backgroundColor = tint })
        })
    }

    /// Turns the TV's light off the face, back to the screens' blue.
    private func stopTVLight() {
        ticker.remove("tv")
        withoutAnimation { faceGlow.backgroundColor = color(0x79c0ff, 0.22) }
    }

    /// The record turning: two glints stepping around its surface, half a turn apart.
    private func spinningRecord(_ record: CGRect) -> [CALayer] {
        guard let world else { return [] }
        let turn = 1.2
        let width = Int(record.width)
        return [0.0, 0.5].enumerated().map { index, phase in
            let glint = CALayer()
            let start = Int(phase * Double(width))  // half a turn on
            glint.frame = CGRect(x: record.minX + CGFloat(start), y: record.minY, width: 1, height: 1)
            glint.backgroundColor = color(0x8f95a3)
            // One point at a time, as it turns; each glint's x is its layer's left edge.
            ticker.loop("glint\(index)", every: turn, (0..<width).map { step in
                (at: Double(step) / Double(width), apply: { @MainActor [glint] in glint.frame.origin.x = record.minX + CGFloat((start + step) % width) })
            })
            world.addSublayer(glint)
            return glint
        }
    }

    // MARK: - Particles

    // Pixel sprites: resting ones fly on the ticker, a Moment's on finite Core Animation paths. (CAEmitterLayer looked
    // the same but ignored the frame-rate cap and tripled TouchBarServer's CPU on battery: 12.7% vs 3.7%.)

    /// Beside Pix's head, low enough that rising particles stay inside the 30-point bar.
    private var besideHead: CGPoint { CGPoint(x: pix.bounds.maxX - 2, y: pix.bounds.maxY - 12) }

    /// A short puff from beside Pix's head (hearts after a Pet, Zs on a yawn), cleared with the Moment.
    private func burst(_ sprite: String) {
        momentParticles += Particles.drawFinite(sprite, count: 3, every: 0.45, from: besideHead, in: pix, rise: 10, life: 1.6, flights: 1, fps: fps, art: art)
    }

    /// Steam from the mug Pix holds during a coffee Break, cleared with the Moment.
    private func steam(for duration: Double) {
        let flights = Float(max(1, (duration / 2).rounded(.down)))  // a flight takes 2 s (its life, longer than the 1.5 s period)
        momentParticles += Particles.drawFinite("steam", count: 3, every: 1.5, from: CGPoint(x: pix.bounds.width - 4, y: pix.bounds.height - 12), in: pix,
                                     rise: 8, flights: flights, fps: fps, art: art)
    }

    private func clearAmbient() {
        ticker.remove("glint0")
        ticker.remove("glint1")
        Particles.remove(ambient, on: ticker)  // the record and its glints too: off their layer is all they need
        ambient = []
    }

    /// `layer`'s value as it is now: what is on screen mid-slide, else the model's (the presentation lags a model just set
    /// until its transaction commits).
    private func current(_ layer: CALayer, _ keyPath: String) -> Any? {
        let sliding = layer.animation(forKey: "slide-\(keyPath)") != nil
        return (sliding ? layer.presentation() ?? layer : layer).value(forKeyPath: keyPath)
    }

    private func slide(_ layer: CALayer, keyPath: String, to value: CGFloat, duration: Double) {
        let from = current(layer, keyPath)
        withoutAnimation { layer.setValue(value, forKeyPath: keyPath) }
        let move = CABasicAnimation(keyPath: keyPath)
        move.fromValue = from
        move.toValue = value
        move.duration = duration
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        move.preferredFrameRateRange = frameRange
        layer.add(move, forKey: "slide-\(keyPath)")
    }

}
