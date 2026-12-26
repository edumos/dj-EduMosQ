import Analysis
import AVFoundation
import Guests
import SwiftUI
import UIKit

/// The show for the audience, on a television or projector. A scene (visuals,
/// photos or camera) with the event's texts on top, all moving with the
/// music: it knows where the next drop is and builds up to it.
struct StageScreen: View {
    @Environment(StageController.self) private var stage
    /// On for the real television or projector: draws what will be true when
    /// the picture gets there, to make up for the delay of AirPlay or of the set.
    var compensatesDelay = false
    @State private var videoScreen: VideoController.Screen?

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                // Read here, on the main actor; the canvases only get plain values.
                let ahead = compensatesDelay ? stage.screenDelay : 0
                let now = timeline.date.addingTimeInterval(ahead)
                let frame = stage.frame(at: now, ahead: ahead)
                let settings = stage.settings
                let special = Self.special(stage: stage, date: now)
                let unit = min(proxy.size.width, proxy.size.height) / 100

                ZStack {
                    Color.black
                    scene(frame, settings: settings)
                    // Music videos cover the scene by as much as their decks sound.
                    let videoShares = videoScreen.map { stage.video.shares(on: $0, ahead: ahead) } ?? [0, 0]
                    let videoShare = min(videoShares[0] + videoShares[1], 1)
                    let videoEffects = stage.video.addsEffects
                    if let videoScreen {
                        VideoMix(screen: videoScreen, shares: videoShares)
                            // The picture breathes and takes the deck's colour on the beat.
                            .scaleEffect(videoEffects ? 1 + 0.015 * Self.pulse(frame.moment) * videoShare : 1)
                            .overlay {
                                if videoEffects, videoShare > 0 {
                                    Rectangle()
                                        .fill(frame.tint.opacity((0.05 + 0.12 * Self.pulse(frame.moment)) * videoShare))
                                        .blendMode(.plusLighter)
                                }
                            }
                    }
                    Canvas { context, size in
                        StageVisuals.draw(
                            &context, size: size, frame: frame,
                            quiet: settings.scene != .visuals || videoShare > 0.4,
                            countdown: settings.showsDropCountdown,
                            confetti: settings.showsConfetti && settings.template == .birthday,
                            celebration: special.celebration
                        )
                    }
                    let singing = frame.chorus != nil || stage.chorusResult != nil
                    if settings.showsDropCountdown, special.text == nil, !singing {
                        dropCountdown(frame, unit: unit)
                    }
                    if !singing { texts(frame, settings: settings, special: special, unit: unit) }
                    if special.text == nil, !singing { guestLayer(stage.guests, frame: frame, unit: unit) }
                    if singing {
                        chorusLayer(frame, show: stage.chorus, result: stage.chorusResult, unit: unit)
                    } else if let lyric = frame.lyric, special.text == nil {
                        lyricLine(lyric, frame: frame, size: unit * 5)
                            .padding(.horizontal, unit * 6)
                            .padding(.bottom, unit * 16)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { if videoScreen == nil { videoScreen = stage.video.open() } }
        .onDisappear {
            if let videoScreen { stage.video.close(videoScreen) }
            videoScreen = nil
        }
        .accessibilityElement()
        .accessibilityLabel("Pantalla para el público")
    }

    // MARK: - Scene

    @ViewBuilder
    private func scene(_ frame: StageFrame, settings: StageController.Settings) -> some View {
        switch settings.scene {
        case .visuals:
            EmptyView()
        case .photos:
            PhotoWall(urls: stage.photoURLs, moment: frame.moment)
        case .camera:
            CameraScene(feed: stage.camera, usesFront: settings.usesFrontCamera)
                // The picture breathes with the beat.
                .scaleEffect(1 + 0.02 * Self.pulse(frame.moment))
                .overlay {
                    Rectangle()
                        .fill(frame.tint.opacity(0.12 + 0.1 * Self.pulse(frame.moment)))
                        .blendMode(.plusLighter)
                }
        }
    }

    /// 1 on the beat, falling to 0 before the next.
    static func pulse(_ moment: StageMoment) -> Double {
        guard moment.hasBeat else { return 0 }
        let remaining = 1 - moment.beatPhase
        return remaining * remaining
    }

    // MARK: - Texts

    /// The numbers that count the last four beats before a drop.
    @ViewBuilder
    private func dropCountdown(_ frame: StageFrame, unit: CGFloat) -> some View {
        if frame.isPlaying, let beats = frame.moment.beatsToDrop, beats > 0, beats <= 4 {
            let number = Int(beats.rounded(.up))
            Text("\(number)")
                .font(.system(size: unit * 46, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: frame.tint, radius: unit * 3)
                .scaleEffect(0.8 + 0.5 * Self.pulse(frame.moment))
                .opacity(0.35 + 0.65 * Self.pulse(frame.moment))
        }
    }

    @ViewBuilder
    private func texts(
        _ frame: StageFrame, settings: StageController.Settings, special: Special, unit: CGFloat
    ) -> some View {
        if let text = special.text {
            VStack(spacing: unit * 2) {
                Text(text)
                    .font(.system(size: unit * (special.isNumber ? 50 : 13), weight: .black, design: .rounded))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.4)
                if let detail = special.detail {
                    Text(detail)
                        .font(.system(size: unit * 8, weight: .heavy, design: .rounded))
                        .foregroundStyle(frame.tint)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.4)
                }
            }
            .foregroundStyle(.white)
            .shadow(color: frame.tint, radius: unit * 2.5)
            .padding(unit * 6)
        } else {
            VStack(spacing: 0) {
                if settings.showsTitle {
                    VStack(spacing: unit) {
                        Text(settings.title)
                            .font(.system(size: unit * 7.5, weight: .black, design: .rounded))
                        if !settings.names.isEmpty {
                            Text(settings.names)
                                .font(.system(size: unit * 5.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(frame.tint)
                        }
                    }
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .lineLimit(2)
                    // Leaves the corner free for the guests' code.
                    .padding(.horizontal, unit * 17)
                    .foregroundStyle(.white)
                    .shadow(color: frame.tint.opacity(0.9), radius: unit * CGFloat(0.9 + 0.6 * Self.pulse(frame.moment)))
                }
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    if settings.showsNowPlaying, !stage.guests.hidesNowPlaying { nowPlaying(frame, unit: unit) }
                    Spacer(minLength: 0)
                    if let clock = special.clock {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("FALTAN").font(.system(size: unit * 2, weight: .bold)).tracking(unit * 0.5)
                            Text(clock).font(.system(size: unit * 6, weight: .bold, design: .monospaced))
                        }
                        .foregroundStyle(.white)
                        .shadow(color: frame.tint, radius: unit)
                    }
                }
            }
            .padding(unit * 5)
        }
    }

