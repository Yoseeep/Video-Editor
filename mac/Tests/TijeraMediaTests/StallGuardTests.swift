import Synchronization
import Testing
@testable import TijeraMedia

@Suite(.timeLimit(.minutes(1))) struct StallGuardTests {
    private struct Boom: Error {}

    /// Una operación que se queda colgada y además ignora la cancelación, como hace a veces la exportación de macOS.
    private static func hang() async {
        await withUnsafeContinuation { (_: UnsafeContinuation<Void, Never>) in }
    }

    @Test func retriesWhenProgressStops() async throws {
        let attempts = Atomic(0)
        let result = try await StallGuard.run(limit: .milliseconds(200), attempts: 2) { attempt in
            attempt.alive(0.3)
            if attempts.add(1, ordering: .relaxed).newValue == 1 { await Self.hang() }
            return "listo"
        }
        #expect(result == "listo")
        #expect(attempts.load(ordering: .relaxed) == 2)
    }

    @Test func givesUpAfterLastAttempt() async {
        await #expect(throws: StallGuard.Stalled.self) {
            try await StallGuard.run(limit: .milliseconds(100), attempts: 2) { _ in await Self.hang() }
        }
    }

    @Test func slowButAdvancingIsNotAStall() async throws {
        let attempts = Atomic(0)
        try await StallGuard.run(limit: .milliseconds(400), attempts: 2) { attempt in
            attempts.add(1, ordering: .relaxed)
            for step in 1...10 {
                try await Task.sleep(for: .milliseconds(100))
                attempt.alive(Double(step) / 10)
            }
        }
        #expect(attempts.load(ordering: .relaxed) == 1)
    }

    @Test func repeatedSameProgressIsAStall() async {
        await #expect(throws: StallGuard.Stalled.self) {
            try await StallGuard.run(limit: .milliseconds(200), attempts: 1) { attempt in
                while true { attempt.alive(0.5); try await Task.sleep(for: .milliseconds(20)) }
            }
        }
    }

    @Test func realErrorsAreNotRetried() async {
        let attempts = Atomic(0)
        await #expect(throws: Boom.self) {
            try await StallGuard.run(limit: .seconds(5), attempts: 3) { _ in
                attempts.add(1, ordering: .relaxed)
                throw Boom()
            }
        }
        #expect(attempts.load(ordering: .relaxed) == 1)
    }

    @Test func cancellationDoesNotWaitForTheStuckOperation() async throws {
        let task = Task { try await StallGuard.run(limit: .seconds(30), attempts: 1) { _ in await Self.hang() } }
        try await Task.sleep(for: .milliseconds(50))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test func abandonedAttemptIsNoLongerCurrent() async throws {
        let seen = Mutex<[StallGuard.Attempt]>([])
        try await StallGuard.run(limit: .milliseconds(100), attempts: 2) { attempt in
            if seen.withLock({ $0.append(attempt); return $0.count }) == 1 { await Self.hang() }
            #expect(attempt.isCurrent)
        }
        #expect(seen.withLock { $0.map(\.isCurrent) } == [false, false])
    }
}
