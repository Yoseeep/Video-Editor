import AVFoundation

/// Si una pista suena de verdad: al menos un segundo en total por encima de un susurro.
struct Loudness {
    private static let block = 4_410
    private var pending: [[Float]] = [], loud = 0

    /// Cuenta el canal que más suena: la música puede ir solo por un lado.
    mutating func add(_ channels: [[Float]]) {
        if pending.isEmpty { pending = channels.map { _ in [] } }
        for index in channels.indices { pending[index] += channels[index] }
        while pending[0].count >= Self.block {
            let power = pending.map { $0.prefix(Self.block).reduce(Float(0)) { $0 + $1 * $1 } / Float(Self.block) }.max()!
            if power > 0.000_003 { loud += 1 } // -55 dB
            for index in pending.indices { pending[index].removeFirst(Self.block) }
        }
    }

    var isHeard: Bool { loud >= 10 }
}

/// Un archivo de sonido comprimido que se va escribiendo.
final class TrackWriter {
    static let bitsPerChannel = 96_000

    private let url: URL, format: AVAudioFormat, file: AVAudioFile

    init(_ url: URL, format: AVAudioFormat) throws {
        (self.url, self.format) = (url, format)
        file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: format.sampleRate,
                                                           AVNumberOfChannelsKey: format.channelCount, AVEncoderBitRateKey: Self.bitsPerChannel * Int(format.channelCount)])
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

/// Lee una pista seguida desde el principio del vídeo. Donde no hay sonido, da silencio.
final class TrackReader {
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
