import AVFoundation

@MainActor
final class ChatVoiceRecorder: NSObject, AVAudioRecorderDelegate {
    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var onFinish: ((Result<ChatAttachment, Error>) -> Void)?

    enum Issue: LocalizedError {
        case permission, recording, empty
        var errorDescription: String? {
            switch self {
            case .permission: return "Разрешите микрофон в настройках iOS."
            case .recording: return "Не удалось записать голосовое сообщение."
            case .empty: return "Запись получилась слишком короткой."
            }
        }
    }

    func start(onFinish: @escaping (Result<ChatAttachment, Error>) -> Void) async throws {
        let session = AVAudioSession.sharedInstance()
        let allowed = await withCheckedContinuation { continuation in
            session.requestRecordPermission { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard allowed else { throw Issue.permission }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        try session.setCategory(.playAndRecord, mode: .default, options: .defaultToSpeaker)
        try session.setActive(true)
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
                AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.delegate = self
            guard recorder.record(forDuration: 60) else { throw Issue.recording }
            self.recordingURL = url
            self.recorder = recorder
            self.onFinish = onFinish
        } catch {
            try? FileManager.default.removeItem(at: url)
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    func stop() { recorder?.stop() }

    func cancel() {
        recorder?.delegate = nil
        recorder?.stop()
        cleanup()
    }

    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let url = recorder.url
        Task { @MainActor in
            guard self.recordingURL == url, let finish = self.onFinish else { return }
            let result = Result {
                guard flag else { throw Issue.recording }
                let data = try Data(contentsOf: url)
                guard data.count >= 4096 else { throw Issue.empty }
                return ChatAttachment(name: "Голосовое сообщение", kind: .audio, data: data)
            }
            self.cleanup()
            finish(result)
        }
    }

    private func cleanup() {
        if let recordingURL {
            try? FileManager.default.removeItem(at: recordingURL)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        recordingURL = nil
        recorder = nil
        onFinish = nil
    }
}
