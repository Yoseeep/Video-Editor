import AudioToolbox
import AVFoundation
import TijeraCore

/// Separa el sonido en voz, música y ambiente, sin salir del Mac.
///
/// La voz la saca el aislador que trae macOS. La música y el ambiente salen del sonido original, repartido por un modelo que va en la app:
/// así suenan igual hable alguien o no.
public enum VoiceSeparator {
    private static let voiceRate = 48_000.0
    private static let bitsPerChannel = 96_000
    private static let chunk = 4_096
    /// La parte del trabajo que se lleva la voz, para el progreso.
    private static let voiceShare = 0.15

    /// Lo que ocuparán los tres archivos, como mucho.
    public static func estimatedBytes(duration: Double) -> Int {
        Int(duration) * bitsPerChannel * 2 * 3 / 8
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
            let drafts = sources.map { folder.appending(path: "separando-\(id)-\($0.file!)") }
            defer { drafts.forEach { try? FileManager.default.removeItem(at: $0) } }
            do {
                try isolateVoice(forVoice, duration: duration, to: drafts[0], isCancelled: isCancelled) { progress($0 * voiceShare) }
                let hasMusic = try split(forRest, duration: duration, music: drafts[1], background: drafts[2], sorter: sorter(), isCancelled: isCancelled) {
                    progress(voiceShare + $0 * (1 - voiceShare))
                }
                let found = zip(sources, drafts).filter { hasMusic || $0.0 != .music(trackID) }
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
    private static func split(_ input: TrackReader, duration: Double, music: URL, background: URL, sorter: any Sorter,
                              isCancelled: @escaping () -> Bool, progress: (Double) -> Void) throws -> Bool {
        let format = input.format, total = Int((duration * format.sampleRate).rounded())
        var splitter = SoundSplitter(channels: Int(format.channelCount), kinds: 2) { spectrum in
            try sorter.weigh(spectrum, isCancelled: isCancelled)
        }
        let files = [try TrackWriter(music, format: format), try TrackWriter(background, format: format)]
        var loudness = Loudness(), done = 0
        func write(_ parts: [[[Float]]]) throws {
            for (file, channels) in zip(files, parts) { try file.write(channels) }
            loudness.add(parts[0])
        }
        while done < total {
            if isCancelled() { throw CancellationError() }
            let count = min(chunk, total - done)
            try write(splitter.process(input.read(count)))
            done += count
            progress(Double(done) / Double(total))
        }
        try write(splitter.finish())
        try input.check()
        for file in files { try file.close(expecting: total) }
        return loudness.isHeard
    }

    private static func set(_ parameter: AudioUnitParameterID, _ value: AudioUnitParameterValue, on effect: AVAudioUnitEffect) throws {
        guard AudioUnitSetParameter(effect.audioUnit, parameter, kAudioUnitScope_Global, 0, value, 0) == noErr else {
            throw MediaError.separationFailed("")
        }
    }

    /// Si una pista suena de verdad: al menos un segundo en total por encima de un susurro.
    private struct Loudness {
        private static let block = 4_410
        private var pending: [Float] = [], loud = 0

        mutating func add(_ channels: [[Float]]) {
            pending += channels[0]
            while pending.count >= Self.block {
                let power = pending.prefix(Self.block).reduce(Float(0)) { $0 + $1 * $1 } / Float(Self.block)
                if power > 0.000_003 { loud += 1 } // -55 dB
                pending.removeFirst(Self.block)
            }
        }

        var isHeard: Bool { loud >= 10 }
    }

    /// Un archivo de sonido comprimido que se va escribiendo.
    private final class TrackWriter {
        private let url: URL, format: AVAudioFormat, file: AVAudioFile

        init(_ url: URL, format: AVAudioFormat) throws {
            (self.url, self.format) = (url, format)
            file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                                               AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: bitsPerChannel * Int(format.channelCount)])
        }

        func write(_ buffer: AVAudioPCMBuffer) throws { try file.write(from: buffer) }

        func write(_ channels: [[Float]]) throws {
            guard let count = channels.first?.count, count > 0 else { return }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { throw MediaError.separationFailed("") }
            buffer.frameLength = AVAudioFrameCount(count)
            for (channel, samples) in channels.enumerated() { buffer.floatChannelData![channel].update(from: samples, count: count) }
            try file.write(from: buffer)
        }

        /// Si el disco se llena al cerrar, macOS no avisa.
        func close(expecting total: Int) throws {
            file.close()
            guard let written = try? AVAudioFile(forReading: url).length, written >= total else { throw MediaError.diskFull }
        }
    }
}

/// Lee una pista seguida desde el principio del vídeo. Donde no hay sonido, da silencio.
private final class TrackReader {
    let format: AVAudioFormat
    private let reader: AVAssetReader
    private let output: AVAssetReaderAudioMixOutput
    private var buffer: AVAudioPCMBuffer?
    private var bufferStart = 0, position = 0
    private var isStarted = false

    init(asset: AVAsset, track: AVAssetTrack, channels: UInt32, sampleRate: Double) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels) else { throw MediaError.separationFailed("") }
        self.format = format
        reader = try AVAssetReader(asset: asset)
        output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: format.settings)
        reader.add(output)
    }

    deinit { reader.cancelReading() }

    func check() throws {
        if reader.status == .failed { throw MediaError.unreadable(reader.error?.localizedDescription ?? "") }
    }

    /// Un trozo, una lista por canal.
    func read(_ count: Int) -> [[Float]] {
        guard let chunk = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return [] }
        chunk.frameLength = AVAudioFrameCount(count)
        read(count, into: UnsafeMutableAudioBufferListPointer(chunk.mutableAudioBufferList))
        return (0..<Int(format.channelCount)).map { Array(UnsafeBufferPointer(start: chunk.floatChannelData![$0], count: count)) }
    }

    func read(_ count: Int, into list: UnsafeMutableAudioBufferListPointer) {
        for channel in list { memset(channel.mData, 0, Int(channel.mDataByteSize)) }
        var filled = 0
        while filled < count, let buffer = current() {
            // Antes de este trozo hay un hueco: se queda en silencio.
            if bufferStart > position {
                let gap = min(bufferStart - position, count - filled)
                filled += gap
                position += gap
                continue
            }
            let from = position - bufferStart, length = min(Int(buffer.frameLength) - from, count - filled)
            for (index, channel) in list.enumerated() {
                (channel.mData!.assumingMemoryBound(to: Float.self) + filled).update(from: buffer.floatChannelData![index] + from, count: length)
            }
            filled += length
            position += length
        }
        position += count - filled
    }

    /// El trozo que toca, o el siguiente si ya se ha pasado. `nil` al acabar.
    private func current() -> AVAudioPCMBuffer? {
        if !isStarted {
            isStarted = true
            guard reader.startReading() else { return nil }
        }
        while buffer == nil || bufferStart + Int(buffer!.frameLength) <= position {
            guard let sample = output.copyNextSampleBuffer() else { buffer = nil; return nil }
            let count = sample.numSamples
            guard count > 0, let next = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { continue }
            next.frameLength = AVAudioFrameCount(count)
            guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: next.mutableAudioBufferList) == noErr else { continue }
            buffer = next
            bufferStart = Int((sample.presentationTimeStamp.seconds * format.sampleRate).rounded())
        }
        return buffer
    }
}
