import AVFoundation
import CoreGraphics
import TijeraCore

/// Un fotograma reducido a una cuadrícula de colores: lo justo para saber qué hay detrás de un subtítulo.
public struct VideoSample: Equatable, Sendable {
    static let side = 24
    /// Filas de arriba abajo, con cuatro valores por celda.
    private let cells: [UInt8]

    init?(_ image: CGImage) {
        let side = Self.side
        var cells = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = cells.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard isDrawn else { return nil }
        self.cells = cells
    }

    /// El color medio de una zona, de 0 a 1 y con el origen abajo a la izquierda.
    func color(in area: CGRect) -> CaptionColor? {
        let side = Self.side
        func cells(_ low: Double, _ high: Double) -> ClosedRange<Int> {
            let first = min(max(Int(low * Double(side)), 0), side - 1)
            return first...min(max(Int((high * Double(side)).rounded(.up)) - 1, first), side - 1)
        }
        let columns = cells(area.minX, area.maxX), rows = cells(1 - area.maxY, 1 - area.minY)
        return CaptionColor.average(rows.flatMap { row in
            columns.map { column in
                let start = (row * side + column) * 4
                return CaptionColor(red: Double(self.cells[start]) / 255, green: Double(self.cells[start + 1]) / 255, blue: Double(self.cells[start + 2]) / 255)
            }
        })
    }
}

/// Lo que hay en el vídeo detrás de cada subtítulo. Se guarda por momentos del original, así que cambiar los cortes,
/// el texto o la posición no obliga a volver a mirarlo.
public struct Backdrops: Equatable, Sendable {
    private var samples: [Int: VideoSample] = [:]
    private var tried: Set<Int> = []

    public init() {}

    /// Los momentos del original que aún no se han mirado.
    public func missing(for captions: [ShownCaption], map: CutMap) -> [Double] {
        Set(captions.flatMap { Self.moments($0, map) }).subtracting(tried).sorted().map { Double($0) / 10 }
    }

    /// Tres momentos repartidos por el subtítulo: el color se decide una vez para cada uno y no parpadea.
    public func samples(for caption: ShownCaption, map: CutMap) -> [VideoSample] {
        Self.moments(caption, map).compactMap { samples[$0] }
    }

    /// Mira esos momentos. Uno que no se pueda leer no se vuelve a intentar.
    public mutating func load(_ times: [Double], from asset: AVAsset) async {
        // Si no se le pide ningún fotograma, el generador no termina nunca.
        guard !times.isEmpty else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
        for await result in generator.images(for: times.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            if Task.isCancelled { return }
            let key = Self.key(result.requestedTime.seconds)
            tried.insert(key)
            if let image = try? result.image { samples[key] = VideoSample(image) }
        }
    }

    private static func moments(_ caption: ShownCaption, _ map: CutMap) -> [Int] {
        [0.15, 0.5, 0.85].map { key(map.toSource(caption.range.start + caption.range.duration * $0)) }
    }

    private static func key(_ time: Double) -> Int { Int((time * 10).rounded()) }
}
