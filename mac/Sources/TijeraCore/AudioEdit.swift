import Foundation

/// De dónde sale el sonido de una pista. El número es la pista del vídeo.
public enum TrackSource: Codable, Hashable, Sendable {
    /// `background` es lo que no es ni la voz ni la música.
    case original(Int32), voice(Int32), music(Int32), background(Int32)
    /// Lo mismo, repartido con el modelo de música que se descarga aparte.
    case fineMusic(Int32), fineBackground(Int32)
    /// Una de las personas que hablan. Suena del mismo archivo que la voz.
    case speaker(Int32, Int)

    public var number: Int32 {
        switch self {
        case .original(let id), .voice(let id), .music(let id), .background(let id), .fineMusic(let id), .fineBackground(let id), .speaker(let id, _): id
        }
    }

    /// El archivo dentro de la carpeta del trabajo. El sonido original está en el propio vídeo.
    public var file: String? {
        switch self {
        case .original: nil
        case .voice(let id), .speaker(let id, _): "voz-\(id).m4a"
        case .music(let id): "musica-\(id).m4a"
        // Las primeras versiones lo llamaban «fondo-…», con restos de voz y la música dentro. Con otro nombre, esos trabajos se separan de nuevo al abrirlos.
        case .background(let id): "ambiente-\(id).m4a"
        case .fineMusic(let id): "musica-fina-\(id).m4a"
        case .fineBackground(let id): "ambiente-fino-\(id).m4a"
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
    /// El nombre que se le haya puesto.
    public var name: String?
    /// Los ratos en los que suena, si la pista es de una sola persona. Ordenados.
    public private(set) var limits: [TimeRange]?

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

    /// Dónde calla el sonido de la propia pista: lo borrado, lo que ocupan las tomas y, si es de una persona, cuando hablan las demás.
    public var silent: [TimeRange] { (erased + takes.map(\.range) + others).merged() }

    private var others: [TimeRange] {
        guard let limits else { return [] }
        return limits.reduce([TimeRange(start: 0, end: .infinity)]) { rest, limit in rest.flatMap { $0.removing(limit) } }
    }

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

    /// Lo que le toca a una persona. Donde suena la toma de otra, calla.
    fileprivate func part(as id: TrackSource, limits: [TimeRange], takes: [Take]) -> AudioTrack {
        var track = copy(as: id)
        track.limits = limits
        let covered = self.takes.filter { take in !takes.contains { $0.id == take.id } }.map(\.range)
        track.erased = limits.flatMap { limit in (erased + covered).compactMap { $0.clamped(to: limit) } }.merged()
        track.takes = takes
        return track
    }

    /// La pista de voz con lo editado en `parts`. El volumen es el de la primera que suena.
    fileprivate static func uniting(_ parts: [AudioTrack], as id: TrackSource) -> AudioTrack {
        let sounding = parts.filter { !$0.isMuted && !$0.isRemoved }
        var track = AudioTrack(id)
        track.volume = (sounding.first ?? parts[0]).volume
        track.isMuted = sounding.isEmpty && parts.contains(where: \.isMuted)
        track.isRemoved = sounding.isEmpty && !track.isMuted
        let quiet = sounding.isEmpty ? [] : parts.filter { $0.isMuted || $0.isRemoved }.flatMap { $0.limits ?? [] }
        let erased = parts.flatMap { part in
            let others = parts.filter { $0.id != part.id }.flatMap(\.takes)
            // Lo que calla para dejar sitio a la toma de otra persona no es un borrado.
            return part.erased.flatMap { range in (part.limits ?? [range]).compactMap { range.clamped(to: $0) } }
                .flatMap { range in others.reduce([range]) { rest, take in rest.flatMap { $0.removing(take.range) } } }
        }
        track.erased = (erased + quiet).merged()
        track.takes = (sounding.isEmpty ? parts : sounding).flatMap(\.takes).sorted { $0.range.start < $1.range.start }
            .reduce(into: []) { takes, take in takes = takes.flatMap { $0.removing(take.range) } + [take] }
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
        // Con la música mejorada se guarda también la de antes, para volver a ella sin repetir el trabajo.
        let earlier = tracks.filter { hasFineMusic($0.id.number) }.flatMap { [TrackSource.music($0.id.number), .background($0.id.number)] }
        return Set((tracks.map(\.id) + earlier).compactMap(\.file) + tracks.flatMap { $0.takes.map(\.file) })
    }

    public subscript(_ id: TrackSource) -> AudioTrack? { tracks.first { $0.id == id } }

    public func isSplit(_ id: Int32) -> Bool { tracks.contains { $0.id.number == id } && self[.original(id)] == nil }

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

    public func hasFineMusic(_ id: Int32) -> Bool { self[.fineBackground(id)] != nil }

    /// Cambia la música y el ambiente de un sonido ya separado por los mejorados, o al revés. Conservan lo que se les hubiera hecho.
    public mutating func setFineMusic(_ isFine: Bool, in id: Int32) {
        if isFine, isSplit(id), !hasFineMusic(id) { setMusic(true, in: id) }
        let changes: [TrackSource: TrackSource] = isFine
            ? [.music(id): .fineMusic(id), .background(id): .fineBackground(id)]
            : [.fineMusic(id): .music(id), .fineBackground(id): .background(id)]
        tracks = tracks.map { track in changes[track.id].map(track.copy) ?? track }
    }

    // MARK: Personas

    private func people(_ id: Int32) -> [AudioTrack] {
        tracks.filter { if case .speaker(id, _) = $0.id { true } else { false } }
    }

    public func isDivided(_ id: Int32) -> Bool { !people(id).isEmpty }

    /// Cambia la pista de voz por una para cada persona. Lo editado pasa a quien habla ahí.
    public mutating func divide(_ id: Int32, by turns: [SpeakerTurn]) {
        let speakers = Set(turns.map(\.speaker)).sorted()
        guard speakers.count > 1, let index = tracks.firstIndex(where: { $0.id == .voice(id) }) else { return }
        let voice = tracks[index]
        tracks.replaceSubrange(index...index, with: speakers.map { speaker in
            voice.part(as: .speaker(id, speaker), limits: turns.filter { $0.speaker == speaker }.map(\.range), takes: voice.takes.filter { speaker == self.speaker(of: $0, in: turns) })
        })
    }

    private func speaker(of take: Take, in turns: [SpeakerTurn]) -> Int? {
        turns.max { ($0.range.clamped(to: take.range)?.duration ?? 0) < ($1.range.clamped(to: take.range)?.duration ?? 0) }?.speaker
    }

    /// Vuelve a una sola pista de voz. Quien estaba callado sigue callado.
    public mutating func unite(_ id: Int32) {
        let parts = people(id)
        guard !parts.isEmpty, let index = tracks.firstIndex(where: { $0.id == parts[0].id }) else { return }
        tracks.removeAll { track in parts.contains { $0.id == track.id } }
        tracks.insert(.uniting(parts, as: .voice(id)), at: index)
    }

    /// Vuelve al sonido original, sin nada de lo cambiado.
    public mutating func join(_ id: Int32) {
        guard isSplit(id), let index = tracks.firstIndex(where: { $0.id.number == id }) else { return }
        tracks[index] = AudioTrack(.original(id))
        tracks.removeAll { $0.id.number == id && $0.id != .original(id) }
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
            return track.id == tracks.first { $0.id.number == track.id.number }?.id ? original : nil
        }.filter { !$0.isMuted && !$0.isRemoved }
    }

    /// El sonido original, si todo lo que se separó de él está igual.
    private func original(_ id: Int32) -> AudioTrack? {
        var parts = tracks.filter { $0.id.number == id }
        guard isSplit(id), parts.allSatisfy(\.takes.isEmpty) else { return nil }
        let people = people(id)
        if let first = people.first {
            guard people.allSatisfy({ ($0.volume, $0.isMuted, $0.isRemoved) == (first.volume, first.isMuted, first.isRemoved) }) else { return nil }
            parts = parts.filter { $0.limits == nil } + [.uniting(people, as: .voice(id))]
        }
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
