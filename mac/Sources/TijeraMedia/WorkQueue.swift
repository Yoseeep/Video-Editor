import Dispatch
import Synchronization

/// Hace en su propia cola un trabajo que bloquea el hilo, como leer un vídeo entero.
///
/// En los hilos de Swift, varios trabajos así a la vez los agotarían y ninguno terminaría.
func onOwnQueue<T: Sendable>(_ name: String, _ work: @escaping @Sendable (_ isCancelled: @escaping () -> Bool) throws -> T) async throws -> T {
    let cancelled = Atomic(false)
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue(label: "tijera.\(name)", qos: .userInitiated).async {
                continuation.resume(with: Result { try work { cancelled.load(ordering: .relaxed) } })
            }
        }
    } onCancel: {
        cancelled.store(true, ordering: .relaxed)
    }
}