    @ViewBuilder
    private func nowPlaying(_ frame: StageFrame, unit: CGFloat) -> some View {
        if frame.title != nil || frame.nextTitle != nil {
            VStack(alignment: .leading, spacing: unit * 0.4) {
                if let title = frame.title {
                    Text("AHORA SUENA")
                        .font(.system(size: unit * 1.8, weight: .bold))
                        .tracking(unit * 0.5)
                        .foregroundStyle(frame.tint)
                    Text(title).font(.system(size: unit * 4, weight: .bold, design: .rounded)).lineLimit(1)
                    if let artist = frame.artist {
                        Text(artist).font(.system(size: unit * 2.6, weight: .medium)).opacity(0.8).lineLimit(1)
                    }
                }
                if let next = frame.nextTitle {
                    Text("SIGUIENTE · \(next)")
                        .font(.system(size: unit * 2, weight: .semibold))
                        .opacity(0.75)
                        .lineLimit(1)
                        .padding(.top, unit * 0.6)
                }
            }
            .foregroundStyle(.white)
            .padding(unit * 1.6)
            .background(.black.opacity(0.55), in: Chamfer(cut: unit * 1.5))
            .overlay(Chamfer(cut: unit * 1.5).strokeBorder(frame.tint.opacity(0.7), lineWidth: 1))
            .frame(maxWidth: unit * 90, alignment: .leading)
        }
    }

    // MARK: - Guests

