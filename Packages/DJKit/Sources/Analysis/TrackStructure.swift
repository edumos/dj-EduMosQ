import Foundation

/// The shape of a track as a DJ reads it: where its phrases fall, which parts
/// are intro, full energy, breakdown or outro, and how intense it is overall.
/// Worked out from the waveform summary and the beat grid, so it costs nothing
/// to compute for any analysed track.
public struct TrackStructure: Equatable, Sendable {
    public enum SectionKind: String, Sendable {
        /// The quieter opening, before the track first reaches full energy.
        case intro
        /// Between quiet and full: a verse or a build-up.
        case build
        /// Full energy, with the bass playing.
        case peak
        /// A drop in energy in the middle of the track.
        case breakdown
        /// The wind-down after the last full-energy part.
        case outro
    }

    public struct Section: Equatable, Sendable {
        public var kind: SectionKind
        /// First beat of the section, counted from the track's first beat.
        public var startBeat: Int
        public var beats: Int

        public init(kind: SectionKind, startBeat: Int, beats: Int) {
            self.kind = kind
            self.startBeat = startBeat
            self.beats = beats
        }
    }

    /// Sections are found in blocks of this many beats (four bars).
    public static let blockBeats = 16
    /// Intros and outros longer than this are treated as this long.
    public static let longestEdgeBeats = 128

    public var beatInterval: TimeInterval
    public var firstBeat: TimeInterval
    public var totalBeats: Int
    /// Beat on which the phrase grid starts: phrases begin every 16 beats from here.
    public var phraseOffset: Int
    public var sections: [Section]
    /// Overall intensity, 0…1.
    public var energy: Double
    /// Beats from `phraseOffset` to the first full-energy part. Zero if the
    /// track starts at full energy.
    public var introBeats: Int
    /// Beat where the wind-down starts; equal to `totalBeats` if there is none.
    public var outroStartBeat: Int

    public init(
        beatInterval: TimeInterval, firstBeat: TimeInterval, totalBeats: Int, phraseOffset: Int,
        sections: [Section], energy: Double, introBeats: Int, outroStartBeat: Int
    ) {
        self.beatInterval = beatInterval
        self.firstBeat = firstBeat
        self.totalBeats = totalBeats
        self.phraseOffset = phraseOffset
        self.sections = sections
        self.energy = energy
        self.introBeats = introBeats
        self.outroStartBeat = outroStartBeat
    }

    public var outroBeats: Int { totalBeats - outroStartBeat }

    /// Track time of a beat counted from the first beat.
    public func time(ofBeat beat: Double) -> TimeInterval {
        firstBeat + beat * beatInterval
    }

    /// Where a DJ would start the track: the beginning of its first phrase.
    public var mixInTime: TimeInterval { time(ofBeat: Double(phraseOffset)) }

    /// The last phrase start that leaves at least `beats` beats before the end.
    public func lastPhraseStart(leaving beats: Int) -> Int {
        let room = totalBeats - beats - phraseOffset
        guard room >= 0 else { return phraseOffset }
        return phraseOffset + (room / Self.blockBeats) * Self.blockBeats
    }

    // MARK: - Analysis

    /// Overall intensity of a waveform, 0…1, weighting the bass most.
    public static func energy(of waveform: WaveformData) -> Double {
        let count = waveform.columnCount
        guard count > 0 else { return 0 }
        var sum = 0.0
        for column in 0..<count {
            sum += 0.5 * Double(waveform.low[column]) + 0.3 * Double(waveform.mid[column])
                + 0.2 * Double(waveform.high[column])
        }
        return sum / Double(count) / 255
    }

