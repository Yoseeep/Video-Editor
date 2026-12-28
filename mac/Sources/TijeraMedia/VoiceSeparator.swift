import AudioToolbox
import AVFoundation
import TijeraCore

/// Separa el sonido en voz, música y ambiente, sin salir del Mac.
///
/// La voz la saca el aislador que trae macOS. La música y el ambiente salen del sonido original, repartido por un modelo que va en la app:
/// así suenan igual hable alguien o no.
public enum VoiceSeparator {
    private static let voiceRate = 48_000.0
    private static let chunk = 4_096
    /// La parte del trabajo que se lleva la voz, para el progreso.
    private static let voiceShare = 0.15

    /// Lo que hace falta mientras se separa. Al acabar queda, como mucho, tres cuartas partes.
    public static func estimatedBytes(duration: Double) -> Int {
        Int(duration) * TrackWriter.bitsPerChannel * 2 * 4 / 8
    }

    /// Escribe las pistas en `folder`, con los nombres de `TrackSource`, y dice cuáles hay: la música, solo si suena. No deja nada a medias.
    public static func separate(_ asset: AVAsset, trackID: CMPersistentTrackID, into folder: URL,
                                progress: @escaping @Sendable (Double) -> Void) async throws -> [TrackSource] {
        try await separate(asset, trackID: trackID, into: folder, sorter: { try SoundSorter() }, progress: progress)
    }

    static func separate(_ asset: AVAsset, trackID: CMPersistentTrackID, into folder: URL, sorter: @escaping @Sendable () throws -> any Sorter,
                         progress: @escaping @Sendable (Double) -> Void) async throws -> [TrackSource] {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first(where: { $0.trackID == trackID }) else { throw MediaError.noAudio }
        let duration = try await asset.load(.duration).seconds
        let source = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription?.mChannelsPerFrame ?? 2
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, free < estimatedBytes(duration: duration) {
            throw MediaError.diskFull
        }
        let channels = min(max(source, 1), 2)
        nonisolated(unsafe) let forVoice = try TrackReader(asset: asset, track: track, channels: channels, sampleRate: voiceRate)
        nonisolated(unsafe) let forRest = try TrackReader(asset: asset, track: track, channels: channels, sampleRate: SoundSplitter.sampleRate)
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Separar el sonido")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        return try await onOwnQueue("separacion") { isCancelled in
            let id = UUID().uuidString, sources = [TrackSource.voice(trackID), .music(trackID), .background(trackID)]
            // Con la música, el ambiente va sin ella; si no hay bastante para una pista, va todo junto.
            let drafts = (sources.map { $0.file! } + ["todo.m4a"]).map { folder.appending(path: "separando-\(id)-\($0)") }
            defer { drafts.forEach { try? FileManager.default.removeItem(at: $0) } }
            do {
                try isolateVoice(forVoice, duration: duration, to: drafts[0], isCancelled: isCancelled) { progress($0 * voiceShare) }
                let hasMusic = try split(forRest, duration: duration, music: drafts[1], background: drafts[2], everything: drafts[3], sorter: sorter(), isCancelled: isCancelled) {
                    progress(voiceShare + $0 * (1 - voiceShare))
                }
                let found = hasMusic ? Array(zip(sources, drafts)) : [(sources[0], drafts[0]), (sources[2], drafts[3])]
                for (source, draft) in found { _ = try FileManager.default.replaceItemAt(folder.appending(path: source.file!), withItemAt: draft) }
                if !hasMusic { try? FileManager.default.removeItem(at: folder.appending(path: TrackSource.music(trackID).file!)) }
                progress(1)
                return found.map(\.0)
            } catch let error where !(error is CancellationError || error is MediaError) {
                throw MediaError.separationFailed(error.localizedDescription)
            }
        }
    }

    private static func isolateVoice(_ input: TrackReader, duration: Double, to url: URL, isCancelled: () -> Bool, progress: (Double) -> Void) throws {
        let format = input.format, total = Int((duration * format.sampleRate).rounded())
        let engine = AVAudioEngine()
        let isolator = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        nonisolated(unsafe) let input = input
        let source = AVAudioSourceNode(format: format) { _, _, count, list in
            input.read(Int(count), into: UnsafeMutableAudioBufferListPointer(list))
            return noErr
        }
        engine.attach(source)
        engine.attach(isolator)
        engine.connect(source, to: isolator, format: format)
        engine.connect(isolator, to: engine.mainMixerNode, format: format)
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: AVAudioFrameCount(chunk))
        try set(kAUSoundIsolationParam_SoundToIsolate, AudioUnitParameterValue(kAUSoundIsolationSoundType_HighQualityVoice), on: isolator)
        try set(kAUSoundIsolationParam_WetDryMixPercent, 100, on: isolator)
        try engine.start()
        defer { engine.stop() }

        let file = try TrackWriter(url, format: format)
        guard let rendered = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(chunk)) else { throw MediaError.separationFailed("") }
        // El retardo depende del número de canales.
        var skipped = Int((isolator.auAudioUnit.latency * format.sampleRate).rounded()), done = 0
        while done < total {
            if isCancelled() { throw CancellationError() }
            let count = min(chunk, skipped > 0 ? skipped : total - done)
            guard try engine.renderOffline(AVAudioFrameCount(count), to: rendered) == .success, Int(rendered.frameLength) == count else {
                throw MediaError.separationFailed("")
            }
            if skipped > 0 { skipped -= count; continue }
            try file.write(rendered)
            done += count
            progress(Double(done) / Double(total))
        }
        try input.check()
        try file.close(expecting: total)
    }

    /// Dice si ha encontrado música.
    private static func split(_ input: TrackReader, duration: Double, music: URL, background: URL, everything: URL, sorter: any Sorter,
                              isCancelled: @escaping () -> Bool, progress: (Double) -> Void) throws -> Bool {
        let format = input.format, total = Int((duration * format.sampleRate).rounded())
        var splitter = SoundSplitter(channels: Int(format.channelCount), kinds: 2) { spectrum in
            try sorter.weigh(spectrum, isCancelled: isCancelled)
        }
        let files = [try TrackWriter(music, format: format), try TrackWriter(background, format: format), try TrackWriter(everything, format: format)]
        var loudness = Loudness(), done = 0
        func write(_ parts: [[[Float]]]) throws {
            let whole = zip(parts[0], parts[1]).map { zip($0, $1).map(+) }
            for (file, channels) in zip(files, parts + [whole]) { try file.write(channels) }
            loudness.add(parts[0])
        }
        while done < total {
            if isCancelled() { throw CancellationError() }
            let count = min(chunk, total - done)
            // Sin esto, lo que devuelve el modelo se acumularía hasta el final del vídeo.
            try autoreleasepool { try write(splitter.process(input.read(count))) }
            done += count
            progress(Double(done) / Double(total))
        }
        try autoreleasepool { try write(splitter.finish()) }
        try input.check()
        for file in files { try file.close(expecting: total) }
        return loudness.isHeard
    }

    private static func set(_ parameter: AudioUnitParameterID, _ value: AudioUnitParameterValue, on effect: AVAudioUnitEffect) throws {
        guard AudioUnitSetParameter(effect.audioUnit, parameter, kAudioUnitScope_Global, 0, value, 0) == noErr else {
            throw MediaError.separationFailed("")
        }
    }
}
