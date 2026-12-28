import AVFoundation
import Foundation

/// Sonidos de prueba y formas de medirlos.
enum Sounds {
    static let rate = 48_000.0

    static func say(_ text: String, voice: String = "Mónica") throws -> [Float] {
        let file = try FixtureMaker.folder().appending(path: "voz.wav")
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/say")
        process.arguments = ["-v", voice, "-o", file.path, "--data-format=LEF32@48000", text]
        try process.run()
        process.waitUntilExit()
        return try read(file)[0]
    }

    static func tone(_ frequency: Double, _ seconds: Double, amplitude: Float = 0.25) -> [Float] {
        (0..<Int(seconds * rate)).map { amplitude * Float(sin(2 * .pi * frequency * Double($0) / rate)) }
    }

    static func write(_ channels: [[Float]], to url: URL, rate: Double = rate, compressed: Bool = false) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels.count))!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(channels[0].count))!
        buffer.frameLength = buffer.frameCapacity
        for (index, samples) in channels.enumerated() { buffer.floatChannelData![index].update(from: samples, count: samples.count) }
        let settings = compressed ? [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels.count] : format.settings
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
        file.close()
    }

    static func read(_ url: URL) throws -> [[Float]] {
        let file = try AVAudioFile(forReading: url)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        return (0..<Int(buffer.format.channelCount)).map { Array(UnsafeBufferPointer(start: buffer.floatChannelData![$0], count: Int(buffer.frameLength))) }
    }

    /// Todo lo que suena en un vídeo, en mono y desde el segundo cero.
    nonisolated(nonsending) static func heard(in asset: AVAsset, mix: AVAudioMix? = nil) async throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: try await asset.loadTracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        output.audioMix = mix
        reader.add(output)
        // Leer bloquea el hilo: varias pruebas a la vez agotarían los de Swift y ninguna terminaría.
        nonisolated(unsafe) let (source, sounds) = (reader, output)
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue(label: "tijera.pruebas.sonido").async { done.resume(with: Result { try samples(source, sounds) }) }
        }
    }

    private static func samples(_ reader: AVAssetReader, _ output: AVAssetReaderOutput) throws -> [Float] {
        reader.startReading()
        var samples: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            let start = Int((sample.presentationTimeStamp.seconds * rate).rounded())
            if start > samples.count { samples += [Float](repeating: 0, count: start - samples.count) }
            try sample.withAudioBufferList { list, _ in samples += UnsafeBufferPointer<Float>(list[0]) }
        }
        return samples
    }

    static func level(_ samples: some Collection<Float>) -> Double {
        10 * log10(samples.reduce(0.0) { $0 + Double($1 * $1) } / Double(max(samples.count, 1)) + 1e-12)
    }

    static func level(_ samples: [Float], _ from: Double, _ to: Double) -> Double {
        level(samples[Int(from * rate)..<min(Int(to * rate), samples.count)])
    }

    /// Cuánto suena un tono entre dos instantes, en dB. Un tono de amplitud 0,25 da -12.
    static func tone(_ frequency: Double, in samples: [Float], _ from: Double, _ to: Double) -> Double {
        var real = 0.0, imaginary = 0.0
        let range = Int(from * rate)..<min(Int(to * rate), samples.count)
        for index in range {
            let angle = 2 * .pi * frequency * Double(index) / rate
            real += Double(samples[index]) * cos(angle)
            imaginary += Double(samples[index]) * sin(angle)
        }
        return 20 * log10(2 * (real * real + imaginary * imaginary).squareRoot() / Double(max(range.count, 1)) + 1e-9)
    }
}
