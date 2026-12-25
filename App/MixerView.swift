import AudioEngine
import SwiftUI

/// Two channel strips, master section and crossfader.
struct MixerView: View {
    @Environment(MixerEngine.self) private var mixer
    /// Shorter layout for screens with little height: the knobs of each
    /// channel go two abreast.
    var dense = false

    var body: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                ChannelStrip(deck: mixer.decks[0], tint: DeckTint.a, dense: dense)
                master
                ChannelStrip(deck: mixer.decks[1], tint: DeckTint.b, dense: dense)
            }

            VStack(spacing: 4) {
                Fader(
                    label: "Crossfader",
                    value: Binding(get: { mixer.crossfader }, set: { mixer.setCrossfader($0) }),
                    range: -1...1,
                    defaultValue: 0,
                    axis: .horizontal
                )
                .frame(height: 44)
                HStack {
                    Text("A").foregroundStyle(DeckTint.a).neonGlow(DeckTint.a)
                    Spacer()
                    Text("B").foregroundStyle(DeckTint.b).neonGlow(DeckTint.b)
                }
                .font(.caption.weight(.bold))
            }
        }
        .padding(16)
        .neonPanel(Neon.ice)
    }

    private var master: some View {
        VStack(spacing: 10) {
            Knob(
                label: "MÁSTER",
                value: Binding(get: { mixer.masterGain }, set: { mixer.setMasterGain($0) }),
                range: 0...1,
                defaultValue: 1,
                tint: Neon.ice
            )
            Knob(
                label: "CUE MIX",
                value: Binding(get: { mixer.cueMix }, set: { mixer.setCueMix($0) }),
                range: 0...1,
                defaultValue: 0,
                tint: Neon.ice
            )
            Knob(
                label: "PHONES",
                value: Binding(get: { mixer.phonesVolume }, set: { mixer.setPhonesVolume($0) }),
                range: 0...1,
                defaultValue: 0.8,
                tint: Neon.ice
            )
            HStack(spacing: 3) {
                LevelMeter(label: "Máster izquierdo", peak: mixer.peakLeft)
                LevelMeter(label: "Máster derecho", peak: mixer.peakRight)
            }
            .frame(width: 22)
            .frame(maxHeight: .infinity)
        }
    }
}

private struct ChannelStrip: View {
    let deck: Deck
    let tint: Color
    var dense = false

    private var gain: some View {
        Knob(
            label: "GAIN",
            value: Binding(get: { deck.trimKnob }, set: { deck.setTrimKnob($0) }),
            tint: tint
        )
    }

    private var filter: some View {
        Knob(
            label: "FILTER",
            value: Binding(get: { deck.filterKnob }, set: { deck.setFilterKnob($0) }),
            tint: tint
        )
    }

    private var cue: some View {
        Toggle(isOn: Binding(get: { deck.cueEnabled }, set: { deck.setCueEnabled($0) })) {
            Image(systemName: "headphones")
        }
        .toggleStyle(.neon)
        .tint(tint)
        .accessibilityLabel("Pre-escucha en auriculares, deck \(deck.name)")
    }

    var body: some View {
        VStack(spacing: dense ? 8 : 10) {
            if dense {
                HStack(spacing: 6) {
                    gain
                    filter
                }
                HStack(spacing: 6) {
                    eqKnob("HI", .high)
                    eqKnob("MID", .mid)
                }
                HStack(spacing: 6) {
                    eqKnob("LOW", .low)
                    cue.frame(width: 46)
                }
            } else {
                gain
                eqKnob("HI", .high)
                eqKnob("MID", .mid)
                eqKnob("LOW", .low)
                filter
                cue
            }
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    LevelMeter(label: "Nivel izquierdo, deck \(deck.name)", peak: deck.peakLeft)
                    LevelMeter(label: "Nivel derecho, deck \(deck.name)", peak: deck.peakRight)
                }
                .frame(width: 16)
                Fader(
                    label: "Volumen, deck \(deck.name)",
                    value: Binding(get: { deck.faderPosition }, set: { deck.setFaderPosition($0) }),
                    tint: tint
                )
                .frame(width: 44)
            }
            .frame(minHeight: dense ? 90 : 150, maxHeight: 150)
        }
    }

    private func eqKnob(_ label: String, _ band: Deck.EQBand) -> some View {
        Knob(
            label: label,
            value: Binding(get: { deck.eq(band) }, set: { deck.setEQ(band, $0) }),
            tint: tint
        )
    }
}

enum DeckTint {
    static let a = Neon.cyan
    static let b = Neon.magenta
}
