import Foundation

/// Un rato en el que habla la misma persona.
public struct SpeakerTurn: Codable, Equatable, Sendable {
    public var speaker: Int
    public var range: TimeRange

    public init(speaker: Int, range: TimeRange) {
        self.speaker = speaker
        self.range = range
    }
}

extension [SpeakerTurn] {
    /// Turnos seguidos que cubren todo el vídeo, con las personas numeradas por orden de aparición.
    ///
    /// Cada cambio cae a mitad de la pausa, para no comerse el principio de una palabra. Si dos se pisan, el trozo es de quien ya hablaba.
    public func arranged(duration: Double) -> [SpeakerTurn] {
        // Quien casi no habla suele ser un golpe que dejó pasar el aislador.
        let spoken = Dictionary(grouping: self, by: \.speaker).mapValues { $0.reduce(0) { $0 + $1.range.duration } }
        let least = Swift.min(3, spoken.values.reduce(0, +) * 0.1)
        var turns: [SpeakerTurn] = []
        for var turn in sorted(by: { $0.range.start < $1.range.start }) where spoken[turn.speaker]! >= least {
            guard let last = turns.last else { turns = [turn]; continue }
            turn.range.start = Swift.max(turn.range.start, last.range.end)
            if turn.speaker == last.speaker {
                turns[turns.count - 1].range.end = Swift.max(last.range.end, turn.range.end)
            } else if turn.range.duration >= 0.3 {
                turns.append(turn)
            }
        }
        var people: [Int] = []
        for index in turns.indices {
            if !people.contains(turns[index].speaker) { people.append(turns[index].speaker) }
            turns[index].speaker = people.firstIndex(of: turns[index].speaker)!
            if index > 0 {
                let middle = (turns[index - 1].range.end + turns[index].range.start) / 2
                turns[index - 1].range.end = middle
                turns[index].range.start = middle
            }
        }
        if !turns.isEmpty {
            turns[0].range.start = 0
            turns[turns.count - 1].range.end = Swift.max(duration, turns[turns.count - 1].range.start)
        }
        return turns
    }
}
