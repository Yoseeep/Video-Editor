import AVFoundation
import Foundation
import Testing
import TijeraCore
@testable import TijeraMedia

private func r(_ a: Double, _ b: Double) -> TimeRange { TimeRange(start: a, end: b) }

private func export(_ url: URL, cuts: [TimeRange], to output: URL? = nil) async throws -> AVURLAsset {
    let asset = AVURLAsset(url: url)
    let duration = try await asset.load(.duration).seconds
    let target = try output ?? FixtureMaker.folder().appending(path: "salida.mp4")
    try await Exporter.export(asset, source: url, map: CutMap(duration: duration, cuts: cuts), to: target) { _ in }
    return AVURLAsset(url: target)
}

private func videoTrack(_ asset: AVAsset) async throws -> AVAssetTrack {
    try #require(try await asset.loadTracks(withMediaType: .video).first)
}

private func codec(_ asset: AVAsset) async throws -> FourCharCode {
    CMFormatDescriptionGetMediaSubType(try #require(try await videoTrack(asset).load(.formatDescriptions).first))
}

/// Instantes en los que aparece cada destello y cada pitido.
private func flashesAndBeeps(_ asset: AVAsset) async throws -> (flashes: [Double], beeps: [Double]) {
    let reader = try AVAssetReader(asset: asset)
    let video = AVAssetReaderTrackOutput(track: try await videoTrack(asset), outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
    let audio = AVAssetReaderAudioMixOutput(audioTracks: try await asset.loadTracks(withMediaType: .audio), audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
    reader.add(video)
    reader.add(audio)
    reader.startReading()
    var flashes: [Double] = [], beeps: [Double] = [], wasBright = false, lastBeep = -1.0
    var videoDone = false, audioDone = false
    while !videoDone || !audioDone {
        if !videoDone {
            if let sample = video.copyNextSampleBuffer(), let image = CMSampleBufferGetImageBuffer(sample) {
                CVPixelBufferLockBaseAddress(image, .readOnly)
                let bytes = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
                let bright = bytes[CVPixelBufferGetBytesPerRow(image) * (CVPixelBufferGetHeight(image) / 2) + 80] > 140
                CVPixelBufferUnlockBaseAddress(image, .readOnly)
                if bright && !wasBright { flashes.append(sample.presentationTimeStamp.seconds) }
                wasBright = bright
            } else { videoDone = true }
        }
        if !audioDone {
            if let sample = audio.copyNextSampleBuffer() {
                let start = sample.presentationTimeStamp.seconds
                try sample.withAudioBufferList { list, _ in
                    let data = UnsafeBufferPointer<Float>(list[0])
                    var index = 0
                    while index < data.count {
                        if abs(data[index]) > 0.3 {
                            let time = start + Double(index) / 48_000
                            if time - lastBeep > 1 { beeps.append(time) }
                            lastBeep = time
                        }
                        index += 8
                    }
                }
            } else { audioDone = true }
        }
    }
    return (flashes, beeps)
}

@Suite(.timeLimit(.minutes(4))) struct ExporterTests {
    @Test func noCutsKeepsDuration() async throws {
        let result = try await export(FixtureMaker.video(duration: 5), cuts: [])
        #expect(abs(try await result.load(.duration).seconds - 5) < 0.1)
    }

    @Test func removesOnlyRequestedRanges() async throws {
        let result = try await export(FixtureMaker.video(duration: 10), cuts: [r(2, 3), r(5, 7)])
        #expect(abs(try await result.load(.duration).seconds - 7) < 0.1)
    }

    @Test func staysInSyncAfterManyCuts() async throws {
        let url = try await FixtureMaker.video(duration: 1_800, beepAndFlashEvery: 10)
        let cuts = (0..<100).map { r(Double($0) * 10 + 3, Double($0) * 10 + 5.03) }
        let start = ContinuousClock.now
        let result = try await export(url, cuts: cuts)
        print("MEDIDA exportar 30 min con 100 cortes: \(ContinuousClock.now - start)")
        #expect(abs(try await result.load(.duration).seconds - (1_800 - 203)) < 0.2)
        let (flashes, beeps) = try await flashesAndBeeps(result)
        #expect(flashes.count == 179 && beeps.count == 179, "\(flashes.count) \(beeps.count)")
        let drift = zip(flashes, beeps).map { abs($0 - $1) }
        print("MEDIDA desfase máximo: \(drift.max() ?? -1), final: \(drift.last ?? -1)")
        #expect((drift.max() ?? 1) <= 0.1)
        #expect(abs((beeps.last ?? 0) - (1_790 - 203)) <= 0.05)
    }

    @Test func keepsPortraitOrientation() async throws {
        let turn = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 90, ty: 0)
        let url = try await FixtureMaker.video(duration: 3, transform: turn)
        let result = try await videoTrack(export(url, cuts: [r(1, 2)]))
        let (size, transform) = try await result.load(.naturalSize, .preferredTransform)
        let shown = CGRect(origin: .zero, size: size).applying(transform)
        #expect(abs(shown.width) == 90 && abs(shown.height) == 160)
    }

    @Test func keepsResolutionAndFrameRate() async throws {
        let url = try await FixtureMaker.video(duration: 4, size: CGSize(width: 1_280, height: 720), fps: 30)
        let (size, rate) = try await videoTrack(export(url, cuts: [r(1, 2)])).load(.naturalSize, .nominalFrameRate)
        #expect(size == CGSize(width: 1_280, height: 720))
        #expect(abs(rate - 30) < 1, "\(rate)")
    }

    @Test func hevcStaysHevcAndH264StaysH264() async throws {
        let size = CGSize(width: 640, height: 360)
        #expect(try await codec(export(FixtureMaker.video(duration: 2, size: size), cuts: [])) == kCMVideoCodecType_H264)
        #expect(try await codec(export(FixtureMaker.video(duration: 2, size: size, codec: .hevc), cuts: [])) == kCMVideoCodecType_HEVC)
    }

    @Test func fadesEveryJoin() async throws {
        let asset = AVURLAsset(url: try await FixtureMaker.video(duration: 10))
        let edited = try await CompositionBuilder.build(from: asset, map: CutMap(duration: 10, cuts: [r(2, 3), r(5, 7)]))
        let parameters = try #require(edited.audioMix.inputParameters.first)
        for join in [2.0, 4.0] {
            for (time, first, last) in [(join - 0.002, Float(1), Float(0)), (join + 0.002, 0, 1)] {
                var from: Float = -1, to: Float = -1, range = CMTimeRange()
                #expect(parameters.getVolumeRamp(for: CMTime(seconds: time, preferredTimescale: 90_000), startVolume: &from, endVolume: &to, timeRange: &range))
                #expect(from == first && to == last)
                #expect(abs(range.duration.seconds - 0.005) < 0.0005)
            }
        }
    }

    @Test func tinyKeptPieceDoesNotBreakFades() async throws {
        let result = try await export(FixtureMaker.video(duration: 5), cuts: [r(1, 2), r(2.004, 3)])
        #expect(abs(try await result.load(.duration).seconds - 3) < 0.15)
    }

    @Test func refusesToOverwriteSource() async throws {
        let url = try await FixtureMaker.video(duration: 1)
        let link = try FixtureMaker.folder().appending(path: "enlace.mov")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        for target in [url, link] {
            await #expect(throws: MediaError.wouldOverwriteSource) { try await export(url, cuts: [], to: target) }
        }
    }

    @Test func nothingLeftThrows() async throws {
        let url = try await FixtureMaker.video(duration: 2)
        await #expect(throws: MediaError.nothingLeft) { try await export(url, cuts: [r(0, 2)]) }
    }

    @Test func failedWriteLeavesNoFile() async throws {
        let url = try await FixtureMaker.video(duration: 1), folder = try FixtureMaker.folder()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        await #expect(throws: MediaError.cannotWrite) { try await export(url, cuts: [], to: folder.appending(path: "a.mp4")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func replacesAnExistingFile() async throws {
        let url = try await FixtureMaker.video(duration: 2), target = try FixtureMaker.folder().appending(path: "a.mp4")
        try Data("viejo".utf8).write(to: target)
        let result = try await export(url, cuts: [], to: target)
        #expect(abs(try await result.load(.duration).seconds - 2) < 0.1)
    }

    @Test func cancelLeavesNoFile() async throws {
        let url = try await FixtureMaker.video(duration: 600), folder = try FixtureMaker.folder()
        let task = Task { _ = try await export(url, cuts: [r(1, 2)], to: folder.appending(path: "a.mp4")) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }

    @Test func sourceBytesUnchanged() async throws {
        let url = try await FixtureMaker.video(duration: 3), before = try FixtureMaker.hash(url)
        _ = try await export(url, cuts: [r(1, 2)])
        #expect(try FixtureMaker.hash(url) == before)
    }

    @Test func lateAudioStaysInPlace() async throws {
        // El sonido empieza en 2 y calla en 5–6; al quitar 3–4, debe sonar de 2 a 4 y callar de 4 a 5.
        let url = try await FixtureMaker.video(duration: 8, silences: [r(5, 6)], audioOffset: 2)
        let envelope = try #require(try await AudioAnalyzer.envelope(of: export(url, cuts: [r(3, 4)])) { _ in })
        var settings = SilenceSettings(thresholdDB: -40)
        settings.margin = 0
        let silences = SilenceDetector.detect(in: envelope, settings: settings)
        #expect(silences.count == 2)
        #expect(abs((silences.first?.end ?? 0) - 2) < 0.08, "\(silences)")
        #expect(abs((silences.last?.start ?? 0) - 4) < 0.08 && abs((silences.last?.end ?? 0) - 5) < 0.08, "\(silences)")
    }

    @Test func disabledTracksStaySilent() async throws {
        // Los iPhone guardan una versión alternativa del sonido en una pista desactivada.
        let url = try await FixtureMaker.video(duration: 4, silences: [r(1, 3)], secondTrack: [], secondTrackEnabled: false)
        let asset = AVURLAsset(url: url)
        let envelope = try #require(try await AudioAnalyzer.envelope(of: asset) { _ in })
        #expect(SilenceDetector.detect(in: envelope, settings: .init(thresholdDB: -40)).count == 1)
        let edited = try await CompositionBuilder.build(from: asset, map: CutMap(duration: 4, cuts: []))
        #expect(try await edited.composition.loadTracks(withMediaType: .audio).count == 1)
    }

    @Test func onlyOneOfEachAlternativeIsUsed() {
        #expect(TrackSelection.choose([(1, true), (2, true), (3, true)], groups: [[1, 2]]) == [1, 3])
        #expect(TrackSelection.choose([(1, false), (2, true)], groups: [[1, 2]]) == [2])
        #expect(TrackSelection.choose([(1, true), (2, true)], groups: []) == [1, 2])
        #expect(TrackSelection.choose([(1, false), (2, false)], groups: []) == [1])
    }
}

@Suite struct BurnInTests {
    private let text = "Hoy vamos a ver cómo cortar los silencios"

    /// Exporta 10 s sin el tramo 4–6, con un subtítulo de 3 a 5 s en el resultado.
    private func export(_ source: URL, burnsIn: Bool = true, writesFile: Bool = false, to output: URL? = nil, replaces: Bool = false) async throws -> URL {
        let target = try output ?? FixtureMaker.folder().appending(path: "salida.mp4")
        let captions = CaptionOutput(captions: [ShownCaption(id: UUID(), text: text, range: r(3, 5))], style: CaptionStyle(), burnsIn: burnsIn, writesFile: writesFile)
        try await Exporter.export(AVURLAsset(url: source), source: source, map: CutMap(duration: 10, cuts: [r(4, 6)]), to: target,
                                  captions: captions, replacesCaptionFile: replaces) { _ in }
        return target
    }

    /// Cuántos píxeles muy claros hay en la mitad de arriba y en la de abajo de la imagen que se ve.
    private func bright(_ url: URL, at time: Double) async throws -> (top: Int, bottom: Int) {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let image = try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
        var data = [UInt8](repeating: 0, count: image.width * image.height)
        let context = try #require(CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let half = data.count / 2
        return (data[..<half].count { $0 > 110 }, data[half...].count { $0 > 110 })
    }

    private let size = CGSize(width: 640, height: 360)

    @Test func burnedTextAppearsOnTime() async throws {
        let output = try await export(try await FixtureMaker.video(duration: 10, size: size))
        #expect(try await bright(output, at: 2.85).bottom == 0)
        #expect(try await bright(output, at: 3.05).bottom > 100)
        #expect(try await bright(output, at: 4.85).bottom > 100)
        #expect(try await bright(output, at: 4.85).top == 0)
        #expect(try await bright(output, at: 5.15).bottom == 0)
        let asset = AVURLAsset(url: output)
        #expect(abs(try await asset.load(.duration).seconds - 8) < 0.11)
        let track = try await videoTrack(asset)
        #expect(try await track.load(.naturalSize) == size)
        #expect(abs(try await track.load(.nominalFrameRate) - 10) < 0.2)
        #expect(try await !asset.loadTracks(withMediaType: .audio).isEmpty)
    }

    /// El original se aclara a los 7 s: con el corte 4–6, a los 5 s del resultado.
    @Test func adaptiveTextFollowsTheVideoBehindIt() async throws {
        let source = try await FixtureMaker.video(duration: 10, size: size, whiteFrom: 7), output = try FixtureMaker.folder().appending(path: "salida.mp4")
        var style = CaptionStyle(hasBackground: false)
        style.adaptsColor = true
        let captions = [ShownCaption(id: UUID(), text: text, range: r(1, 3)), ShownCaption(id: UUID(), text: text, range: r(5.5, 7.5))]
        try await Exporter.export(AVURLAsset(url: source), source: source, map: CutMap(duration: 10, cuts: [r(4, 6)]), to: output,
                                  captions: CaptionOutput(captions: captions, style: style, burnsIn: true, writesFile: false)) { _ in }
        let half = Int(size.width * size.height) / 2
        #expect(try await bright(output, at: 2).bottom > 100)
        // Letra oscura sobre claro: una parte de la mitad de abajo deja de ser clara.
        let dark = half - (try await bright(output, at: 6.5).bottom)
        #expect(dark > 100 && dark < half / 4)
        #expect(try await bright(output, at: 5.2).bottom == half)
    }

    /// Lo normal es que la vista previa ya lo haya mirado todo: la exportación no debe quedarse esperando.
    @Test(.timeLimit(.minutes(1))) func exportsWhenEverythingIsAlreadySeen() async throws {
        let source = try await FixtureMaker.video(duration: 10, size: size), asset = AVURLAsset(url: source)
        let captions = [ShownCaption(id: UUID(), text: text, range: r(3, 5))], map = CutMap(duration: 10, cuts: [])
        var style = CaptionStyle(), backdrops = Backdrops()
        style.adaptsColor = true
        await backdrops.load(backdrops.missing(for: captions, map: map), from: asset)
        #expect(backdrops.missing(for: captions, map: map).isEmpty && backdrops.samples(for: captions[0], map: map).count == 3)
        let output = try FixtureMaker.folder().appending(path: "salida.mp4")
        try await Exporter.export(asset, source: source, map: map, to: output,
                                  captions: CaptionOutput(captions: captions, style: style, burnsIn: true, writesFile: false, backdrops: backdrops)) { _ in }
        #expect(try await bright(output, at: 4).bottom > 100)
    }

    @Test func rotatedVideoKeepsTextUpright() async throws {
        let output = try await export(try await FixtureMaker.video(duration: 10, size: size, transform: CGAffineTransform(rotationAngle: .pi / 2)))
        let shown = try await bright(output, at: 4)
        #expect(shown.bottom > 100 && shown.top == 0)
        let track = try await videoTrack(AVURLAsset(url: output))
        let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
        let seen = CGRect(origin: .zero, size: natural).applying(transform)
        #expect(seen.height > seen.width)
    }

    @Test func hdrStaysHDR() async throws {
        let source = try await FixtureMaker.video(duration: 10, size: size, hdr: true)
        try #require(try await videoTrack(AVURLAsset(url: source)).load(.mediaCharacteristics).contains(.containsHDRVideo))
        let output = try await export(source)
        #expect(try await videoTrack(AVURLAsset(url: output)).load(.mediaCharacteristics).contains(.containsHDRVideo))
    }

    @Test func writesTheCaptionFileNextToTheVideo() async throws {
        let output = try await export(try await FixtureMaker.video(duration: 10), burnsIn: false, writesFile: true)
        let file = Exporter.captionFile(for: output)
        #expect(file.lastPathComponent == "salida.srt")
        #expect(try String(contentsOf: file, encoding: .utf8) == "1\n00:00:03,000 --> 00:00:05,000\n\(text)\n\n")
        #expect(try await bright(output, at: 4).bottom == 0)
    }

    @Test func neverReplacesACaptionFileSilently() async throws {
        let source = try await FixtureMaker.video(duration: 10)
        let target = try FixtureMaker.folder().appending(path: "salida.mp4"), file = Exporter.captionFile(for: target)
        try Data("mío".utf8).write(to: file)
        await #expect(throws: MediaError.captionFileExists) { try await export(source, writesFile: true, to: target) }
        #expect(try Data(contentsOf: file) == Data("mío".utf8) && !FileManager.default.fileExists(atPath: target.path))
        _ = try await export(source, writesFile: true, to: target, replaces: true)
        #expect(try String(contentsOf: file, encoding: .utf8).contains(text))
    }

    @Test func cancellingLeavesNoFiles() async throws {
        let source = try await FixtureMaker.video(duration: 10, size: size)
        let folder = try FixtureMaker.folder()
        let task = Task { try await export(source, writesFile: true, to: folder.appending(path: "salida.mp4")) }
        task.cancel()
        await #expect(throws: (any Error).self) { try await task.value }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
