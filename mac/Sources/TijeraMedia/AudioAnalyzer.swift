import Accelerate
import AVFoundation
import TijeraCore

public enum AudioAnalyzer {
    private static let sampleRate = 48_000.0

    /// Mide el volumen de las pistas que suenan, mezcladas, o solo el de `trackID`. Devuelve `nil` si el vídeo no tiene audio.
    public static func envelope(of asset: AVAsset, trackID: CMPersistentTrackID? = nil, window: Double = 0.01,
                                progress: @escaping @Sendable (Double) -> Void) async throws -> LevelEnvelope? {
        let tracks = try await TrackSelection.tracks(of: asset, .audio).filter { trackID == nil || $0.trackID == trackID }
        guard !tracks.isEmpty else { return nil }
        let duration = try await asset.load(.duration).seconds

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        nonisolated(unsafe) let (source, samples) = (reader, output)
        let energy = try await onOwnQueue("analisis") { isCancelled in
            try read(samples, from: source, duration: duration, window: window, isCancelled: isCancelled, progress: progress)
        }

        let windowSamples = Float((window * sampleRate).rounded())
        return LevelEnvelope(windowDuration: window, levels: energy.map { sum in
            max(10 * log10(sum / windowSamples + 1e-12), LevelEnvelope.minimumLevel)
        })
    }

    /// Energía acumulada en cada ventana. Las que nadie rellena se quedan a cero: son huecos sin sonido.
    private static func read(_ output: AVAssetReaderOutput, from reader: AVAssetReader, duration: Double, window: Double,
                             isCancelled: () -> Bool, progress: (Double) -> Void) throws -> [Float] {
        guard reader.startReading() else { throw unreadable(reader) }
        defer { reader.cancelReading() }
        let windowSamples = Int((window * sampleRate).rounded())
        var energy = [Float](repeating: 0, count: Int((duration / window).rounded(.up)))
        while let sample = output.copyNextSampleBuffer() {
            if isCancelled() { throw CancellationError() }
            let time = sample.presentationTimeStamp.seconds
            let first = Int((time * sampleRate).rounded())
            try sample.withAudioBufferList { buffers, _ in
                add(UnsafeBufferPointer<Float>(buffers[0]), startingAt: first, to: &energy, windowSamples: windowSamples)
            }
            progress(min(time / max(duration, window), 1))
        }
        if isCancelled() { throw CancellationError() }
        guard reader.status == .completed else { throw unreadable(reader) }
        progress(1)
        return energy
    }

    private static func add(_ samples: UnsafeBufferPointer<Float>, startingAt first: Int,
                            to energy: inout [Float], windowSamples: Int) {
        guard let base = samples.baseAddress else { return }
        var index = max(0, -first)
        while index < samples.count {
            let position = first + index
            let target = position / windowSamples
            guard target < energy.count else { return }
            let count = min(windowSamples - position % windowSamples, samples.count - index)
            var sum: Float = 0
            vDSP_svesq(base + index, 1, &sum, vDSP_Length(count))
            energy[target] += sum
            index += count
        }
    }

    private static func unreadable(_ reader: AVAssetReader) -> MediaError {
        .unreadable(reader.error?.localizedDescription ?? "")
    }
}
