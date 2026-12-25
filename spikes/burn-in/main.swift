// Prueba desechable: grabar texto en la imagen con un filtro de Core Image sobre una composición cortada.
import AVFoundation
import CoreImage
import CoreText

@main struct Spike {
    static func main() async {
        for (name, size, turned, hdr) in [("horizontal", CGSize(width: 1920, height: 1080), false, false),
                                         ("vertical girado", CGSize(width: 1920, height: 1080), true, false),
                                         ("HDR HLG", CGSize(width: 1920, height: 1080), false, true)] {
            do { try await check(name, size, turned, hdr) } catch { print("FALLO \(name): \(error)") }
        }
    }

    static func check(_ name: String, _ size: CGSize, _ turned: Bool, _ hdr: Bool) async throws {
        let source = AVURLAsset(url: try await fixture(size, turned, hdr))
        let track = try await source.loadTracks(withMediaType: .video)[0]
        let composition = AVMutableComposition()
        let target = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        target.preferredTransform = try await track.load(.preferredTransform)
        // Se corta de 4 a 6 s.
        try target.insertTimeRange(CMTimeRange(start: .zero, end: CMTime(value: 4, timescale: 1)), of: track, at: .zero)
        try target.insertTimeRange(CMTimeRange(start: CMTime(value: 6, timescale: 1), end: CMTime(value: 20, timescale: 1)), of: track, at: CMTime(value: 4, timescale: 1))
        for burned in [false, true] {
            let session = AVAssetExportSession(asset: composition, presetName: hdr ? AVAssetExportPresetHEVCHighestQuality : AVAssetExportPresetHighestQuality)!
            if burned {
                let video = try await AVMutableVideoComposition.videoComposition(with: composition) { request in
                    let image = request.sourceImage
                    let time = request.compositionTime.seconds
                    guard time >= 3, time < 5 else { return request.finish(with: image, context: nil) }
                    request.finish(with: text(image.extent).composited(over: image).cropped(to: image.extent), context: nil)
                }
                print("lienzo \(video.renderSize) cada \(video.frameDuration.seconds) s, color \(video.colorPrimaries ?? "-") \(video.colorTransferFunction ?? "-")")
                session.videoComposition = video
            }
            let output = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mp4")
            let start = ContinuousClock.now
            try await session.export(to: output, as: .mp4)
            let time = ContinuousClock.now - start
            let result = AVURLAsset(url: output)
            let video = try await result.loadTracks(withMediaType: .video)[0]
            let (natural, transform, traits, rate, range) = try await video.load(.naturalSize, .preferredTransform, .mediaCharacteristics, .nominalFrameRate, .timeRange)
            print("\(name) \(burned ? "CON" : "SIN") texto: \(time), \(natural) giro \(transform.b), HDR \(traits.contains(.containsHDRVideo)), \(rate) fps, \(range.duration.seconds) s")
            let generator = AVAssetImageGenerator(asset: result)
            generator.appliesPreferredTrackTransform = true
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            for second in [2.9, 3.05, 4.9, 5.05] {
                let image = try await generator.image(at: CMTime(seconds: second, preferredTimescale: 600)).image
                print("  \(second) s, \(image.width)x\(image.height), claros abajo \(bright(image, bottom: true)), arriba \(bright(image, bottom: false))")
            }
        }
    }

    static func text(_ extent: CGRect) -> CIImage {
        let font = CTFontCreateUIFontForLanguage(.system, extent.height * 0.06, nil)!
        let string = NSAttributedString(string: "Hola, ¿qué tal?", attributes: [.init(kCTFontAttributeName as String): font, .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)])
        let line = CTLineCreateWithAttributedString(string)
        let context = CGContext(data: nil, width: Int(extent.width), height: Int(extent.height / 5), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.textPosition = CGPoint(x: extent.width / 4, y: extent.height * 0.06)
        CTLineDraw(line, context)
        return CIImage(cgImage: context.makeImage()!)
    }

    /// Píxeles casi blancos en la mitad de abajo o de arriba.
    static func bright(_ image: CGImage, bottom: Bool) -> Int {
        let w = 192, h = 108
        var data = [UInt8](repeating: 0, count: w * h)
        let context = CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        // La memoria empieza por la fila de arriba.
        return (bottom ? data[(w * h / 2)...] : data[..<(w * h / 2)]).count { $0 > 150 }
    }

    static func fixture(_ size: CGSize, _ turned: Bool, _ hdr: Bool) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        var settings: [String: Any] = [AVVideoCodecKey: hdr ? AVVideoCodecType.hevc : .h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height]
        if hdr {
            settings[AVVideoColorPropertiesKey] = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_2020, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_2100_HLG, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_2020]
            settings[AVVideoCompressionPropertiesKey] = [AVVideoProfileLevelKey: "HEVC_Main10_AutoLevel"]
        }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        if turned { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error! }
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, Int(size.width), Int(size.height), format, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let buffer = made!
        CVPixelBufferLockBaseAddress(buffer, [])
        if hdr {
            for plane in 0..<2 {
                let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.assumingMemoryBound(to: UInt16.self)
                let count = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) / 2 * CVPixelBufferGetHeightOfPlane(buffer, plane)
                for i in 0..<count { base[i] = (plane == 0 ? 200 : 512) << 6 }
            }
        } else { memset(CVPixelBufferGetBaseAddress(buffer)!, 40, CVPixelBufferGetDataSize(buffer)) }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        for frame in 0..<600 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
        }
        input.markAsFinished()
        await writer.finishWriting()
        if let error = writer.error { throw error }
        return url
    }
}