    /// The code to join, the vote in progress and the message on show.
    @ViewBuilder
    private func guestLayer(_ guests: GuestOverlay, frame: StageFrame, unit: CGFloat) -> some View {
        // A photo and a message approved close together are on at once.
        let sharesScreen = guests.photo != nil && guests.message != nil
        ZStack {
            if let code = guests.code {
                VStack(spacing: unit * 0.6) {
                    Image(uiImage: code)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: unit * 15, height: unit * 15)
                        .padding(unit * 0.8)
                        .background(Color.white)
                    Text(guests.caption)
                        .font(.system(size: unit * 1.7, weight: .heavy))
                        .tracking(unit * 0.3)
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }

            if !guests.poll.isEmpty {
                let most = max(guests.poll.map { $0.votes }.max() ?? 0, 1)
                VStack(alignment: .leading, spacing: unit * 1.2) {
                    Text(guests.pollTitle)
                        .font(.system(size: unit * 2, weight: .heavy))
                        .tracking(unit * 0.4)
                        .foregroundStyle(frame.tint)
                    ForEach(Array(guests.poll.enumerated()), id: \.offset) { _, option in
                        VStack(alignment: .leading, spacing: unit * 0.4) {
                            HStack {
                                Text(option.title)
                                    .font(.system(size: unit * 2.8, weight: .bold, design: .rounded))
                                    .lineLimit(1)
                                Spacer(minLength: unit)
                                Text("\(option.votes)")
                                    .font(.system(size: unit * 2.8, weight: .bold, design: .monospaced))
                            }
                            GeometryReader { bar in
                                Rectangle()
                                    .fill(frame.otherTint)
                                    .frame(width: bar.size.width * CGFloat(option.votes) / CGFloat(most))
                            }
                            .frame(height: unit * 1.2)
                            .background(Color.white.opacity(0.12))
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(unit * 2)
                .frame(width: unit * 46)
                .background(.black.opacity(0.6), in: Chamfer(cut: unit * 1.5))
                .overlay(Chamfer(cut: unit * 1.5).strokeBorder(frame.tint.opacity(0.7), lineWidth: 1))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            }

            if let quiz = guests.quiz {
                quizPanel(quiz, frame: frame, unit: unit)
            }

            if let photo = guests.photo {
                VStack(spacing: unit) {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: unit * 70, maxHeight: unit * (sharesScreen ? 46 : 52))
                    if !guests.photoName.isEmpty {
                        Text(guests.photoName)
                            .font(.system(size: unit * 2.6, weight: .semibold, design: .rounded))
                            .foregroundStyle(.black)
                    }
                }
                .padding(unit * 1.4)
                .background(Color.white)
                .shadow(color: frame.tint.opacity(0.8), radius: unit * 2.5)
                .rotationEffect(.degrees(-2))
                // With a message on at the same time, the photo moves up and
                // the message goes underneath instead of on top of it.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sharesScreen ? .top : .center)
            }

            if let message = guests.message {
                VStack(spacing: unit * 0.8) {
                    Text(message.text)
                        .font(.system(size: unit * (sharesScreen ? 4 : 5), weight: .heavy, design: .rounded))
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.5)
                        .lineLimit(sharesScreen ? 2 : 3)
                    if !message.name.isEmpty {
                        Text("— \(message.name)")
                            .font(.system(size: unit * 3, weight: .semibold, design: .rounded))
                            .foregroundStyle(frame.tint)
                    }
                }
                .foregroundStyle(.white)
                .padding(unit * (sharesScreen ? 1.6 : 2.5))
                .frame(maxWidth: unit * 110)
                .background(.black.opacity(0.7), in: Chamfer(cut: unit * 2))
                .overlay(Chamfer(cut: unit * 2).strokeBorder(frame.otherTint, lineWidth: 2))
                .shadow(color: frame.otherTint.opacity(0.7), radius: unit * 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sharesScreen ? .bottom : .center)
            }
        }
        .padding(unit * 4)
    }

    /// "Name that tune": the options while guests answer, then the right
    /// one and the best players.
    private func quizPanel(_ quiz: GuestOverlay.Quiz, frame: StageFrame, unit: CGFloat) -> some View {
        let left = max(Int(quiz.closes.timeIntervalSince(frame.date).rounded(.up)), 0)
        return VStack(alignment: .leading, spacing: unit * 1.1) {
            HStack(alignment: .firstTextBaseline) {
                Text("¿QUÉ CANCIÓN SUENA?")
                    .font(.system(size: unit * 2.6, weight: .heavy))
                    .tracking(unit * 0.4)
                    .foregroundStyle(frame.tint)
                Spacer(minLength: unit)
                if quiz.correct == nil {
                    Text("\(left)")
                        .font(.system(size: unit * 5, weight: .heavy, design: .monospaced))
                        .foregroundStyle(left <= 5 ? Neon.red : .white)
                }
            }
            ForEach(Array(quiz.options.enumerated()), id: \.offset) { index, title in
                let isRight = quiz.correct == index
                HStack(spacing: unit * 1.2) {
                    Text(["A", "B", "C", "D"][index % 4])
                        .font(.system(size: unit * 2.8, weight: .heavy, design: .monospaced))
                        .foregroundStyle(frame.otherTint)
                    Text(title)
                        .font(.system(size: unit * 2.8, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, unit * 1.4)
                .padding(.vertical, unit * 0.9)
                .background(isRight ? Neon.lime.opacity(0.35) : Color.white.opacity(0.08))
                .opacity(quiz.correct == nil || isRight ? 1 : 0.45)
            }
            if quiz.correct == nil {
                Text(quiz.answers == 1 ? String(localized: "1 respuesta") : String(localized: "\(quiz.answers) respuestas"))
                    .font(.system(size: unit * 2, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
            } else {
                ForEach(Array(quiz.scores.enumerated()), id: \.offset) { place, score in
                    HStack {
                        Text("\(place + 1). \(score.name)")
                            .font(.system(size: unit * 2.4, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        Spacer(minLength: unit)
                        Text("\(score.points)")
                            .font(.system(size: unit * 2.4, weight: .bold, design: .monospaced))
                            .foregroundStyle(frame.tint)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(unit * 2.2)
        .frame(width: unit * 70)
        .background(.black.opacity(0.72), in: Chamfer(cut: unit * 1.8))
        .overlay(Chamfer(cut: unit * 1.8).strokeBorder(frame.tint.opacity(0.8), lineWidth: 2))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: - Sing-along

    /// The words being sung, lighting up as the line goes by.
    private func lyricLine(_ lyric: Lyrics.Moment, frame: StageFrame, size: CGFloat) -> some View {
        let words = Text(lyric.current)
            .font(.system(size: size, weight: .heavy, design: .rounded))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.4)
        return words
            .foregroundStyle(.white)
            .overlay {
                words
                    .foregroundStyle(frame.tint)
                    .mask(alignment: .leading) {
                        GeometryReader { area in
                            Rectangle().frame(width: area.size.width * min(max(lyric.progress, 0), 1))
                        }
                    }
            }
            .shadow(color: .black.opacity(0.9), radius: size * 0.12)
    }

    /// "El coro es tuyo": the warning, the cut with the words and the
    /// crowd's level, and the result.
    private func chorusLayer(
        _ frame: StageFrame, show: StageController.ChorusShow?, result: StageController.ChorusResult?, unit: CGFloat
    ) -> some View {
        var headline = ""
        var detail: String?
        var count: Int?
        var isSinging = false
        func side(_ turn: Int) -> String? {
            guard let show, show.sides.indices.contains(turn) else { return nil }
            return show.sides[turn]
        }
        switch frame.chorus {
        case .warning(let turn, let beatsLeft)?:
            headline = side(turn).map { String(localized: "PREPÁRATE, \($0.uppercased())") } ?? String(localized: "¡PREPÁRENSE PARA CANTAR!")
            if beatsLeft <= 4 { count = max(Int(beatsLeft.rounded(.up)), 1) }
        case .singing(let turn, _)?:
            headline = side(turn).map { String(localized: "¡CANTA, \($0.uppercased())!") } ?? String(localized: "¡AHORA TODOS!")
            isSinging = true
        case .playing(let turn)?:
            headline = side(turn).map { String(localized: "AHORA LE TOCA A \($0.uppercased())") } ?? ""
        case .finished?, nil:
            if let result {
                headline = result.title
                if result.isRecord, result.scores.count == 2 { detail = String(localized: "¡Y récord de la noche!") }
            }
        }
        let level = show?.level ?? 0
        let scores = frame.chorus == nil ? result?.scores ?? [] : []

        return VStack(spacing: unit * 2.5) {
            Text(headline)
                .font(.system(size: unit * (isSinging ? 6 : 7.5), weight: .black, design: .rounded))
                .tracking(unit * 0.3)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.4)
                .lineLimit(2)
                .foregroundStyle(isSinging ? frame.otherTint : .white)
                .shadow(color: frame.tint.opacity(0.9), radius: unit * 2)
            if let count {
                Text("\(count)")
                    .font(.system(size: unit * 26, weight: .black, design: .rounded))
                    .foregroundStyle(frame.tint)
                    .shadow(color: frame.tint, radius: unit * 3)
            }
            if isSinging, let lyric = frame.lyric {
                lyricLine(lyric, frame: frame, size: unit * 9)
            }
            if isSinging, show?.measures == true {
                // How loud the room is singing, live.
                GeometryReader { bar in
                    Rectangle()
                        .fill(LinearGradient(colors: [frame.tint, frame.otherTint, .white], startPoint: .leading, endPoint: .trailing))
                        .frame(width: bar.size.width * level)
                }
                .frame(width: unit * 90, height: unit * 5)
                .background(Color.white.opacity(0.14))
                .overlay(Rectangle().strokeBorder(.white.opacity(0.6), lineWidth: 1))
            }
            if let detail {
                Text(detail)
                    .font(.system(size: unit * 4, weight: .bold, design: .rounded))
                    .foregroundStyle(frame.tint)
            }
            ForEach(Array(scores.enumerated()), id: \.offset) { _, score in
                HStack(spacing: unit * 2) {
                    if !score.name.isEmpty {
                        Text(score.name)
                            .font(.system(size: unit * 4.5, weight: .bold, design: .rounded))
                            .lineLimit(1)
                    }
                    Text("\(score.points)")
                        .font(.system(size: unit * (score.name.isEmpty ? 16 : 6), weight: .black, design: .monospaced))
                        .foregroundStyle(frame.tint)
                }
                .foregroundStyle(.white)
            }
        }
        .padding(unit * 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(isSinging ? 0.55 : 0.4))
    }

    // MARK: - Special moments

    /// What a special moment puts on screen, if one is on.
    struct Special {
        /// Replaces the event's texts while set.
        var text: String?
        var detail: String?
        /// `text` is a count: draw it huge.
        var isNumber = false
        /// Time left to midnight, when it is worth showing.
        var clock: String?
        /// 0 when nothing is being celebrated; otherwise seconds since the
        /// celebration started, to move the confetti and fireworks.
        var celebration: Double = 0
    }

    private static func special(stage: StageController, date: Date) -> Special {
        var special = Special()
        let settings = stage.settings

        if let moment = stage.activeMoment {
            let elapsed = max(date.timeIntervalSince(stage.momentStart), 0)
            switch moment {
            case .cake:
                special.text = settings.template == .birthday ? String(localized: "¡Feliz cumpleaños!") : settings.title
                special.detail = settings.names.isEmpty ? nil : settings.names
                special.celebration = elapsed + 0.01
            case .toast:
                special.text = String(localized: "¡Salud!")
                special.detail = settings.names.isEmpty ? nil : settings.names
                special.celebration = elapsed + 0.01
            case .countdown:
                let left = StageController.countdownSeconds - elapsed
                if left > 0 {
                    special.text = "\(Int(left.rounded(.up)))"
                    special.isNumber = true
                } else {
                    special.text = String(localized: "¡Ya!")
                    special.detail = settings.names.isEmpty ? nil : settings.names
                    special.celebration = -left + 0.01
                }
            case .midnight:
                special.text = String(localized: "¡Feliz \(stage.newYear)!")
                special.detail = settings.names.isEmpty ? nil : settings.names
                special.celebration = elapsed + 0.01
            }
            return special
        }

        // Fin de año: a clock in the last hour, and the last ten seconds huge.
        if settings.template == .newYear, settings.countsToMidnight {
            let left = stage.midnight.timeIntervalSince(date)
            if left > 0, left <= 10 {
                special.text = "\(Int(left.rounded(.up)))"
                special.isNumber = true
            } else if left > 10, left <= 3_600 {
                let whole = Int(left.rounded(.up))
                special.clock = String(format: "%02d:%02d", whole / 60, whole % 60)
            }
        }
        return special
    }
}

// MARK: - Visuals

/// The moving light behind everything. Three looks that take turns, phrase
/// by phrase, plus what happens around a drop.
enum StageVisuals {
    static func draw(
        _ context: inout GraphicsContext, size: CGSize, frame: StageFrame,
        quiet: Bool, countdown: Bool, confetti: Bool, celebration: Double
    ) {
        guard size.width > 10, size.height > 10 else { return }
        let moment = frame.moment
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let reach = hypot(size.width, size.height) / 2
        let pulse = StageScreen.pulse(moment)
        // Over photos or the camera the light stays in the background.
        let strength = quiet ? 0.4 : 1.0

        // A glow of the leading deck's colour that swells with every beat.
        context.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [frame.tint.opacity((0.16 + 0.2 * pulse) * strength), .clear]),
                center: center, startRadius: 0, endRadius: reach * CGFloat(0.7 + 0.15 * pulse)
            )
        )

        if frame.isPlaying, moment.hasBeat {
            var light = context
            light.opacity = strength
            light.addFilter(.shadow(color: frame.tint.opacity(0.6), radius: size.height * 0.012))
            switch moment.phraseIndex % 3 {
            case 0: tunnel(&light, size: size, frame: frame)
            case 1: horizon(&light, size: size, frame: frame)
            default: orbits(&light, size: size, frame: frame)
            }
        } else if !quiet {
            // Nothing playing: a slow ring, so the screen is never dead.
            let seconds = frame.date.timeIntervalSinceReferenceDate
            let breathe = 0.5 + 0.5 * sin(seconds * 0.8)
            context.stroke(
                circle(center, size.height * CGFloat(0.22 + 0.02 * breathe)),
                with: .color(frame.tint.opacity(0.35 + 0.3 * breathe)), lineWidth: 3
            )
        }

        // Building up: the screen darkens and a ring closes in on the centre.
        if countdown, frame.isPlaying, let beats = moment.beatsToDrop, beats > 0, beats <= 16 {
            let tension = 1 - beats / 16
            context.fill(
                Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.55 * tension))
            )
            context.stroke(
                circle(center, reach * CGFloat(beats / 16)),
                with: .color(.white.opacity(0.25 + 0.6 * tension)), lineWidth: 2 + 4 * CGFloat(tension)
            )
        }

        // The drop: a flash, then a burst that flies outwards.
        if frame.isPlaying, let since = moment.beatsSinceDrop, since < 8 {
            if since < 1 {
                let flash = (1 - since) * (1 - since)
                context.fill(
                    Path(CGRect(origin: .zero, size: size)), with: .color(.white.opacity(0.85 * flash * strength))
                )
            }
            burst(&context, size: size, progress: since / 8, colors: [frame.tint, frame.otherTint, .white])
            if confetti { fall(&context, size: size, seconds: since * 0.5) }
        }

        if celebration > 0 {
            fall(&context, size: size, seconds: celebration)
            // Fireworks: a new burst every second and a half, in turn.
            let period = 1.5
            let index = Int(celebration / period)
            let progress = (celebration - Double(index) * period) / period
            var shifted = context
            shifted.translateBy(
                x: CGFloat(noise(index, 5) - 0.5) * size.width * 0.5,
                y: CGFloat(noise(index, 6) - 0.5) * size.height * 0.35
            )
            burst(&shifted, size: size, progress: progress, colors: [Neon.amber, Neon.magenta, Neon.cyan, .white])
        }
    }

    /// Rings that fly towards the viewer, one per beat, around the sound.
    private static func tunnel(_ context: inout GraphicsContext, size: CGSize, frame: StageFrame) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let reach = hypot(size.width, size.height) / 2
        let travel = frame.moment.beat - frame.moment.beat.rounded(.down)
        let rings = 7
        for ring in 0..<rings {
            let depth = (Double(ring) + travel) / Double(rings)
            let radius = reach * CGFloat(depth * depth)
            let color = ring % 2 == 0 ? frame.tint : frame.otherTint
            context.stroke(
                circle(center, radius), with: .color(color.opacity(0.9 * (1 - depth) + 0.1)),
                lineWidth: 1.5 + 7 * CGFloat(depth)
            )
        }
        rays(&context, center: center, radius: size.height * 0.2, length: size.height * 0.16, frame: frame)
    }

    /// The sound as a skyline over a floor of lines that rush forward.
    private static func horizon(_ context: inout GraphicsContext, size: CGSize, frame: StageFrame) {
        let middle = size.height * 0.56
        let count = max(frame.rays.count, 1)
        let step = size.width / CGFloat(count)
        var bars = Path()
        for (index, level) in frame.rays.enumerated() {
            let height = size.height * CGFloat(0.02 + 0.34 * level)
            bars.addRect(CGRect(
                x: CGFloat(index) * step + step * 0.15, y: middle - height, width: step * 0.7, height: height
            ))
        }
        context.fill(bars, with: .linearGradient(
            Gradient(colors: [frame.otherTint, frame.tint]),
            startPoint: CGPoint(x: 0, y: middle - size.height * 0.36), endPoint: CGPoint(x: 0, y: middle)
        ))

        var floor = Path()
        let travel = frame.moment.beat - frame.moment.beat.rounded(.down)
        for line in 0..<9 {
            let depth = (Double(line) + travel) / 9
            let y = middle + (size.height - middle) * CGFloat(depth * depth)
            floor.move(to: CGPoint(x: 0, y: y))
            floor.addLine(to: CGPoint(x: size.width, y: y))
        }
        for line in -8...8 {
            let x = size.width / 2 + CGFloat(line) * size.width * 0.035
            floor.move(to: CGPoint(x: x, y: middle))
            floor.addLine(to: CGPoint(x: size.width / 2 + CGFloat(line) * size.width * 0.16, y: size.height))
        }
        context.stroke(floor, with: .color(frame.tint.opacity(0.7)), lineWidth: 1.5)
    }

    /// Three curves that weave around each other and swell on the beat.
    private static func orbits(_ context: inout GraphicsContext, size: CGSize, frame: StageFrame) {
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let pulse = StageScreen.pulse(frame.moment)
        let turn = frame.moment.beat * 0.2
        let colors = [frame.tint, frame.otherTint, Color.white]
        for curve in 0..<3 {
            let a = Double(2 + curve)
            let b = Double(3 + curve)
            let width = size.width * CGFloat(0.3 + 0.05 * Double(curve) + 0.03 * pulse)
            let height = size.height * CGFloat(0.3 + 0.04 * Double(curve) + 0.03 * pulse)
            var path = Path()
            let steps = 220
            for step in 0...steps {
                let t = Double(step) / Double(steps) * 2 * Double.pi
                let point = CGPoint(
                    x: center.x + width * CGFloat(sin(a * t + turn + Double(curve))),
                    y: center.y + height * CGFloat(sin(b * t))
                )
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            context.stroke(path, with: .color(colors[curve].opacity(curve == 2 ? 0.45 : 0.85)), lineWidth: 2.5)
        }
        rays(&context, center: center, radius: size.height * 0.1, length: size.height * 0.1, frame: frame)
    }

    /// The sound around the playhead, as rays around a circle.
    private static func rays(
        _ context: inout GraphicsContext, center: CGPoint, radius: CGFloat, length: CGFloat, frame: StageFrame
    ) {
        let count = max(frame.rays.count, 1)
        var path = Path()
        for (index, level) in frame.rays.enumerated() {
            let angle = Double(index) / Double(count) * 2 * Double.pi - Double.pi / 2
            let outer = radius + length * CGFloat(0.08 + 0.92 * level)
            path.move(to: point(center, radius, angle))
            path.addLine(to: point(center, outer, angle))
        }
        context.stroke(path, with: .color(.white.opacity(0.9)), lineWidth: max(radius * 0.035, 2))
    }

    /// Sparks flying out from the centre; `progress` runs from 0 to 1.
    private static func burst(_ context: inout GraphicsContext, size: CGSize, progress: Double, colors: [Color]) {
        guard progress >= 0, progress < 1, !colors.isEmpty else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        // Fast at first, then slowing, like something thrown.
        let flown = 1 - (1 - progress) * (1 - progress)
        let fade = 1 - progress
        for spark in 0..<90 {
            let angle = noise(spark, 1) * 2 * Double.pi
            let speed = 0.25 + 0.75 * noise(spark, 2)
            let distance = size.height * CGFloat(0.75 * speed * flown)
            let at = point(center, distance, angle)
            let side = size.height * CGFloat(0.004 + 0.008 * noise(spark, 3))
            context.fill(
                Path(ellipseIn: CGRect(x: at.x - side, y: at.y - side, width: side * 2, height: side * 2)),
                with: .color(colors[spark % colors.count].opacity(fade))
            )
        }
    }

    /// Confetti falling from the top; `seconds` is how long it has been falling.
    private static func fall(_ context: inout GraphicsContext, size: CGSize, seconds: Double) {
        let colors = [Neon.amber, Neon.magenta, Neon.cyan, Neon.lime, Color.white, Neon.red]
        for piece in 0..<150 {
            // Each piece starts at its own moment and falls at its own speed.
            let delay = noise(piece, 7) * 3
            let time = seconds - delay
            guard time > 0 else { continue }
            let speed = 0.16 + 0.2 * noise(piece, 8)
            let fallen = (time * speed).truncatingRemainder(dividingBy: 1.15)
            let x = noise(piece, 9) * Double(size.width) + sin(time * 2.2 + Double(piece)) * Double(size.width) * 0.012
            let y = (fallen - 0.08) * Double(size.height)
            let width = Double(size.height) * (0.008 + 0.006 * noise(piece, 10))
            // Turning over as it falls.
            let height = width * 1.7 * abs(cos(time * 4 + Double(piece)))
            context.fill(
                Path(CGRect(x: x, y: y, width: width, height: max(height, 1))),
                with: .color(colors[piece % colors.count])
            )
        }
    }

    /// A repeatable value from 0 to 1 for item `index`.
    private static func noise(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index) * 12.9898 + Double(salt) * 78.233) * 43_758.5453
        return value - value.rounded(.down)
    }

    private static func point(_ center: CGPoint, _ radius: CGFloat, _ angle: Double) -> CGPoint {
        CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
    }

    private static func circle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
    }
}

// MARK: - Photo wall

/// The event's photos, one per phrase, zooming slowly and cutting on the beat.
private struct PhotoWall: View {
    let urls: [URL]
    let moment: StageMoment

    @State private var image: UIImage?
    @State private var shown = -1

    /// Which photo is on: a new one every phrase, or every eight seconds
    /// when there is no music to follow.
    private var index: Int {
        guard !urls.isEmpty else { return -1 }
        let step = moment.hasBeat ? moment.phraseIndex : Int(Date().timeIntervalSinceReferenceDate / 8)
        return ((step % urls.count) + urls.count) % urls.count
    }

    var body: some View {
        // Zooms in through the phrase, and jumps a little on every beat.
        let through = moment.hasBeat
            ? (moment.beat / Double(TrackStructure.blockBeats)).truncatingRemainder(dividingBy: 1)
            : 0
        let zoom = 1.04 + 0.1 * max(through, 0) + 0.015 * StageScreen.pulse(moment)

        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(zoom)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .overlay(Color.black.opacity(0.25))
            } else {
                Text(urls.isEmpty ? String(localized: "Elige las fotos en la app") : "")
                    .font(.title)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .task(id: index) { await load(index) }
    }

    private func load(_ index: Int) async {
        guard index >= 0, index < urls.count, index != shown else { return }
        let url = urls[index]
        let loaded = await Task.detached(priority: .userInitiated) { UIImage(contentsOfFile: url.path) }.value
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            image = loaded
            shown = index
        }
    }
}

// MARK: - Camera

/// The dance floor, live from the iPad's camera.
private struct CameraScene: View {
    /// Shared, so the preview on the iPad and the big screen show one camera.
    let feed: CameraFeed
    let usesFront: Bool

