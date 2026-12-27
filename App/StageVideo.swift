import AudioEngine
import AVFoundation
import SwiftUI
import UIKit

/// The picture of one music video, kept in step with the deck that plays its
/// sound. The player is silent: what is heard always comes from the deck.
@MainActor
final class VideoFollower {
    let player = AVPlayer()
    private var url: URL?
    private var hasPicture = false
    private var silenced = false
    private var isSeeking = false
    /// How long a jump takes on this file, to land where the deck will be.
    private var seekCost = 0.15

    init() {
        player.isMuted = true
        // The television shows the app's own window, not this player.
        player.allowsExternalPlayback = false
        player.usesExternalPlaybackWhileExternalScreenIsActive = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        player.preventsDisplaySleepDuringVideoPlayback = false
    }

    /// There is a picture to show right now.
    var isReady: Bool {
        hasPicture && player.currentItem?.status == .readyToPlay
    }

    /// Changes the file; `nil` for a deck without a video.
    func show(_ url: URL?) {
        guard url != self.url else { return }
        self.url = url
        hasPicture = false
        silenced = false
        player.replaceCurrentItem(with: nil)
        guard let url else { return }
        let asset = AVURLAsset(url: url)
        Task {
            let pictures = (try? await asset.loadTracks(withMediaType: .video)) ?? []
            guard self.url == url, !pictures.isEmpty else { return }
            player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
            hasPicture = true
        }
    }

    /// Brings the picture to where the deck is. `rate` is the deck's speed
    /// and `moving` whether it runs by itself (not paused, not under a hand).
    func follow(position: TimeInterval, rate: Double, moving: Bool) {
        guard isReady, let item = player.currentItem else { return }
        if !silenced {
            // Its sound is never used: do not even decode it.
            for track in item.tracks where track.assetTrack?.mediaType == .audio { track.isEnabled = false }
            silenced = true
        }
        var target = max(position, 0)
        let length = item.duration.seconds
        if length.isFinite, length > 0.1 { target = min(target, length - 0.05) }
        let drift = player.currentTime().seconds - target

        if moving {
            if abs(drift) > 0.25 {
                seek(to: target, lead: rate, tolerance: 0.04)
            }
            // Small differences are made up by running a touch faster or slower.
            let nudge = isSeeking || abs(drift) < 0.02 ? 0 : min(max(drift, -0.15), 0.15)
            let wanted = Float(max(rate - nudge, 0.1))
            if abs(player.rate - wanted) > 0.01 { player.rate = wanted }
        } else {
            if player.rate != 0 { player.rate = 0 }
            if abs(drift) > 0.04 { seek(to: target, lead: 0, tolerance: 0.08) }
        }
    }

    private func seek(to seconds: TimeInterval, lead rate: Double, tolerance: TimeInterval) {
        guard !isSeeking else { return }
        isSeeking = true
        let started = Date()
        let time = CMTime(seconds: seconds + rate * seekCost, preferredTimescale: 600)
        let slack = CMTime(seconds: tolerance, preferredTimescale: 600)
        Task {
            let finished = await player.seek(to: time, toleranceBefore: slack, toleranceAfter: slack)
            if finished {
                let cost = min(Date().timeIntervalSince(started), 0.6)
                seekCost = 0.7 * seekCost + 0.3 * cost
            }
            isSeeking = false
        }
    }
}

/// Shows the music videos of the decks on the screen for the audience, mixed
/// with the crossfader like the sound.
@MainActor
@Observable
final class VideoController {
    /// One place where the show is drawn: the television, or a preview.
    @MainActor
    final class Screen {
        /// One per deck, made only when that deck gets a video: a screen
        /// that shows none carries no player at all.
        fileprivate(set) var followers: [VideoFollower?] = [nil, nil]
        /// Seconds this screen shows its picture late.
        var ahead: TimeInterval = 0
    }

    var isOn = UserDefaults.standard.object(forKey: "stageShowsVideos") as? Bool ?? true {
        didSet { UserDefaults.standard.set(isOn, forKey: "stageShowsVideos") }
    }

    /// The picture pulses and takes colour with the beat.
    var addsEffects = UserDefaults.standard.object(forKey: "stageVideoEffects") as? Bool ?? true {
        didSet { UserDefaults.standard.set(addsEffects, forKey: "stageVideoEffects") }
    }

