import Testing
@testable import KiteCore

@Suite("Track switch gate: stale resolves never play")
struct TrackSwitchGateTests {
    @Test func latestTicketIsCurrent() {
        var gate = TrackSwitchGate()
        let ticket = gate.begin()
        #expect(gate.isCurrent(ticket))
        #expect(gate.generation == ticket)
    }

    @Test func rapidSkipsSettleOnLastTap() {
        var gate = TrackSwitchGate()
        // Three quick next taps; resolves finish out of order.
        let first = gate.begin()
        let second = gate.begin()
        let third = gate.begin()
        #expect(!gate.isCurrent(first))
        #expect(!gate.isCurrent(second))
        #expect(gate.isCurrent(third))
    }

    @Test func ticketsAreMonotonicAndNeverReused() {
        var gate = TrackSwitchGate()
        var seen: Set<Int> = []
        for _ in 0..<100 {
            let ticket = gate.begin()
            #expect(!seen.contains(ticket))
            seen.insert(ticket)
        }
        #expect(gate.generation == 100)
    }
}
