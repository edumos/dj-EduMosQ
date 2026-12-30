import AVFoundation
import Analysis
import DJCore

public enum TrackLoadError: LocalizedError {
    case empty
    case tooLong
    case outOfMemory
    case sampleTooLong

    public var errorDescription: String? {
        switch self {
        case .empty: return String(localized: "El archivo no contiene audio.")
        case .tooLong: return String(localized: "La pista supera la duración máxima de 60 minutos.")
        case .outOfMemory: return String(localized: "No hay memoria suficiente para cargar la pista.")
        case .sampleTooLong: return String(localized: "Los sonidos del sampler pueden durar como máximo un minuto.")
        }
    }
}

/// What is known about an audio file once it has been read and analysed.
public struct TrackFacts: Sendable {
    public var title: String
    public var artist: String?
    public var duration: TimeInterval
    public var analysis: AnalysisResult
    public var waveform: WaveformData?

    public init(
        title: String, artist: String?, duration: TimeInterval, analysis: AnalysisResult,
        waveform: WaveformData?
    ) {
        self.title = title
        self.artist = artist
        self.duration = duration
        self.analysis = analysis
        self.waveform = waveform
    }
}

/// Analyses audio files without loading them on a deck, e.g. to fill in the
/// library in the background.
public enum TrackInspector {
    /// Slow: decodes and analyses the whole file, on a background thread.
    public static func inspect(url: URL) async throws -> TrackFacts {
        try await Task.detached(priority: .utility) {
            let loaded = try await TrackLoader.load(url: url, known: nil, separatesStems: false)
            loaded.discard()
            return loaded.facts
        }.value
    }
}

/// A fully decoded track, ready to hand to a deck.
struct LoadedTrack: @unchecked Sendable {
    /// Owned by this value until it is passed to `dj_deck_load`.
    let handle: OpaquePointer
    let title: String
    let artist: String?
    let duration: TimeInterval
    let analysis: AnalysisResult
    let waveform: WaveformData?
    /// A second track over the same audio, for separating the stems while
    /// this one already plays. Owned by this value until someone takes it.
    var stemTwin: StemTwin?

    func discard() {
        dj_track_destroy(handle)
        stemTwin?.discard()
    }

    var facts: TrackFacts {
        TrackFacts(title: title, artist: artist, duration: duration, analysis: analysis, waveform: waveform)
    }
}

/// The same audio as a loaded track, waiting for its stems.
struct StemTwin: @unchecked Sendable {
    /// Owned by this value until it is passed to `dj_deck_adopt_stems`.
    let handle: OpaquePointer

    func discard() {
        dj_track_destroy(handle)
    }
}

/// A decoded sound for a sampler pad.
struct LoadedSample: @unchecked Sendable {
    /// Owned by this value until it is passed to `dj_sampler_load`.
    let handle: OpaquePointer
    let name: String
}

/// Decodes audio files (MP3, AAC, WAV, AIFF, FLAC, ALAC) into memory and analyses them.
enum TrackLoader {
    static let maximumDuration: TimeInterval = 60 * 60
    static let stemModelKey = "stemsUseModel"
    /// Split with the trained network when it is there; on until turned off.
    static var usesStemModel: Bool {
        UserDefaults.standard.object(forKey: stemModelKey) as? Bool ?? true
    }

    /// Slow: decodes the whole file and, unless `known` already carries the
    /// analysis with its waveform, analyses it. Call it off the main actor.
    /// With `separatesStems` the track comes with a twin to run
    /// `separateStems` on afterwards: the track itself is ready at once.
    static func load(url: URL, known: TrackFacts?, separatesStems: Bool) async throws -> LoadedTrack {
        // Files picked through the document browser need this to be readable.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let handle: OpaquePointer
        let duration: TimeInterval
        do {
            (handle, duration) = try decode(url: url, limit: maximumDuration, tooLong: .tooLong)
        } catch TrackLoadError.tooLong {
            throw TrackLoadError.tooLong
        } catch TrackLoadError.outOfMemory {
            throw TrackLoadError.outOfMemory
        } catch {
            // A music video, or a container the audio reader does not open.
            do {
                (handle, duration) = try await decodeMovie(url: url, limit: maximumDuration)
            } catch let movieError as TrackLoadError where movieError != .empty {
                throw movieError
            } catch {
                throw error is TrackLoadError ? TrackLoadError.empty : error
            }
        }
        let stemTwin = separatesStems ? dj_track_share(handle).map { StemTwin(handle: $0) } : nil
        if let known, let waveform = known.waveform {
            return LoadedTrack(
                handle: handle, title: known.title, artist: known.artist, duration: duration,
                analysis: known.analysis, waveform: waveform, stemTwin: stemTwin
            )
        }
        let (analysis, waveform) = analyse(handle)
        let (title, artist) = await metadata(url: url)
        return LoadedTrack(
            handle: handle,
            title: title ?? url.deletingPathExtension().lastPathComponent,
            artist: artist,
            duration: duration,
            analysis: analysis,
            waveform: waveform,
            stemTwin: stemTwin
        )
    }

    /// Slow: splits the twin into drums, bass, voice and the rest, with the
    /// trained network when it is there and allowed. Several seconds, and
    /// more than twice the track's memory. Call it off the main actor.
    static func separateStems(_ twin: StemTwin) async -> (done: Bool, fromModel: Bool, seconds: TimeInterval) {
        let started = Date()
        var fromModel = false
        #if canImport(CoreML)
        let rate = dj_track_get_sample_rate(twin.handle)
        if usesStemModel, StemModel.sampleRates.contains(rate), let model = await StemModel.shared() {
            fromModel = model.separate(twin.handle)
        }
        #endif
        let done = fromModel || dj_track_separate_stems(twin.handle)
        return (done, fromModel, Date().timeIntervalSince(started))
    }

