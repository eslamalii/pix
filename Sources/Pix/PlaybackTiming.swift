import AppKit

/// The two ways playback waits, finite Core Animation transactions and delayed beats, and the clock the beats are
/// measured on.
/// Tests can deliver obsolete callbacks deliberately; Playback still owns whether they are valid.
@MainActor
struct PlaybackTiming {
    var transaction: @MainActor (_ animations: () -> Void, _ completion: @escaping @MainActor () -> Void) -> Void
    var after: @MainActor (_ seconds: Double, _ work: @escaping @MainActor () -> Void) -> (() -> Void)
    var now: @MainActor () -> Double = { CACurrentMediaTime() }
    /// The Ticker's waits, only ever one pending: each replaces the one before. Nil: the Ticker uses `after`.
    var tickerAfter: (@MainActor (_ seconds: Double, _ work: @escaping @MainActor () -> Void) -> (() -> Void))?

    static var live: PlaybackTiming {
        let timer = WaitTimer()
        return PlaybackTiming(
            transaction: { animations, completion in
                CATransaction.begin()
                CATransaction.setCompletionBlock { MainActor.assumeIsolated { completion() } }
                animations()
                CATransaction.commit()
            },
            after: { seconds, work in
                let task = Task { @MainActor in
                    do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
                    work()
                }
                return { task.cancel() }
            },
            tickerAfter: { timer.wait($0, $1) }
        )
    }
}

/// One dispatch timer, re-set for each of the Ticker's waits, so that a tick doesn't cost a new Task.
@MainActor
private final class WaitTimer {
    private let timer = DispatchSource.makeTimerSource(queue: .main)
    private var work: (@MainActor () -> Void)?
    private var deadline = DispatchTime.distantFuture
    private var generation = 0

    init() {
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.fire() } }
        timer.activate()  // releasing a source that was never activated crashes
    }

    deinit { timer.cancel() }

    func wait(_ seconds: Double, _ work: @escaping @MainActor () -> Void) -> (() -> Void) {
        generation += 1
        let mine = generation
        self.work = work
        deadline = .now() + seconds
        timer.schedule(deadline: deadline, leeway: .milliseconds(5))
        return {
            guard self.generation == mine else { return }  // an old wait's cancel leaves the newer one alone
            self.work = nil
            self.deadline = .distantFuture
            self.timer.schedule(deadline: .distantFuture)
        }
    }

    private func fire() {
        guard DispatchTime.now() >= deadline, let work else { return }  // before the deadline: left over from an earlier wait
        self.work = nil  // first: the work asks for the next wait
        work()
    }
}
