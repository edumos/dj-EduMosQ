import SwiftUI

/// Two seconds of start-up: the rings draw themselves, the systems report in
/// and the screen clears to show the booth. Skipped with Reduce Motion on.
struct BootSequence: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn = false
    @State private var lines = 0
    @State private var finished = false

    private static let reports = [String(localized: "MOTOR DE AUDIO"), String(localized: "BIBLIOTECA"), String(localized: "CONTROLADORES"), String(localized: "COPILOTO")]

    var body: some View {
        if !finished {
            ZStack {
                ClubBackdrop()
                VStack(spacing: 28) {
                    ZStack {
                        ring(0.62, Neon.cyan, turn: -90)
                        ring(0.82, Neon.magenta, turn: 90)
                        ring(1, Neon.ice.opacity(0.5), turn: 0, width: 1)
                        Text("EDUMOSQ")
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .tracking(10)
                            .foregroundStyle(Neon.ice)
                            .neonGlow(Neon.cyan, radius: 12)
                            .opacity(drawn ? 1 : 0)
                    }
                    .frame(width: 260, height: 260)

                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(Self.reports.enumerated()), id: \.offset) { index, report in
                            HStack(spacing: 10) {
                                Text(report)
                                Spacer(minLength: 0)
                                Text("LISTO").foregroundStyle(Neon.lime)
                            }
                            .opacity(index < lines ? 1 : 0)
                        }
                    }
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 260)
                }
            }
            .transition(.opacity)
            .accessibilityHidden(true)
            .task { await run() }
        }
    }

    private func ring(_ scale: CGFloat, _ color: Color, turn: Double, width: CGFloat = 3) -> some View {
        Circle()
            .trim(from: 0, to: drawn ? 1 : 0)
            .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
            .rotationEffect(.degrees(turn))
            .scaleEffect(scale)
            .neonGlow(color, radius: 6)
    }

    private func run() async {
        if reduceMotion {
            finished = true
            return
        }
        withAnimation(.easeOut(duration: 1.1)) { drawn = true }
        for line in 1...Self.reports.count {
            try? await Task.sleep(for: .milliseconds(280))
            withAnimation(.easeOut(duration: 0.15)) { lines = line }
        }
        try? await Task.sleep(for: .milliseconds(600))
        withAnimation(.easeIn(duration: 0.4)) { finished = true }
    }
}