    static let maximumSampleDuration: TimeInterval = 60

    /// Decodes a short sound for the sampler. No analysis. Call it off the main actor.
    static func loadSample(url: URL) throws -> LoadedSample {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let (handle, _) = try decode(url: url, limit: maximumSampleDuration, tooLong: .sampleTooLong)
        return LoadedSample(handle: handle, name: url.deletingPathExtension().lastPathComponent)
    }

    private static func analyse(_ track: OpaquePointer) -> (AnalysisResult, WaveformData?) {
        guard let result = dj_analyze(track) else {
            return (AnalysisResult(bpm: nil, firstBeatOffset: 0, key: nil), nil)
        }
        defer { dj_analysis_destroy(result) }

        let bpm = dj_analysis_bpm(result)
        let analysis = AnalysisResult(
            bpm: bpm > 0 ? bpm : nil,
            firstBeatOffset: dj_analysis_first_beat(result),
            key: MusicalKey(analyserIndex: Int(dj_analysis_key(result)))
        )

        let columns = Int(dj_analysis_waveform_columns(result))
        guard columns > 0, let data = dj_analysis_waveform_data(result) else { return (analysis, nil) }
        let waveform = WaveformData(
            columnsPerSecond: dj_analysis_waveform_rate(result),
            interleaved: UnsafeBufferPointer(start: data, count: columns * 3)
        )
        return (analysis, waveform)
    }

    /// The sound of a film: whatever the system can play, read through the
    /// asset reader and brought to stereo at a rate the decks work with.
    private static func decodeMovie(url: URL, limit: TimeInterval) async throws -> (OpaquePointer, TimeInterval) {
        let asset = AVURLAsset(url: url)
        guard let audio = try await asset.loadTracks(withMediaType: .audio).first else { throw TrackLoadError.empty }
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw TrackLoadError.empty }
        guard seconds <= limit else { throw TrackLoadError.tooLong }

        // Some compressed formats declare half their real rate, so the rate
        // is asked for instead of trusted.
        var rate = 44_100.0
        if let description = try await audio.load(.formatDescriptions).first,
           let declared = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee.mSampleRate,
           (44_100.0...48_000.0).contains(declared) {
            rate = declared
        }

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: audio, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { throw TrackLoadError.empty }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? TrackLoadError.empty }

        // The length is only known roughly until everything has been read.
        let capacity = Int64(seconds * rate) + Int64(rate)
        guard let track = dj_track_create(capacity, rate),
              let left = dj_track_channel(track, 0),
              let right = dj_track_channel(track, 1)
        else {
            reader.cancelReading()
            throw TrackLoadError.outOfMemory
        }

        var written: Int64 = 0
        var samples: [Float] = []
        while written < capacity, let buffer = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
            let frames = CMBlockBufferGetDataLength(block) / (2 * MemoryLayout<Float>.stride)
            guard frames > 0 else { continue }
            if samples.count < frames * 2 { samples = [Float](repeating: 0, count: frames * 2) }
            let status = samples.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(
                    block, atOffset: 0, dataLength: frames * 2 * MemoryLayout<Float>.stride,
                    destination: bytes.baseAddress!
                )
            }
            guard status == kCMBlockBufferNoErr else { break }
            let count = Int(min(Int64(frames), capacity - written))
            for frame in 0..<count {
                left[Int(written) + frame] = samples[frame * 2]
                right[Int(written) + frame] = samples[frame * 2 + 1]
            }
            written += Int64(count)
        }
        reader.cancelReading()

        guard written > 0 else {
            dj_track_destroy(track)
            throw reader.error ?? TrackLoadError.empty
        }
        dj_track_truncate(track, written)
        return (track, Double(written) / rate)
    }

    private static func decode(
        url: URL, limit: TimeInterval, tooLong: TrackLoadError
    ) throws -> (OpaquePointer, TimeInterval) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat // deinterleaved Float32 at the file's rate
        let totalFrames = file.length
        guard totalFrames > 0, format.channelCount > 0 else { throw TrackLoadError.empty }
        guard Double(totalFrames) / format.sampleRate <= limit else {
            throw tooLong
        }
        guard let track = dj_track_create(totalFrames, format.sampleRate),
              let left = dj_track_channel(track, 0),
              let right = dj_track_channel(track, 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32_768)
        else { throw TrackLoadError.outOfMemory }

        var written: Int64 = 0
        do {
            while written < totalFrames {
                try file.read(into: buffer)
                guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
                let count = Int(min(Int64(buffer.frameLength), totalFrames - written))
                let sourceLeft = channels[0]
                let sourceRight = format.channelCount > 1 ? channels[1] : channels[0]
                let byteCount = count * MemoryLayout<Float>.stride
                memcpy(left + Int(written), sourceLeft, byteCount)
                memcpy(right + Int(written), sourceRight, byteCount)
                written += Int64(count)
            }
        } catch {
            // A damaged tail still leaves a playable track; a failure at the start does not.
            if written == 0 {
                dj_track_destroy(track)
                throw error
            }
        }

        guard written > 0 else {
            dj_track_destroy(track)
            throw TrackLoadError.empty
        }
        dj_track_truncate(track, written)
        return (track, Double(written) / format.sampleRate)
    }

    private static func metadata(url: URL) async -> (title: String?, artist: String?) {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return (nil, nil) }

        func string(_ identifier: AVMetadataIdentifier) async -> String? {
            let matches = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier)
            guard let item = matches.first, let value = try? await item.load(.stringValue) else {
                return nil
            }
            return value.isEmpty ? nil : value
        }

        return (await string(.commonIdentifierTitle), await string(.commonIdentifierArtist))
    }
}
