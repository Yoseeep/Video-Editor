import Foundation

/// De dónde sale el sonido de una pista. El número es la pista del vídeo.
public enum TrackSource: Codable, Hashable, Sendable {
    /// `background` es lo que no es ni la voz ni la música.
    case original(Int32), voice(Int32), music(Int32), background(Int32)

    public var number: Int32 {
        switch self { case .original(let id), .voice(let id), .music(let id), .background(let id): id }
    }

    /// El archivo dentro de la carpeta del trabajo. El sonido original está en el propio vídeo.
    public var file: String? {
        switch self {
        case .original: nil
        case .voice(let id): "voz-\(id).m4a"
        case .music(let id): "musica-\(id).m4a"
        // Las primeras versiones lo llamaban «fondo-…», con restos de voz y la música dentro. Con otro nombre, esos trabajos se separan de nuevo al abrirlos.
        case .background(let id): "ambiente-\(id).m4a"
        }
    }
}

/// Una corrección grabada con el micrófono.
public struct Take: Codable, Identifiable, Equatable, Sendable {
    public enum Fit: Equatable, Sendable { case fits, longer(by: Double) }

    public private(set) var id: UUID
    public let file: String
    /// Lo que dura la grabación entera.
    public let length: Double
    /// Desde qué momento de la grabación suena.
    public private(set) var offset = 0.0
    /// Lo que sustituye en la pista, en tiempo del vídeo original.
    public var range: TimeRange
    /// Para igualar su volumen al de la voz.
    public var gain: Double

    public init(id: UUID = UUID(), file: String, length: Double, range: TimeRange, gain: Double = 1) {
        self.id = id
        self.file = file
        self.length = length
        self.range = range
        self.gain = gain
    }

    public var fit: Fit {
        let extra = length - offset - range.duration
        return extra > 0.05 ? .longer(by: extra) : .fits
    }

    /// Lo que queda de la toma a cada lado de `other`.
    fileprivate func removing(_ other: TimeRange) -> [Take] {
        range.removing(other).enumerated().map { index, piece in
            var take = self
            if index > 0 { take.id = UUID() }
            take.offset += piece.start - range.start
            take.range = piece
            return take
        }
    }
}

public struct AudioTrack: Codable, Identifiable, Equatable, Sendable {
    public let id: TrackSource
    /// De 0 a 2; 1 es el volumen original.
    public var volume = 1.0
    public var isMuted = false
    public var isRemoved = false
    /// Ordenados y sin tocarse.
    public private(set) var erased: [TimeRange] = []
    /// Ordenadas y sin solaparse.
    public private(set) var takes: [Take] = []

    public init(_ id: TrackSource) {
        self.id = id
    }

    public mutating func erase(_ range: TimeRange) {
        guard range.duration > 0 else { return }
        erased = (erased + [range]).merged()
    }

    public mutating func restore(_ range: TimeRange) {
        erased = erased.flatMap { $0.removing(range) }
    }

    public func isErased(_ range: TimeRange) -> Bool {
        erased.contains { $0.start <= range.start + 0.001 && $0.end >= range.end - 0.001 }
    }

    /// La toma nueva gana a las que haya debajo y suena aunque ese tramo estuviera borrado.
    public mutating func add(_ take: Take) {
        restore(take.range)
        takes = (takes.flatMap { $0.removing(take.range) } + [take]).sorted { $0.range.start < $1.range.start }
    }

    public mutating func removeTake(_ id: UUID) {
        takes.removeAll { $0.id == id }
    }

    public func hasTakes(in range: TimeRange) -> Bool { takes.contains { $0.range.overlaps(range) } }

    /// Quita las tomas que toca y vuelve a sonar lo que había debajo.
    public mutating func removeTakes(in range: TimeRange) {
        takes.removeAll { $0.range.overlaps(range) }
    }

    /// Dónde calla el sonido de la propia pista: lo borrado y lo que ocupan las tomas.
    public var silent: [TimeRange] { (erased + takes.map(\.range)).merged() }

    /// Dónde suena una toma, en tiempo del vídeo original.
    public func audibleParts(of take: Take) -> [TimeRange] {
        let end = min(take.range.end, take.range.start + take.length - take.offset)
        guard end > take.range.start else { return [] }
        return erased.reduce([TimeRange(start: take.range.start, end: end)]) { parts, gap in parts.flatMap { $0.removing(gap) } }
    }

