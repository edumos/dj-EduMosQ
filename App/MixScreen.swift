import AudioEngine
import SwiftUI

/// Main screen. Wide and tall enough (iPad, landscape): deck A, mixer, deck B
/// side by side. Otherwise everything stacks in a scrolling column.
struct MixScreen: View {
    @Environment(MixerEngine.self) private var mixer
    @State private var showsEngineStatus = false
    @State private var showsSampler = false

    var body: some View {
        GeometryReader { proxy in
            let sideBySide = proxy.size.width >= 900 && proxy.size.height >= 740

            Group {
                if sideBySide {
                    HStack(alignment: .top, spacing: 12) {
                        DeckView(deck: mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a)
                        MixerView().fixedSize(horizontal: true, vertical: false)
                        DeckView(deck: mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b)
                    }
                    .padding(12)
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            DeckView(deck: mixer.decks[0], other: mixer.decks[1], tint: DeckTint.a)
                            DeckView(deck: mixer.decks[1], other: mixer.decks[0], tint: DeckTint.b)
                            MixerView().frame(height: 560)
                        }
                        .padding(12)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .background(Color.black.ignoresSafeArea())
        .overlay(alignment: .bottomTrailing) {
            Button {
                showsEngineStatus = true
            } label: {
                Image(systemName: mixer.isRunning ? "waveform" : "exclamationmark.triangle.fill")
                    .padding(10)
                    .background(Color(white: 0.16), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(mixer.isRunning ? Color.secondary : Color.red)
            .padding(12)
            .accessibilityLabel("Estado del motor de audio")
        }
        .overlay(alignment: .bottomLeading) {
            Button {
                showsSampler = true
            } label: {
                Label("Sampler", systemImage: "square.grid.2x2.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color(white: 0.16), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(12)
        }
        .sheet(isPresented: $showsEngineStatus) {
            EngineStatusView()
        }
        .sheet(isPresented: $showsSampler) {
            SamplerView()
                .presentationDetents([.height(300)])
                // The decks stay usable while the pads are showing.
                .presentationBackgroundInteraction(.enabled)
        }
        .task { mixer.start() }
    }
}
