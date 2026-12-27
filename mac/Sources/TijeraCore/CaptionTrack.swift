import Foundation

public struct CaptionStyle: Codable, Equatable, Sendable {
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

    public static let fontSizes = 20.0...160

    /// En un vídeo de 1080 líneas. En los demás se ve igual de grande en proporción.
    public var fontSize = 60.0
    public var position = Position.bottom
    public var textColor = CaptionColor.white
    public var hasBackground = true
    public var backgroundColor = CaptionColor(red: 0, green: 0, blue: 0, alpha: 0.65)
    /// Cambia el color de la letra cuando no se lee sobre lo que tiene detrás.
    public var adaptsColor = false
    /// Si los subtítulos salen en el vídeo. Ocultos se conservan, pero ni se ven ni se exportan.
    public var isVisible = true
    /// Dónde se dejó al colocarlo a mano. Se recuerda aunque luego se elija otra posición.
    public private(set) var place: Place?

    public init(fontSize: Double = 60, position: Position = .bottom, hasBackground: Bool = true) {
        self.fontSize = fontSize
        self.position = position
        self.hasBackground = hasBackground
    }

    /// Los trabajos guardados con versiones anteriores no tienen todos los datos, y el tamaño era una palabra.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func value<Value: Decodable>(_ key: CodingKeys, _ standard: Value) throws -> Value { try values.decodeIfPresent(Value.self, forKey: key) ?? standard }
        let old = try decoder.container(keyedBy: OldKeys.self).decodeIfPresent(String.self, forKey: .size)
        fontSize = try value(.fontSize, old.flatMap { ["small": 43, "large": 76][$0] } ?? 60)
        position = try value(.position, position)
        textColor = try value(.textColor, textColor)
        hasBackground = try value(.hasBackground, hasBackground)
        backgroundColor = try value(.backgroundColor, backgroundColor)
        adaptsColor = try value(.adaptsColor, adaptsColor)
        isVisible = try value(.isVisible, isVisible)
        place = try values.decodeIfPresent(Place.self, forKey: .place)
    }

    private enum OldKeys: String, CodingKey { case size }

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

    /// Por dónde se puede partir: donde está el vídeo o, si ahí no se puede, por la mitad. `nil` si solo tiene una palabra.
    public func splitTime(of id: UUID, near time: Double) -> Double? {
        guard let caption = index(of: id).map({ captions[$0] }) else { return nil }
        let range = caption.range
        if caption.correctedText != nil || caption.isMoved {
            guard caption.text.contains(" ") else { return nil }
            return range.start + 0.1 <= time && time <= range.end - 0.1 ? time : (range.start + range.end) / 2
        }
        guard caption.words.count > 1 else { return nil }
        let before = caption.words.count { $0.middle < time }
        return range.start < time && time < range.end && 0 < before && before < caption.words.count
            ? time : caption.words[caption.words.count / 2].range.start
    }

    /// Lo parte en dos en ese momento. No hace nada si una mitad se quedaría sin texto.
    public mutating func split(_ id: UUID, at time: Double) {
        guard let index = index(of: id) else { return }
        let caption = captions[index]
        guard caption.range.start < time, time < caption.range.end else { return }
        var count = caption.words.count { $0.middle < time }
        // Con los tiempos cambiados a mano, las palabras pueden caer fuera: se deja al menos una a cada lado.
        if caption.isMoved, caption.words.count > 1 { count = min(max(count, 1), caption.words.count - 1) }
        let before = Array(caption.words.prefix(count)), after = Array(caption.words.dropFirst(count))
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

    /// Pone lo que se dice ahora en un tramo regrabado. Los subtítulos que toca se vuelven a repartir.
    public mutating func replace(_ range: TimeRange, with words: [Word], lineLength: Int = 42) {
        let touched = captions.filter { $0.range.overlaps(range) || $0.words.contains { $0.range.overlaps(range) } }
        let new = CaptionBuilder.build(touched.flatMap(\.spokenWords).replacing(range, with: words), lineLength: lineLength)
        captions = (captions.filter { caption in !touched.contains { $0.id == caption.id } } + new).sorted { $0.range.start < $1.range.start }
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

private extension Word {
    var middle: Double { (range.start + range.end) / 2 }
}

private extension Caption {
    /// Sus palabras tal como se leen. Si se corrigió el texto o los tiempos, se reparten por igual.
    var spokenWords: [Word] {
        if correctedText == nil, !isMoved { return words }
        let texts = text.split(separator: " ").map(String.init)
        if !isMoved, texts.count == words.count { return zip(texts, words).map { Word(text: $0, range: $1.range) } }
        let step = range.duration / Double(max(texts.count, 1))
        return texts.enumerated().map { index, text in
            Word(text: text, range: TimeRange(start: range.start + Double(index) * step, end: range.start + Double(index + 1) * step))
        }
    }
}

extension [Word] {
    /// Cambia lo que se dice en un tramo. Una palabra a caballo se queda si la mayor parte está fuera.
    public func replacing(_ range: TimeRange, with words: [Word]) -> [Word] {
        let kept = compactMap { word -> Word? in
            guard word.range.overlaps(range) else { return word }
            if word.middle < range.start { return Word(text: word.text, range: TimeRange(start: word.range.start, end: range.start)) }
            if word.middle >= range.end { return Word(text: word.text, range: TimeRange(start: range.end, end: word.range.end)) }
            return nil
        }
        return (kept + words).sorted { $0.range.start < $1.range.start }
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
