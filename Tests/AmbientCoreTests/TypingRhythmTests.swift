import Testing
import AmbientCore

/// A small repeatable generator for tests.
private func seeded(_ seed: UInt64) -> () -> Double {
    var state = seed
    return {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
}

@Test func typingBurstsAndPausesAlternateWithinTheirBounds() {
    var rhythm = TypingRhythm(random: seeded(7))
    var stretches: [TypingRhythm.Stretch] = []
    for _ in 0..<200 { stretches.append(rhythm.next()) }
    #expect(stretches.first?.typing == true)
    for (index, stretch) in stretches.enumerated() {
        #expect(stretch.typing == index.isMultiple(of: 2))
        #expect((stretch.typing ? TypingRhythm.bursts : TypingRhythm.pauses).contains(stretch.duration))
    }
    #expect(Set(stretches.map(\.duration)).count > 100, "random, not fixed")
}

@Test func typingIsNonstopWhileAnAgentWorks() {
    var rhythm = TypingRhythm(random: seeded(3))
    let stretches = (0..<20).map { _ in rhythm.next(agentWorking: true) }
    #expect(stretches.allSatisfy { $0.typing && $0.duration == TypingRhythm.agentBurst })
}
