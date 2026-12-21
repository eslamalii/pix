import AppKit

/// Pix's own clock for everything that moves forever (ADR 0002). Drawings register a schedule of changes; the Ticker
/// waits for exactly the earliest one, applies it directly to the layers and waits again, so the bar is only redrawn
/// when something changes. Its time is seconds on its clock since it started (or was last stopped).
@MainActor
final class Ticker {
    /// A change to a layer and the time it is due.
    struct Change {
        var due: Double
        var apply: @MainActor () -> Void
    }

    /// Given the due time of the last change applied, the next one; nil when there are no more.
    typealias Schedule = @MainActor (_ after: Double) -> Change?

    private struct Entry {
        var schedule: Schedule
        var next: Change
    }

    private let wait: @MainActor (Double, @escaping @MainActor () -> Void) -> (() -> Void)
    private var entries: [String: Entry] = [:]
    /// The changes collected to apply now and not applied yet: a schedule replaced or dropped meanwhile takes its own out.
    private var batch: [String: @MainActor () -> Void] = [:]
    private let clock: @MainActor () -> Double
    private var origin: Double
    private var lastApplied: Double?
    private var cancelWait: (() -> Void)?
    private var waitingFor = 0.0
    /// Bumped with each wait asked for, so a superseded one that fires anyway can't apply anything.
    private var generation = 0

    /// The cap: no two applications come closer than 1/fps. A new value counts from the next wait.
    var fps = 12 { didSet { arm() } }

    /// Seconds since it started.
    var time: Double { clock() - origin }

    init(after: @escaping @MainActor (Double, @escaping @MainActor () -> Void) -> (() -> Void),
         now: @escaping @MainActor () -> Double = { CACurrentMediaTime() }) {
        wait = after
        clock = now
        origin = now()
    }

    convenience init(timing: PlaybackTiming) { self.init(after: timing.after) }

    /// Runs `schedule` under `key`, in place of any earlier one. It is asked from now on.
    func register(_ key: String, _ schedule: @escaping Schedule) {
        batch[key] = nil
        if let next = schedule(time) { entries[key] = Entry(schedule: schedule, next: next) } else { entries[key] = nil }
        arm()
    }

    /// A loop of discrete changes: `keys` are fractions of `period` (like keyTimes), each applied when the loop reaches
    /// it, starting from now. What shows before the first key is the caller's to set.
    func loop(_ key: String, every period: Double, _ keys: [(at: Double, apply: @MainActor () -> Void)]) {
        let start = time
        register(key) { after in
            var lap = max(0, Int(((after - start) / period).rounded(.down)))
            while true {
                for key in keys {
                    let due = start + (Double(lap) + key.at) * period
                    if due > after { return Change(due: due, apply: key.apply) }
                }
                lap += 1
            }
        }
    }

    func has(_ key: String) -> Bool { entries[key] != nil }

    func remove(_ key: String) {
        batch[key] = nil  // a schedule that has ended has no entry, but its last change may still be waiting
        guard entries.removeValue(forKey: key) != nil else { return }
        arm()
    }

    /// Cancels the wait and drops every schedule; the next registration starts from time 0.
    func stop() {
        cancelWait?()
        cancelWait = nil
        generation += 1
        entries = [:]
        batch = [:]
        origin = clock()
        lastApplied = nil
    }

    private var frame: Double { 1 / Double(max(1, fps)) }

    /// Waits for the earliest change, or as long as the cap needs; an unchanged wait is kept as it is.
    private func arm() {
        guard let earliest = entries.values.map(\.next.due).min() else {
            cancelWait?()
            cancelWait = nil
            return
        }
        let target = max(earliest, (lastApplied ?? -.infinity) + frame)
        if cancelWait != nil, target == waitingFor { return }
        cancelWait?()
        generation += 1
        let mine = generation
        waitingFor = target
        cancelWait = wait(max(0, target - time)) { [weak self] in
            guard let self, generation == mine else { return }
            fire(at: target)
        }
    }

    /// Applies each schedule's next change if it is due within a frame of the earliest, in one transaction.
    private func fire(at target: Double) {
        cancelWait = nil
        let now = max(target, time)
        let limit = max(now, (entries.values.map(\.next.due).min() ?? now) + frame)
        let due = entries.filter { $0.value.next.due <= limit }
        // A schedule that wants changes faster than the cap skips the ones the cap dropped, as Core Animation does at a
        // capped rate: only the latest due by now is applied (so a skipped blink still ends with the eyes open), and the
        // next one is the first after now, so the schedule stays on its own grid instead of falling behind.
        for (key, entry) in due {
            var apply = entry.next.apply
            var next = entry.schedule(entry.next.due)
            while let skipped = next, skipped.due <= now - 1e-9 {  // due right now is not passed: rounding alone mustn't drop it
                apply = skipped.apply
                next = entry.schedule(skipped.due)
            }
            batch[key] = apply
            entries[key] = next.map { Entry(schedule: entry.schedule, next: $0) }
        }
        lastApplied = now  // before the changes: one of them may stop the ticker, and its clock starts over
        withoutAnimation {
            while let key = batch.keys.first { batch.removeValue(forKey: key)?() }
        }
        arm()
    }
}

extension Ticker {
    /// The key for a schedule that belongs to `layer`, so removing the layer means removing this too.
    nonisolated static func key(_ prefix: String, for layer: CALayer) -> String { "\(prefix)\(ObjectIdentifier(layer).hashValue)" }

    /// Plays `appearance(f)`, for f the fraction of the way through a lap of `lap` seconds, forever, starting `offset` seconds
    /// in: `apply` is given the appearance now, and then each one the lap changes to. `samples` per lap say how finely to look;
    /// only where the appearance differs from the one before is a change scheduled, so a still stretch schedules nothing.
    func cycle<Appearance: Equatable & Sendable>(_ key: String, every lap: Double, offset: Double, samples: Int, appearance: (Double) -> Appearance,
                                apply: @escaping @MainActor (Appearance) -> Void) {
        let phase = (offset / lap).truncatingRemainder(dividingBy: 1)
        var shown = appearance(0)
        var changes: [(at: Double, appearance: Appearance)] = []
        for j in 1...samples {
            let f = Double(j) / Double(samples)
            let next = appearance(j == samples ? 0 : f)
            if next != shown { changes.append((f, next)) }
            shown = next
        }
        apply(appearance(phase))
        guard !changes.isEmpty else { return }
        let begin = time - phase * lap
        register(key) { after in
            var n = max(0, Int(((after - begin) / lap).rounded(.down)))
            while true {
                for change in changes where begin + (Double(n) + change.at) * lap > after {
                    return Change(due: begin + (Double(n) + change.at) * lap) { apply(change.appearance) }
                }
                n += 1
            }
        }
    }
}
