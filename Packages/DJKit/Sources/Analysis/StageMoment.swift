import Foundation

/// Where the music is, in the terms a light show cares about: the beat, the
/// phrase, the kind of section, and how far away the next "drop" is. Knowing
/// the track's structure ahead of time is what lets the visuals build up to a
/// drop instead of reacting after it.
public struct StageMoment: Equatable, Sendable {
    /// False when the track has no beat grid: nothing below is meaningful.
    public var hasBeat = false
    /// Beats since the phrase grid started; negative before it.
    public var beat = 0.0
    /// 0 on a beat, rising to 1 just before the next.
    public var beatPhase = 0.0
    /// 0…3.
    public var beatInBar = 0
    /// Counts phrases of 16 beats from the start of the grid.
    public var phraseIndex = 0
    public var section: TrackStructure.SectionKind?
    /// Beats until the next full-energy part begins. `nil` while one is
    /// sounding, or if none is coming.
    public var beatsToDrop: Double?
    /// Beats since the full-energy part that is sounding began.
    public var beatsSinceDrop: Double?

    public init() {}

    /// The moment at `position` seconds into a track with this structure.
    public static func at(position: TimeInterval, structure: TrackStructure?) -> StageMoment {
        var moment = StageMoment()
        guard let structure, structure.beatInterval > 0 else { return moment }
        // Counted from the track's first beat, as the sections are.
        let trackBeat = (position - structure.firstBeat) / structure.beatInterval
        let beat = trackBeat - Double(structure.phraseOffset)
        let whole = beat.rounded(.down)

        moment.hasBeat = true
        moment.beat = beat
        moment.beatPhase = beat - whole
        moment.beatInBar = ((Int(whole) % 4) + 4) % 4
        moment.phraseIndex = max(Int((beat / Double(TrackStructure.blockBeats)).rounded(.down)), 0)

        let current = structure.sections.last { Double($0.startBeat) <= trackBeat }
        moment.section = current?.kind
        if let current, current.kind == .peak {
            moment.beatsSinceDrop = trackBeat - Double(current.startBeat)
        } else if let next = structure.sections.first(where: {
            $0.kind == .peak && Double($0.startBeat) > trackBeat
        }) {
            moment.beatsToDrop = Double(next.startBeat) - trackBeat
        }
        return moment
    }
}
