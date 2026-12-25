/// How Pix types at the desk, the way people do: a burst of 2–4 s, then a pause of 2–5 s with its hands still, and so
/// on. While an Agent works it types without pausing, in one-second bursts back to back (the monitors move a line at
/// each one's start).
public struct TypingRhythm {
    /// One stretch of typing or of keeping still.
    public struct Stretch: Equatable, Sendable {
        public var typing: Bool
        public var duration: Double
    }

    public static let bursts = 2.0...4.0
    public static let pauses = 2.0...5.0
    /// How long each burst of nonstop typing is while an Agent works.
    public static let agentBurst = 1.0

    private let random: () -> Double
    private var typingNext = true

    /// `random` returns a number in 0..<1; tests pass a seeded one.
    public init(random: @escaping () -> Double = { Double.random(in: 0..<1) }) { self.random = random }

    /// The next stretch: a burst after a pause and the other way round (the first is a burst). With `agentWorking`, always a
    /// short burst.
    public mutating func next(agentWorking: Bool = false) -> Stretch {
        if agentWorking {
            typingNext = false  // a pause, if the Agent finishes, follows this burst
            return Stretch(typing: true, duration: Self.agentBurst)
        }
        let range = typingNext ? Self.bursts : Self.pauses
        defer { typingNext.toggle() }
        return Stretch(typing: typingNext, duration: range.lowerBound + random() * (range.upperBound - range.lowerBound))
    }
}