    /// `nil` when the track has no beat grid or is too short to have a shape.
    public static func analyse(
        waveform: WaveformData, analysis: AnalysisResult, duration: TimeInterval
    ) -> TrackStructure? {
        guard let beat = analysis.beatInterval, beat > 0.05, waveform.columnCount > 0,
              waveform.columnsPerSecond > 0
        else { return nil }
        let firstBeat = max(analysis.firstBeatOffset, 0)
        let length = min(duration, Double(waveform.columnCount) / waveform.columnsPerSecond)
        let totalBeats = Int(((length - firstBeat) / beat).rounded(.down))
        guard totalBeats >= 4 * blockBeats else { return nil }

        // Mean level of every beat: all bands together, and the bass alone.
        var full = [Double](repeating: 0, count: totalBeats)
        var bass = [Double](repeating: 0, count: totalBeats)
        let rate = waveform.columnsPerSecond
        for index in 0..<totalBeats {
            let start = min(Int((firstBeat + Double(index) * beat) * rate), waveform.columnCount - 1)
            let end = min(max(Int((firstBeat + Double(index + 1) * beat) * rate), start + 1), waveform.columnCount)
            var sumFull = 0.0, sumBass = 0.0
            for column in start..<end {
                let low = Double(waveform.low[column])
                sumBass += low
                sumFull += 0.5 * low + 0.3 * Double(waveform.mid[column]) + 0.2 * Double(waveform.high[column])
            }
            full[index] = sumFull / Double(end - start) / 255
            bass[index] = sumBass / Double(end - start) / 255
        }

        let offset = phraseOffset(full: full, bass: bass)

        // Blocks of four bars on the phrase grid. Beats before the grid starts
        // form a short leading block; a short tail joins the last block.
        var bounds: [Int] = offset > 0 ? [0] : []
        var next = offset
        while next + blockBeats <= totalBeats {
            bounds.append(next)
            next += blockBeats
        }
        if bounds.isEmpty { bounds = [0] }
        bounds.append(totalBeats)

        let blockCount = bounds.count - 1
        var levels = [Double](repeating: 0, count: blockCount)
        var bassLevels = levels
        for block in 0..<blockCount {
            let range = bounds[block]..<bounds[block + 1]
            levels[block] = full[range].reduce(0, +) / Double(range.count)
            bassLevels[block] = bass[range].reduce(0, +) / Double(range.count)
        }
        let reference = max(percentile(levels, 0.9), 1e-6)
        let bassReference = max(percentile(bassLevels, 0.9), 1e-6)

        // Full energy needs both loudness and bass: a loud break without the
        // kick drum is not a peak.
        let isPeak = (0..<blockCount).map { block in
            levels[block] / reference >= 0.8 && bassLevels[block] / bassReference >= 0.6
        }
        let isQuiet = (0..<blockCount).map { block in
            levels[block] / reference < 0.5 || bassLevels[block] / bassReference < 0.3
        }

        let firstPeak = isPeak.firstIndex(of: true)
        let lastPeak = isPeak.lastIndex(of: true)
        var kinds = [SectionKind](repeating: .build, count: blockCount)
        for block in 0..<blockCount {
            if let firstPeak, let lastPeak {
                if block < firstPeak {
                    kinds[block] = .intro
                } else if block > lastPeak {
                    kinds[block] = .outro
                } else if isPeak[block] {
                    kinds[block] = .peak
                } else {
                    kinds[block] = isQuiet[block] ? .breakdown : .build
                }
            } else {
                kinds[block] = isQuiet[block] ? .breakdown : .build
            }
        }

        var sections: [Section] = []
        for block in 0..<blockCount {
            let beats = bounds[block + 1] - bounds[block]
            if let last = sections.last, last.kind == kinds[block] {
                sections[sections.count - 1].beats += beats
            } else {
                sections.append(Section(kind: kinds[block], startBeat: bounds[block], beats: beats))
            }
        }

        var introBeats = 0
        var outroStart = totalBeats
        if let firstPeak, let lastPeak {
            introBeats = min(max(bounds[firstPeak] - offset, 0), longestEdgeBeats)
            outroStart = bounds[lastPeak + 1]
            if totalBeats - outroStart > longestEdgeBeats {
                // Keep the outro on the phrase grid when cutting it short.
                let blocks = longestEdgeBeats / blockBeats
                let wanted = totalBeats - blocks * blockBeats
                outroStart = offset + Int((Double(wanted - offset) / Double(blockBeats)).rounded(.up)) * blockBeats
            }
        }

        return TrackStructure(
            beatInterval: beat, firstBeat: firstBeat, totalBeats: totalBeats, phraseOffset: offset,
            sections: sections, energy: full.reduce(0, +) / Double(totalBeats),
            introBeats: introBeats, outroStartBeat: min(outroStart, totalBeats)
        )
    }

    /// Finds where phrases start. Music changes at phrase boundaries (parts
    /// come in and drop out), so the grid that collects the most change wins.
    static func phraseOffset(full: [Double], bass: [Double]) -> Int {
        let count = full.count
        let window = 8
        guard count >= 4 * blockBeats else { return 0 }

        var fullSums = [Double](repeating: 0, count: count + 1)
        var bassSums = fullSums
        for index in 0..<count {
            fullSums[index + 1] = fullSums[index] + full[index]
            bassSums[index + 1] = bassSums[index] + bass[index]
        }
        // How much the level changes between the eight beats before and after.
        func change(at beat: Int) -> Double {
            guard beat >= window, beat + window <= count else { return 0 }
            let fullAfter = fullSums[beat + window] - fullSums[beat]
            let fullBefore = fullSums[beat] - fullSums[beat - window]
            let bassAfter = bassSums[beat + window] - bassSums[beat]
            let bassBefore = bassSums[beat] - bassSums[beat - window]
            return (abs(fullAfter - fullBefore) + abs(bassAfter - bassBefore)) / Double(window)
        }

        var best = 0
        var bestScore = 0.0
        for offset in 0..<blockBeats {
            var score = 0.0
            var beat = offset
            while beat < count {
                score += change(at: beat)
                beat += blockBeats
            }
            // Phrases nearly always start on the first beat of the track, and
            // on the first beat of a bar: other grids must be clearly better.
            if offset == 0 {
                score *= 1.25
            } else if offset % 4 == 0 {
                score *= 1.1
            }
            if score > bestScore {
                bestScore = score
                best = offset
            }
        }
        return best
    }

    private static func percentile(_ values: [Double], _ fraction: Double) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let index = Int((Double(sorted.count - 1) * fraction).rounded())
        return sorted[min(max(index, 0), sorted.count - 1)]
    }
}
