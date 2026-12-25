import Foundation

public struct CaptionStyle: Codable, Equatable, Sendable {
    public enum Size: String, Codable, CaseIterable, Sendable { case small, medium, large }
    public enum Position: String, Codable, CaseIterable, Sendable { case top, middle, bottom, custom }

    /// El centro del subtítulo, de 0 a 1 desde la esquina de abajo a la izquierda.
    public struct Place: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public var size = Size.medium
    public var position = Position.bottom
    public var hasBackground = true
    /// Dónde se dejó al colocarlo a mano. Se recuerda aunque luego se elija otra posición.
    public private(set) var place: Place?

    public init(size: Size = .medium, position: Position = .bottom, hasBackground: Bool = true) {
        self.size = size
        self.position = position
        self.hasBackground = hasBackground
    }

    /// Al pasar a personalizado por primera vez, el subtítulo se queda más o menos donde estaba.
    public mutating func choose(_ position: Position) {
        if position == .custom, place == nil {
            place = switch self.position {
            case .top: Place(x: 0.5, y: 0.9)
            case .middle: Place(x: 0.5, y: 0.5)
            case .bottom, .custom: Place(x: 0.5, y: 0.1)
            }
        }
        self.position = position
    }

    /// Lo coloca a mano. Cerca del centro, a lo ancho, se queda centrado.
    public mutating func move(to place: Place) {
        let x = min(max(place.x, 0), 1)
        self.place = Place(x: abs(x - 0.5) < 0.02 ? 0.5 : x, y: min(max(place.y, 0), 1))
        position = .custom
    }
}

/// Un subtítulo tal como se ve, con los tiempos del vídeo ya cortado.
public struct ShownCaption: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let text: String
    public let range: TimeRange

    public init(id: UUID, text: String, range: TimeRange) {
        self.id = id
        self.text = text
        self.range = range
    }
}

/// Los subtítulos de un vídeo. Guardan los tiempos del original, así que cambiar los cortes no toca las correcciones.
public struct CaptionTrack: Codable, Equatable, Sendable {
    public let language: String
    public var style: CaptionStyle
    /// Ordenados y sin solaparse.
    public private(set) var captions: [Caption]

    /// Si se ha tocado algo desde que se generaron, además del estilo.
    public private(set) var hasCorrections = false

    private static let shortestVisible = 0.01
    private static let shortestShown = 1.0

    public init(language: String, captions: [Caption], style: CaptionStyle = CaptionStyle()) {
        self.language = language
        self.captions = captions
        self.style = style
    }

    /// Lo que queda después de los cortes, en el tiempo del resultado.
    public func shown(in map: CutMap) -> [ShownCaption] {
        func output(_ range: TimeRange) -> TimeRange? {
            let result = TimeRange(start: map.toOutput(range.start), end: map.toOutput(range.end))
            return result.duration > Self.shortestVisible ? result : nil
        }
        let visible = captions.compactMap { caption -> ShownCaption? in
            if let text = caption.correctedText {
                return output(caption.range).map { ShownCaption(id: caption.id, text: text, range: $0) }
            }
            let words = caption.words.compactMap { word in output(word.range).map { (text: word.text, range: $0) } }
            guard let first = words.first, let last = words.last,
                  let range = caption.isMoved ? output(caption.range) : TimeRange(start: first.range.start, end: last.range.end) else { return nil }
            return ShownCaption(id: caption.id, text: words.map(\.text).joined(separator: " "),
                                range: range)
        }
        // Uno muy corto se alarga para que dé tiempo a leerlo.
        return visible.enumerated().map { index, caption in
            let limit = index + 1 < visible.count ? visible[index + 1].range.start : map.outputDuration
            let end = max(caption.range.end, min(caption.range.start + Self.shortestShown, limit))
            return ShownCaption(id: caption.id, text: caption.text, range: TimeRange(start: caption.range.start, end: end))
        }
    }

    /// Un texto vacío borra el subtítulo.
    public mutating func setText(_ id: UUID, _ text: String) {
        guard let index = index(of: id) else { return }
        let clean = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if clean.isEmpty {
            captions.remove(at: index)
        } else if clean != captions[index].text {
            captions[index].correctedText = clean
        } else {
            return
        }
        hasCorrections = true
    }

    /// Cambia los tiempos sin pisar a los vecinos. Las palabras que se corten siguen desapareciendo.
    public mutating func setRange(_ id: UUID, _ range: TimeRange) {
        guard let index = index(of: id) else { return }
        let room = TimeRange(start: index > 0 ? captions[index - 1].range.end : 0,
                             end: index + 1 < captions.count ? captions[index + 1].range.start : .infinity)
        guard let new = range.clamped(to: room), new != captions[index].range else { return }
        captions[index].isMoved = true
        captions[index].range = new
        hasCorrections = true
    }

    /// Lo parte en dos en ese momento. No hace nada si una mitad se quedaría sin texto.
    public mutating func split(_ id: UUID, at time: Double) {
        guard let index = index(of: id) else { return }
        let caption = captions[index]
        guard caption.range.start < time, time < caption.range.end else { return }
        let before = caption.words.filter { ($0.range.start + $0.range.end) / 2 < time }
        let after = Array(caption.words.dropFirst(before.count))
        var left = caption, right: Caption
        if let text = caption.correctedText {
            let target = Double(text.count) * (time - caption.range.start) / caption.range.duration
            let spaces = text.indices.filter { text[$0] == " " }
            guard let space = spaces.min(by: { abs(distance(text, $0) - target) < abs(distance(text, $1) - target) }) else { return }
            left.correctedText = String(text[..<space])
            left.range.end = time
            right = Caption(range: TimeRange(start: time, end: caption.range.end), words: after,
                            correctedText: String(text[text.index(after: space)...]), isMoved: caption.isMoved)
        } else {
            guard let last = before.last, let first = after.first else { return }
            left.range.end = caption.isMoved ? time : last.range.end
            right = Caption(range: TimeRange(start: caption.isMoved ? time : first.range.start, end: caption.range.end), words: after, isMoved: caption.isMoved)
        }
        left.words = before
        captions.replaceSubrange(index...index, with: [left, right])
        hasCorrections = true
    }

    /// Lo une con el siguiente.
    public mutating func merge(_ id: UUID) {
        guard let index = index(of: id), index + 1 < captions.count else { return }
        let next = captions[index + 1]
        if captions[index].correctedText != nil || next.correctedText != nil {
            captions[index].correctedText = captions[index].text + " " + next.text
        }
        captions[index].isMoved = captions[index].isMoved || next.isMoved
        captions[index].words += next.words
        captions[index].range.end = next.range.end
        captions.remove(at: index + 1)
        hasCorrections = true
    }

    public mutating func remove(_ id: UUID) {
        guard let index = index(of: id) else { return }
        captions.remove(at: index)
        hasCorrections = true
    }

    private func index(of id: UUID) -> Int? { captions.firstIndex { $0.id == id } }

    private func distance(_ text: String, _ index: String.Index) -> Double {
        Double(text.distance(from: text.startIndex, to: index))
    }
}

extension [ShownCaption] {
    /// El que se ve en ese momento del resultado. Están ordenados.
    public func caption(at time: Double) -> ShownCaption? {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if self[middle].range.end <= time { low = middle + 1 } else { high = middle }
        }
        return low < count && self[low].range.start <= time ? self[low] : nil
    }
}
