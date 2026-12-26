import DJCore
import Foundation

#if canImport(CoreML)
import CoreML

/// Separates a track into vocals, drums, bass and the rest with a trained
/// network: Deezer's Spleeter "4stems" (MIT licence), converted for Core ML
/// by Scripts/make-stems-model.py. The core cuts the track into
/// spectrograms and rebuilds the parts; this runs the network on each
/// stretch.
public final class StemModel: @unchecked Sendable {
    public static let frames = Int(DJ_STEM_MODEL_FRAMES)
    public static let bins = Int(DJ_STEM_MODEL_BINS)
    /// The network was trained on music at 44.1 kHz; a little above still works.
    public static let sampleRates = 44_000.0...48_000.0

    private let model: MLModel
    /// One prediction at a time: each one takes a lot of memory.
    private let lock = NSLock()

    /// Loads a compiled model (a .mlmodelc folder).
    public init(compiledAt url: URL) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        model = try MLModel(contentsOf: url, configuration: configuration)
    }

    // MARK: - Finding the model

    private static let loading = Task<StemModel?, Never> { await load() }

    /// The model that ships with the app, or nil if it is not there or
    /// cannot be loaded. The first call may take a while.
    public static func shared() async -> StemModel? {
        await loading.value
    }

    private static func load() async -> StemModel? {
        if let compiled = Bundle.main.url(forResource: "StemSeparator", withExtension: "mlmodelc"),
           let model = try? StemModel(compiledAt: compiled) {
            return model
        }
        guard let package = Bundle.main.url(
            forResource: "StemSeparator", withExtension: "mlpackage", subdirectory: "Models"
        ) else { return nil }
        // Compiled once for each version of the app, then kept.
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let manager = FileManager.default
        guard let support = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let folder = support.appendingPathComponent("StemModel", isDirectory: true)
        let kept = folder.appendingPathComponent("StemSeparator-\(version).mlmodelc", isDirectory: true)
        if let model = try? StemModel(compiledAt: kept) { return model }
        do {
            let compiled = try await MLModel.compileModel(at: package)
            // Out with what earlier versions left behind.
            try? manager.removeItem(at: folder)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            try manager.moveItem(at: compiled, to: kept)
            return try StemModel(compiledAt: kept)
        } catch {
            return nil
        }
    }

    // MARK: - Running it

    /// Runs the network on one stretch. `mix` holds frames × bins × 2
    /// magnitudes and `estimates` receives frames × bins × 8.
    public func estimate(mix: UnsafePointer<Float>, estimates: UnsafeMutablePointer<Float>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let inputCount = Self.frames * Self.bins * 2
        let outputCount = Self.frames * Self.bins * 8
        do {
            let shape = [1, Self.frames, Self.bins, 2].map { NSNumber(value: $0) }
            let input = try MLMultiArray(shape: shape, dataType: .float32)
            input.withUnsafeMutableBytes { bytes, _ in
                guard let base = bytes.baseAddress, bytes.count >= inputCount * MemoryLayout<Float>.size else { return }
                base.copyMemory(from: mix, byteCount: inputCount * MemoryLayout<Float>.size)
            }
            let features = try MLDictionaryFeatureProvider(dictionary: ["mix": MLFeatureValue(multiArray: input)])
            let result = try model.prediction(from: features)
            guard let output = result.featureValue(for: "stems")?.multiArrayValue, output.count == outputCount else {
                return false
            }
            return Self.copy(output, to: estimates, count: outputCount)
        } catch {
            return false
        }
    }

    /// Copies the network's answer out as plain floats, whatever way Core ML
    /// chose to hold it.
    private static func copy(_ array: MLMultiArray, to target: UnsafeMutablePointer<Float>, count: Int) -> Bool {
        let dense = [frames * bins * 8, bins * 8, 8, 1]
        let isDense = array.strides.map(\.intValue) == dense
        if isDense, array.dataType == .float32 {
            array.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress, bytes.count >= count * MemoryLayout<Float>.size else { return }
                UnsafeMutableRawPointer(target).copyMemory(from: base, byteCount: count * MemoryLayout<Float>.size)
            }
            return true
        }
        // Slow, but right for any layout and any type of number.
        guard array.shape.map(\.intValue) == [1, frames, bins, 8] else { return false }
        var index = 0
        for frame in 0..<frames {
            for bin in 0..<bins {
                for channel in 0..<8 {
                    target[index] = array[[0, frame, bin, channel] as [NSNumber]].floatValue
                    index += 1
                }
            }
        }
        return true
    }

    /// Splits `track` with the network. False if it could not: the track is
    /// then left without stems, and can still be split the plain way.
    public func separate(_ track: OpaquePointer) -> Bool {
        let context = Unmanaged.passUnretained(self).toOpaque()
        return dj_track_separate_stems_with_model(track, { context, mix, estimates in
            guard let context, let mix, let estimates else { return false }
            let model = Unmanaged<StemModel>.fromOpaque(context).takeUnretainedValue()
            return model.estimate(mix: mix, estimates: estimates)
        }, context)
    }
}
#endif
