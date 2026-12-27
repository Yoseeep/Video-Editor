import AudioToolbox
import AVFoundation
import TijeraCore

/// Separa la voz de lo demás con el aislador que trae macOS, sin salir del Mac.
///
/// El fondo es lo que queda al restar la voz al sonido original, sin el resto de voz que se cuela en él.
public enum VoiceSeparator {
    private static let sampleRate = 48_000.0
    private static let bitsPerChannel = 96_000
    private static let chunk = 4096

    /// Lo que ocuparán los dos archivos, como mucho.
    public static func estimatedBytes(duration: Double) -> Int {
        Int(duration) * bitsPerChannel * 2 * 2 / 8
    }

    /// Escribe la voz y el fondo de una pista en `folder`, con los nombres de `TrackSource`. No deja nada a medias.
    public static func separate(_ asset: AVAsset, trackID: CMPersistentTrackID, into folder: URL,
                                progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let track = try await asset.loadTracks(withMediaType: .audio).first(where: { $0.trackID == trackID }) else { throw MediaError.noAudio }
        let duration = try await asset.load(.duration).seconds
        let source = try await track.load(.formatDescriptions).first?.audioStreamBasicDescription?.mChannelsPerFrame ?? 2
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let free = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity, free < estimatedBytes(duration: duration) {
            throw MediaError.diskFull
        }
        nonisolated(unsafe) let input = try TrackReader(asset: asset, track: track, channels: min(max(source, 1), 2), sampleRate: sampleRate)
        let total = AVAudioFramePosition((duration * sampleRate).rounded())
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Separar la voz")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        try await onOwnQueue("separacion") { isCancelled in
            let id = UUID().uuidString
            let names = [TrackSource.voice(trackID), .background(trackID)].map(\.file!)
            let drafts = names.map { folder.appending(path: "separando-\(id)-\($0)") }
            defer { drafts.forEach { try? FileManager.default.removeItem(at: $0) } }
            do {
                try separate(input, total: total, voice: drafts[0], background: drafts[1], isCancelled: isCancelled, progress: progress)
                for (draft, name) in zip(drafts, names) { _ = try FileManager.default.replaceItemAt(folder.appending(path: name), withItemAt: draft) }
            } catch let error where !(error is CancellationError || error is MediaError) {
                throw MediaError.separationFailed(error.localizedDescription)
            }
            progress(1)
        }
    }

    private static func separate(_ input: TrackReader, total: AVAudioFramePosition, voice: URL, background: URL,
                                 isCancelled: () -> Bool, progress: (Double) -> Void) throws {
        let format = input.format
        let engine = AVAudioEngine()
        let isolator = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
            componentType: kAudioUnitType_Effect, componentSubType: kAudioUnitSubType_AUSoundIsolation,
            componentManufacturer: kAudioUnitManufacturer_Apple, componentFlags: 0, componentFlagsMask: 0))
        // Lo que ya ha entrado en el aislador y aún no ha salido, para poder restarlo a su tiempo.
        nonisolated(unsafe) let dry = Queue(channels: Int(format.channelCount))
        nonisolated(unsafe) let input = input
        let source = AVAudioSourceNode(format: format) { _, _, count, list in
            input.read(Int(count), into: UnsafeMutableAudioBufferListPointer(list), copying: dry)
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

        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                       AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: bitsPerChannel * Int(format.channelCount)]
        let voiceFile = try AVAudioFile(forWriting: voice, settings: settings)
        let backgroundFile = try AVAudioFile(forWriting: background, settings: settings)
        guard let rendered = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: AVAudioFrameCount(chunk)),
              let rest = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(2 * chunk)) else { throw MediaError.separationFailed("") }
        // El retardo depende del número de canales.
        var skipped = Int((isolator.auAudioUnit.latency * format.sampleRate).rounded())
        var done: AVAudioFramePosition = 0
        let channels = Int(format.channelCount)
        var cleaner = BackgroundCleaner(channels: channels, sampleRate: format.sampleRate)
        func write(_ clean: [[Float]]) throws {
            guard !clean[0].isEmpty else { return }
            rest.frameLength = AVAudioFrameCount(clean[0].count)
            for (channel, samples) in clean.enumerated() { rest.floatChannelData![channel].update(from: samples, count: samples.count) }
            try backgroundFile.write(from: rest)
        }
        while done < total {
            if isCancelled() { throw CancellationError() }
            let count = skipped > 0 ? min(chunk, skipped) : Int(min(AVAudioFramePosition(chunk), total - done))
            guard try engine.renderOffline(AVAudioFrameCount(count), to: rendered) == .success, Int(rendered.frameLength) == count else {
                throw MediaError.separationFailed("")
            }
            if skipped > 0 { skipped -= count; continue }
            try voiceFile.write(from: rendered)
            let voices = (0..<channels).map { Array(UnsafeBufferPointer(start: rendered.floatChannelData![$0], count: count)) }
            try write(cleaner.process(voice: voices, background: voices.enumerated().map { channel, voice in
                zip(dry.first(count, channel: channel), voice).map { $0 - $1 }
            }))
            dry.drop(count)
            done += AVAudioFramePosition(count)
            progress(Double(done) / Double(total))
        }
        try write(cleaner.finish())
        try input.check()
        voiceFile.close()
        backgroundFile.close()
        // Si el disco se llena al cerrar, macOS no avisa.
        for file in [voice, background] {
            guard let written = try? AVAudioFile(forReading: file).length, written >= total else { throw MediaError.diskFull }
        }
    }

    private static func set(_ parameter: AudioUnitParameterID, _ value: AudioUnitParameterValue, on effect: AVAudioUnitEffect) throws {
        guard AudioUnitSetParameter(effect.audioUnit, parameter, kAudioUnitScope_Global, 0, value, 0) == noErr else {
            throw MediaError.separationFailed("")
        }
    }
}

/// Muestras en espera, una lista por canal.
private final class Queue {
    private var samples: [[Float]]
    private var start = 0

    init(channels: Int) { samples = Array(repeating: [], count: channels) }

    func append(_ new: UnsafeBufferPointer<Float>, channel: Int) { samples[channel] += new }
    func first(_ count: Int, channel: Int) -> ArraySlice<Float> { samples[channel][start..<start + count] }
    func drop(_ count: Int) {
        start += count
        // Se limpia de vez en cuando: hacerlo en cada trozo movería la memoria sin parar.
        guard start > 100_000 else { return }
        for channel in samples.indices { samples[channel].removeFirst(start) }
        start = 0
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

    func read(_ count: Int, into list: UnsafeMutableAudioBufferListPointer, copying queue: Queue) {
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
        for (index, channel) in list.enumerated() {
            queue.append(UnsafeBufferPointer(start: channel.mData!.assumingMemoryBound(to: Float.self), count: count), channel: index)
        }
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