    fileprivate func copy(as id: TrackSource) -> AudioTrack {
        var track = AudioTrack(id)
        (track.volume, track.isMuted, track.isRemoved, track.erased, track.takes) = (volume, isMuted, isRemoved, erased, takes)
        return track
    }

    fileprivate mutating func replaceTakesWithSilence() {
        erased = silent
        takes = []
    }
}

/// Lo que se ha cambiado en el sonido. El vídeo original no se toca.
public struct AudioEdit: Codable, Equatable, Sendable {
    public private(set) var tracks: [AudioTrack]

    public init(originals: [Int32]) {
        tracks = originals.map { AudioTrack(.original($0)) }
    }

    /// Los archivos del trabajo que hacen falta.
    public var files: Set<String> {
        Set(tracks.compactMap(\.id.file) + tracks.flatMap { $0.takes.map(\.file) })
    }

    public subscript(_ id: TrackSource) -> AudioTrack? { tracks.first { $0.id == id } }

    public func isSplit(_ id: Int32) -> Bool { self[.voice(id)] != nil }

    /// Cambia el sonido original por su voz y su fondo, que siguen sonando igual que antes.
    public mutating func split(_ id: Int32) {
        guard let index = tracks.firstIndex(where: { $0.id == .original(id) }) else { return }
        var background = tracks[index].copy(as: .background(id))
        background.replaceTakesWithSilence()
        tracks.replaceSubrange(index...index, with: [tracks[index].copy(as: .voice(id)), background])
    }

    /// Pone o quita la pista de música de un sonido ya separado. Empieza con lo que se le hubiera hecho al fondo.
    public mutating func setMusic(_ exists: Bool, in id: Int32) {
        guard exists else { tracks.removeAll { $0.id == .music(id) }; return }
        guard self[.music(id)] == nil, let index = tracks.firstIndex(where: { $0.id == .background(id) }) else { return }
        tracks.insert(tracks[index].copy(as: .music(id)), at: index)
    }

    /// Vuelve al sonido original, sin nada de lo cambiado.
    public mutating func join(_ id: Int32) {
        guard let index = tracks.firstIndex(where: { $0.id == .voice(id) }) else { return }
        tracks[index] = AudioTrack(.original(id))
        tracks.removeAll { $0.id == .background(id) || $0.id == .music(id) }
    }

    public mutating func update(_ id: TrackSource, _ change: (inout AudioTrack) -> Void) {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        change(&tracks[index])
    }

    public var hasRemovedTracks: Bool { tracks.contains(where: \.isRemoved) }

    public mutating func restoreTracks() {
        for index in tracks.indices { tracks[index].isRemoved = false }
    }

    /// Las pistas que suenan. Si la voz y lo demás están igual, suena el original, que no ha perdido calidad.
    public func audible(solo: TrackSource? = nil) -> [AudioTrack] {
        if let solo, var track = self[solo], !track.isRemoved {
            track.isMuted = false
            return [track]
        }
        return tracks.compactMap { track in
            guard let original = original(track.id.number) else { return track }
            return track.id == .voice(track.id.number) ? original : nil
        }.filter { !$0.isMuted && !$0.isRemoved }
    }

    /// El sonido original, si todo lo que se separó de él está igual.
    private func original(_ id: Int32) -> AudioTrack? {
        let parts = tracks.filter { $0.id.number == id }
        guard isSplit(id), parts.allSatisfy(\.takes.isEmpty) else { return nil }
        let originals = parts.map { $0.copy(as: .original(id)) }
        return originals.allSatisfy { $0 == originals[0] } ? originals[0] : nil
    }
}

private extension [TimeRange] {
    /// Ordenados y unidos los que se tocan.
    func merged() -> [TimeRange] {
        sorted { $0.start < $1.start }.reduce(into: []) { result, range in
            if let last = result.last, range.start <= last.end {
                result[result.count - 1].end = Swift.max(last.end, range.end)
            } else {
                result.append(range)
            }
        }
    }
}

extension TimeRange {
    /// Lo que queda a cada lado de `other`.
    public func removing(_ other: TimeRange) -> [TimeRange] {
        guard overlaps(other) else { return [self] }
        return [TimeRange(start: start, end: other.start), TimeRange(start: other.end, end: end)].filter { $0.duration > 0 }
    }
}