    @ObservationIgnored private weak var mixer: MixerEngine?
    @ObservationIgnored private weak var library: LibraryModel?
    @ObservationIgnored private var screens: [Screen] = []
    @ObservationIgnored private var timer: Timer?

    func attach(mixer: MixerEngine, library: LibraryModel) {
        self.mixer = mixer
        self.library = library
    }

    func open() -> Screen {
        let screen = Screen()
        screens.append(screen)
        if timer == nil {
            let timer = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        return screen
    }

    func close(_ screen: Screen) {
        screen.followers.forEach { $0?.show(nil) }
        screen.followers = [nil, nil]
        screens.removeAll { $0 === screen }
        if screens.isEmpty {
            timer?.invalidate()
            timer = nil
        }
    }

    private func tick() {
        guard let mixer, mixer.decks.count == 2 else { return }
        for deck in mixer.decks {
            let url = isOn && deck.hasTrack ? library?.videoURL(onDeck: deck.index) : nil
            let rate = Double(deck.tempoRatio)
            let position = deck.livePosition()
            for screen in screens {
                if screen.followers[deck.index] == nil, url != nil {
                    screen.followers[deck.index] = VideoFollower()
                }
                guard let follower = screen.followers[deck.index] else { continue }
                follower.show(url)
                if url == nil {
                    // The video left the deck: its player goes with it.
                    screen.followers[deck.index] = nil
                    continue
                }
                follower.follow(
                    position: position + screen.ahead * rate, rate: rate,
                    moving: deck.isPlaying && !deck.isScratching
                )
            }
        }
    }

    /// How much of the picture belongs to each deck's video, 0…1. They add
    /// up to less than 1 when a deck that sounds has no video.
    /// `ahead` is how late that screen shows its picture, in seconds.
    func shares(on screen: Screen, ahead: TimeInterval) -> [Double] {
        screen.ahead = ahead
        guard isOn, let mixer, mixer.decks.count == 2 else { return [0, 0] }
        let weights = mixer.decks.map { deck -> Double in
            guard deck.isPlaying, deck.hasTrack else { return 0 }
            let side = deck.index == 0 ? mixer.crossfader : -mixer.crossfader
            return VideoController.weight(fader: Double(deck.faderPosition), crossfaderAway: Double(side))
        }
        return VideoController.shares(weights: weights, ready: screen.followers.map { $0?.isReady ?? false })
    }

    /// How much a deck counts: its fader, and the crossfader once it moves
    /// past the middle towards the other deck (`crossfaderAway` above 0).
    nonisolated static func weight(fader: Double, crossfaderAway: Double) -> Double {
        min(max(fader, 0), 1) * (1 - min(max(crossfaderAway, 0), 1))
    }

    nonisolated static func shares(weights: [Double], ready: [Bool]) -> [Double] {
        let total = weights.reduce(0, +)
        guard total > 0 else { return weights.map { _ in 0 } }
        return zip(weights, ready).map { weight, isReady in isReady ? weight / total : 0 }
    }
}

/// The two videos on top of each other, each with its share of the picture.
struct VideoMix: View {
    let screen: VideoController.Screen
    let shares: [Double]

    var body: some View {
        // The second lies over the first, so the first needs more than its
        // share of what the second lets through.
        let second = shares[1]
        let first = second < 1 ? min(shares[0] / (1 - second), 1) : 0
        ZStack {
            layer(0).opacity(first)
            layer(1).opacity(second)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func layer(_ index: Int) -> some View {
        ZStack {
            if let follower = screen.followers[index] {
                Color.black
                PlayerPicture(player: follower.player)
            }
        }
    }
}

private struct PlayerPicture: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PictureView {
        let view = PictureView()
        view.pictureLayer.videoGravity = .resizeAspect
        view.pictureLayer.player = player
        return view
    }

    func updateUIView(_ view: PictureView, context: Context) {
        if view.pictureLayer.player !== player { view.pictureLayer.player = player }
    }

    final class PictureView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }

        var pictureLayer: AVPlayerLayer {
            // The layer class is set above, so this cast cannot fail.
            layer as! AVPlayerLayer
        }
    }
}
