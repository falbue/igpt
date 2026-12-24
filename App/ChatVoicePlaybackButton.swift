import AVFoundation
import UIKit

@MainActor
final class ChatVoicePlaybackButton: UIButton, AVAudioPlayerDelegate {
    private let recording: Data
    private var player: AVAudioPlayer?
    private static weak var current: ChatVoicePlaybackButton?

    init(recording: Data) {
        self.recording = recording
        super.init(frame: .zero)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        showPlaying(false)
        addTarget(self, action: #selector(toggle), for: .touchUpInside)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { return nil }

    static func stopCurrent() { current?.stop() }

    @objc private func toggle() {
        if player?.isPlaying == true {
            stop()
            return
        }
        Self.stopCurrent()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback)
            try session.setActive(true)
            let player = try AVAudioPlayer(data: recording)
            player.delegate = self
            self.player = player
            Self.current = self
            showPlaying(player.play())
        } catch {
            stop()
            accessibilityHint = "Не удалось воспроизвести запись."
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() }
    }

    private func stop() {
        if player != nil {
            player?.stop()
            player = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        if Self.current === self { Self.current = nil }
        showPlaying(false)
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            if self.player?.isPlaying == false { self.stop() }
        }
    }

    private func showPlaying(_ playing: Bool) {
        var config = UIButton.Configuration.tinted()
        config.image = UIImage(systemName: playing ? "stop.fill" : "play.fill")
        config.imagePadding = 6
        config.title = playing ? "Остановить" : "Голосовое"
        configuration = config
        accessibilityLabel = playing ? "Остановить воспроизведение" : "Прослушать голосовое сообщение"
    }
}
