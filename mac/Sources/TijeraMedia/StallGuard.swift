import Synchronization

/// Vigila una operación con progreso y la repite si deja de avanzar.
///
/// La exportación de macOS se queda parada muy de vez en cuando, sin dar error. Sin esto, la app esperaría para siempre.
enum StallGuard {
    struct Stalled: Error {}

    private final class LastProgress: Sendable {
        private let state = Mutex((value: -1.0, time: ContinuousClock.now))
        var age: Duration { state.withLock { ContinuousClock.now - $0.time } }
        func update(_ value: Double) {
            state.withLock { if value != $0.value { $0 = (value, .now) } }
        }
    }

    static func run<T: Sendable>(limit: Duration, attempts: Int,
                                 _ operation: @escaping @Sendable (_ progress: @escaping @Sendable (Double) -> Void) async throws -> T) async throws -> T {
        for attempt in 1...attempts {
            do {
                return try await once(limit: limit, operation)
            } catch is Stalled where attempt < attempts {
                continue
            }
        }
        throw Stalled()
    }

    private static func once<T: Sendable>(limit: Duration, _ operation: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> T) async throws -> T {
        let last = LastProgress()
        // No se usa un grupo de tareas porque esperaría a la operación parada, que puede ignorar la cancelación.
        let (results, sink) = AsyncStream.makeStream(of: Result<T, any Error>.self, bufferingPolicy: .bufferingOldest(1))
        let work = Task {
            do {
                sink.yield(.success(try await operation { last.update($0) }))
            } catch {
                sink.yield(.failure(error))
            }
        }
        let watch = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: min(limit / 4, .seconds(1)))
                if last.age > limit { sink.yield(.failure(Stalled())) }
            }
        }
        defer {
            work.cancel()
            watch.cancel()
        }
        // Al cancelar, la secuencia termina sola.
        for await result in results { return try result.get() }
        throw CancellationError()
    }
}
