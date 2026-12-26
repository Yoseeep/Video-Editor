import AVFoundation
import CryptoKit
import Foundation
import TijeraCore

/// Los codificadores del Mac no dan abasto si todas las pruebas crean su vídeo a la vez, y macOS acaba cancelándolos.
private actor Turns {
    private var free = 4
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func take() async {
        if free > 0 { free -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
    }

    func give() {
        if waiting.isEmpty { free += 1 } else { waiting.removeFirst().resume() }
    }
}

/// Genera vídeos con sonido y silencio en posiciones conocidas, con precisión de 0,1 s.
struct FixtureMaker {
    static let sampleRate = 48_000
    private static let step = 0.1
    private static let turns = Turns()

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "tijera-media-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// `silences: nil` crea un vídeo sin pista de audio. La imagen es oscura, y clara a partir de `whiteFrom`. Con `whiteTop`, la mitad de arriba es siempre clara. `secondTrack` añade otra pista con sus propios silencios.
    static func video(duration: Double, silences: [TimeRange]? = [], secondTrack: [TimeRange]? = nil,
                      size: CGSize = CGSize(width: 160, height: 90), fps: Int = 10, audioOffset: Double = 0,
                      transform: CGAffineTransform = .identity, codec: AVVideoCodecType = .h264,
                      beepAndFlashEvery interval: Int? = nil, secondTrackEnabled: Bool = true, hdr: Bool = false, whiteFrom: Double = .infinity, whiteTop: Bool = false) async throws -> URL {
        await turns.take()
        do {
            let url = try await write(duration: duration, silences: silences, secondTrack: secondTrack, size: size, fps: fps, audioOffset: audioOffset,
                                      transform: transform, codec: codec, beepAndFlashEvery: interval, secondTrackEnabled: secondTrackEnabled, hdr: hdr, whiteFrom: whiteFrom, whiteTop: whiteTop)
            await turns.give()
            return url
        } catch {
            await turns.give()
            throw error
        }
    }

    private static func write(duration: Double, silences: [TimeRange]?, secondTrack: [TimeRange]?, size: CGSize, fps: Int, audioOffset: Double,
                              transform: CGAffineTransform, codec: AVVideoCodecType, beepAndFlashEvery interval: Int?,
                              secondTrackEnabled: Bool, hdr: Bool, whiteFrom: Double, whiteTop: Bool) async throws -> URL {
        let url = try folder().appending(path: "video.mov")
        nonisolated(unsafe) let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : codec, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height]
        if hdr {
            settings[AVVideoColorPropertiesKey] = [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020,
            ]
            settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel"]
        }
        nonisolated(unsafe) let video = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        video.transform = transform
        nonisolated(unsafe) let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: size.width, kCVPixelBufferHeightKey as String: size.height,
        ])
        writer.add(video)
        let audio = [silences, secondTrack].compactMap { $0 }.map { silences in
            (input: AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: 1,
                AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]), silences: silences)
        }
        if secondTrack != nil { audio.last?.input.marksOutputTrackAsEnabled = secondTrackEnabled }
        audio.forEach { writer.add($0.input) }
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)

        nonisolated(unsafe) let black = try pixels(size, 40, top: whiteTop ? 235 : 40), white = try pixels(size, 235)
        nonisolated(unsafe) let tone = try chunk(frequency: 440, amplitude: 0.25), beep = try chunk(frequency: 1_000, amplitude: 0.8)
        nonisolated(unsafe) let quiet = try chunk(frequency: 440, amplitude: 0)
        let steps = Int((duration / step).rounded()), framesPerStep = max(1, fps / 10)
        let flashes = { @Sendable (index: Int) in interval.map { index % ($0 * 10) == 0 && index > 0 } ?? false }

        // Cada pista se escribe por su cuenta: si una esperase a la otra, un audio tardío bloquearía el vídeo.
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for index in 0..<steps {
                    for frame in 0..<framesPerStep {
                        try await ready(video, writer)
                        adaptor.append(flashes(index) || Double(index) * step >= whiteFrom - 0.01 ? white : black, withPresentationTime: CMTime(value: CMTimeValue(index * framesPerStep + frame), timescale: CMTimeScale(framesPerStep * 10)))
                    }
                }
                video.markAsFinished()
            }
            for track in audio {
                nonisolated(unsafe) let input = track.input
                let silences = track.silences
                group.addTask {
                    for index in 0..<steps {
                        let time = Double(index) * step + step / 2
                        guard time >= audioOffset else { continue }
                        let silent = silences.contains { $0.start < time && time < $0.end }
                        let source = flashes(index) ? beep : (silent || interval != nil ? quiet : tone)
                        try await ready(input, writer)
                        input.append(try sample(source, at: index))
                    }
                    input.markAsFinished()
                }
            }
            try await group.waitForAll()
        }
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(steps), timescale: 10))
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }

    static func hash(_ url: URL) throws -> SHA256.Digest {
        SHA256.hash(data: try Data(contentsOf: url))
    }

    private static func ready(_ input: AVAssetWriterInput, _ writer: AVAssetWriter) async throws {
        while !input.isReadyForMoreMediaData {
            if let error = writer.error { throw error }
            try await Task.sleep(for: .milliseconds(1))
        }
    }

    private static func pixels(_ size: CGSize, _ value: Int32, top: Int32? = nil) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        CVPixelBufferLockBaseAddress(buffer!, [])
        memset(CVPixelBufferGetBaseAddress(buffer!)!, value, CVPixelBufferGetDataSize(buffer!))
        if let top { memset(CVPixelBufferGetBaseAddress(buffer!)!, top, CVPixelBufferGetBytesPerRow(buffer!) * (Int(size.height) / 2)) }
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        return buffer!
    }

    private static func chunk(frequency: Double, amplitude: Double) throws -> CMBlockBuffer {
        let count = sampleRate / 10
        let samples = (0..<count).map { Int16(amplitude * 32_767 * sin(2 * .pi * frequency * Double($0) / Double(sampleRate))) }
        var block: CMBlockBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil,
                                           customBlockSource: nil, offsetToData: 0, dataLength: count * 2,
                                           flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: samples, blockBuffer: block!, offsetIntoDestination: 0, dataLength: count * 2)
        return block!
    }

    private static func sample(_ block: CMBlockBuffer, at index: Int) throws -> CMSampleBuffer {
        let count = sampleRate / 10
        var description = AudioStreamBasicDescription(
            mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &description, layoutSize: 0, layout: nil,
                                       magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        var buffer: CMSampleBuffer?
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: nil, dataBuffer: block, formatDescription: format!, sampleCount: count,
            presentationTimeStamp: CMTime(value: CMTimeValue(index * count), timescale: CMTimeScale(sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &buffer)
        return buffer!
    }
}
