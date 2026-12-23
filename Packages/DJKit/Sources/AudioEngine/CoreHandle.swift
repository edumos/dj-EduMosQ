import DJCore

/// Owns the C++ engine. Everything that calls into the core keeps a reference
/// to this, so the engine cannot be freed while someone can still reach it.
final class CoreHandle: @unchecked Sendable {
    let pointer: OpaquePointer

    init(sampleRate: Double) {
        pointer = dj_engine_create(sampleRate)
    }

    deinit {
        dj_engine_destroy(pointer)
    }
}
