import Synchronization

/// Vigila una operación y la repite si deja de dar señales de vida.
///
/// La exportación de macOS se queda parada muy de vez en cuando, sin dar error. Sin esto, la app esperaría para siempre.
enum StallGuard {
    struct Stalled: Error {}

    final class Attempt: Sendable {
        // Este reloj se para con el Mac dormido: cerrar la tapa no cuenta como un bloqueo.
        private let state = Mutex((sign: -1.0, time: SuspendingClock.now, isCurrent: true))

        /// `false` cuando ya se ha dado por perdido. Puede seguir en marcha si no atiende a la cancelación.
        var isCurrent: Bool { state.withLock { $0.isCurrent } }

        /// Cualquier valor distinto del anterior cuenta como señal de vida.
        func alive(_ sign: Double) {
            state.withLock { if sign != $0.sign { ($0.sign, $0.time) = (sign, .now) } }
        }

        fileprivate var age: Duration { state.withLock { SuspendingClock.now - $0.time } }
        fileprivate func end() { state.withLock { $0.isCurrent = false } }
    }

    static func run<T: Sendable>(limit: Duration, attempts: Int,
                                 _ operation: @escaping @Sendable (Attempt) async throws -> T) async throws -> T {
        for attempt in 1...attempts {
            do {
                return try await once(limit: limit, operation)
            } catch is Stalled where attempt < attempts {
                continue
            }
        }
        throw Stalled()
    }

    private static func once<T: Sendable>(limit: Duration, _ operation: @escaping @Sendable (Attempt) async throws -> T) async throws -> T {
        let attempt = Attempt()
        // No se usa un grupo de tareas porque esperaría a la operación parada, que puede ignorar la cancelación.
        let (results, sink) = AsyncStream.makeStream(of: Result<T, any Error>.self, bufferingPolicy: .bufferingOldest(1))
        let work = Task {
            do {
                sink.yield(.success(try await operation(attempt)))
            } catch {
                sink.yield(.failure(error))
            }
        }
        let watch = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: min(limit / 4, .seconds(1)))
                if attempt.age > limit { sink.yield(.failure(Stalled())) }
            }
        }
        defer {
            attempt.end()
            work.cancel()
            watch.cancel()
        }
        // Al cancelar, la secuencia termina sola.
        for await result in results { return try result.get() }
        throw CancellationError()
    }
}
