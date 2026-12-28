/// Deshacer y rehacer guardando cada estado completo.
public struct History<State: Equatable> {
    public private(set) var current: State
    private var past: [State] = []
    private var future: [State] = []

    public init(_ state: State) {
        current = state
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public mutating func apply(_ change: (inout State) -> Void) {
        var next = current
        change(&next)
        guard next != current else { return }
        past.append(current)
        future = []
        current = next
    }

    /// Cambia el estado actual sin crear un paso que se pueda deshacer.
    public mutating func amend(_ change: (inout State) -> Void) {
        change(&current)
    }

    /// Lo mismo, también en los pasos que se pueden deshacer y rehacer.
    public mutating func amendAll(_ change: (inout State) -> Void) {
        change(&current)
        for index in past.indices { change(&past[index]) }
        for index in future.indices { change(&future[index]) }
    }

    public mutating func undo() {
        guard let previous = past.popLast() else { return }
        future.append(current)
        current = previous
    }

    public mutating func redo() {
        guard let next = future.popLast() else { return }
        past.append(current)
        current = next
    }
}

extension History: Sendable where State: Sendable {}
