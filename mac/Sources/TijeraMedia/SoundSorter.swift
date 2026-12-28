import CoreML
import Foundation
import TijeraCore

/// Da los pesos de la música y del ambiente, en ese orden, para `SoundSplitter`.
protocol Sorter {
    func weigh(_ spectrum: [Float], isCancelled: () -> Bool) throws -> [[Float]]
}

/// Dice qué parte de cada frecuencia es música y cuál ambiente, con el modelo TIGER-DnR que va dentro de la app.
final class SoundSorter: Sorter {
    /// Los tres trozos del modelo. El del medio se repite.
    private static let names = ["tipos-entrada", "tipos-vuelta", "tipos-salida"], turns = 8

    private let first: MLModel, turn: MLModel, last: MLModel

    /// `models` es la carpeta con los modelos. Sin ella, los de la app.
    init(models: URL? = nil) throws {
        guard let folder = models ?? Bundle.main.resourceURL?.appending(path: "Models") else { throw MediaError.separationFailed("") }
        let parts = try Self.names.map { try Self.load($0, in: folder) }
        (first, turn, last) = (parts[0], parts[1], parts[2])
    }

    /// La app lleva los modelos compilados; las pruebas los compilan al vuelo.
    private static func load(_ name: String, in folder: URL) throws -> MLModel {
        let compiled = folder.appending(path: "\(name).mlmodelc")
        if FileManager.default.fileExists(atPath: compiled.path) { return try MLModel(contentsOf: compiled) }
        let made = try waitFor { try await MLModel.compileModel(at: folder.appending(path: "\(name).mlpackage")) }
        defer { try? FileManager.default.removeItem(at: made) }
        return try MLModel(contentsOf: made)
    }

    /// Los pesos de la música y del ambiente. Lo que falta hasta 1 es voz.
    func weigh(_ spectrum: [Float], isCancelled: () -> Bool) throws -> [[Float]] {
        let bins = SoundSplitter.bins, frames = SoundSplitter.frames
        let mix = MLMultiArray(MLShapedArray(scalars: spectrum, shape: [1, 2, bins, frames]))
        let start = try run(first, ["mix": mix], "start")
        var state = start
        for index in 0..<Self.turns {
            if isCancelled() { throw CancellationError() }
            state = try run(turn, ["x": state, "start": start, "first": MLMultiArray(MLShapedArray(scalars: [index == 0 ? 1 : 0] as [Float], shape: [1]))], "y")
        }
        // Voz, música y ruidos, cada uno con su parte real y su imaginaria.
        let masks = MLShapedArray<Float>(try run(last, ["y": state], "masks")).scalars, count = bins * frames
        var music = [Float](repeating: 0, count: count), rest = music
        masks.withUnsafeBufferPointer { masks in
            func power(_ kind: Int, _ index: Int) -> Float {
                let real = masks[2 * kind * count + index], imaginary = masks[(2 * kind + 1) * count + index]
                return real * real + imaginary * imaginary
            }
            for index in 0..<count {
                let voice = power(0, index), song = power(1, index), noise = power(2, index), all = voice + song + noise + 1e-9
                music[index] = song / all
                rest[index] = noise / all
            }
        }
        return [music, rest]
    }

    private func run(_ model: MLModel, _ inputs: [String: MLMultiArray], _ output: String) throws -> MLMultiArray {
        let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
        guard let values = result.featureValue(for: output)?.multiArrayValue else { throw MediaError.separationFailed("") }
        return values
    }
}

/// Espera a algo asíncrono en un hilo que se puede bloquear, como los de `onOwnQueue`.
private func waitFor<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) throws -> T {
    let done = DispatchSemaphore(value: 0)
    nonisolated(unsafe) var result: Result<T, any Error>?
    Task.detached {
        do { result = .success(try await work()) } catch { result = .failure(error) }
        done.signal()
    }
    done.wait()
    return try result!.get()
}
