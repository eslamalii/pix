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
    var spells: [TypingRhythm.Spell] = []
    for _ in 0..<200 { spells.append(rhythm.next()) }
    #expect(spells.first?.typing == true)
    for (index, spell) in spells.enumerated() {
        #expect(spell.typing == index.isMultiple(of: 2))
        #expect((spell.typing ? TypingRhythm.bursts : TypingRhythm.pauses).contains(spell.duration))
    }
    #expect(Set(spells.map(\.duration)).count > 100, "random, not fixed")
}

@Test func typingIsNonstopWhileAnAgentWorks() {
    var rhythm = TypingRhythm(random: seeded(3))
    let spells = (0..<20).map { _ in rhythm.next(agentWorking: true) }
    #expect(spells.allSatisfy { $0.typing && $0.duration == TypingRhythm.agentBurst })
}