    var body: some View {
        ZStack {
            CameraPreview(feed: feed)
            if let problem = feed.problem {
                Text(problem)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
        .task(id: usesFront) { await feed.start(front: usesFront) }
        .onAppear { feed.addViewer() }
        .onDisappear { feed.removeViewer() }
    }
}

/// Owns the camera. Video only: it never touches the audio session.
@MainActor
@Observable
final class CameraFeed {
    private(set) var problem: String?
    @ObservationIgnored let session = AVCaptureSession()
    @ObservationIgnored private(set) var device: AVCaptureDevice?
    @ObservationIgnored private var viewers = 0

    func addViewer() {
        viewers += 1
    }

    /// Turns the camera off once nothing is showing it.
    func removeViewer() {
        viewers = max(viewers - 1, 0)
        if viewers == 0 { stop() }
    }

    func start(front: Bool) async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            problem = String(localized: "Sin permiso para la cámara.\nActívalo en Ajustes → EduMosQ.")
            return
        }
        guard let camera = AVCaptureDevice.default(
            .builtInWideAngleCamera, for: .video, position: front ? .front : .back
        ), let input = try? AVCaptureDeviceInput(device: camera) else {
            problem = String(localized: "Este dispositivo no tiene esa cámara.")
            return
        }
        session.beginConfiguration()
        session.automaticallyConfiguresApplicationAudioSession = false
        session.inputs.forEach { session.removeInput($0) }
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            problem = String(localized: "No se pudo abrir la cámara.")
            return
        }
        session.addInput(input)
        session.commitConfiguration()
        device = camera
        problem = nil

        // Starting blocks for a moment: keep it off the main thread.
        let running = self.session
        await Task.detached(priority: .userInitiated) {
            if !running.isRunning { running.startRunning() }
        }.value
    }

    func stop() {
        let running = self.session
        Task.detached(priority: .utility) {
            if running.isRunning { running.stopRunning() }
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let feed: CameraFeed

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = feed.session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        view.device = feed.device
        view.setNeedsLayout()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

        var previewLayer: AVCaptureVideoPreviewLayer {
            // The layer class is set above, so this cast cannot fail.
            layer as! AVCaptureVideoPreviewLayer
        }

        var device: AVCaptureDevice?

        override func layoutSubviews() {
            super.layoutSubviews()
            // Keep the horizon level however the iPad is turned.
            guard let device, let connection = previewLayer.connection else { return }
            let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
        }
    }
}
