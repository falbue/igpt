import AVFoundation
import Markdown
import NaturalLanguage
import Vision

enum PhotoText {
    static func recognize(_ photo: ChatAttachment) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        let available = try request.supportedRecognitionLanguages()
        let languages = ["ru-RU", "en-US"].filter { available.contains($0) }
        if !languages.isEmpty { request.recognitionLanguages = languages }
        try VNImageRequestHandler(data: photo.data, options: [:]).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}

final class ChatSpeech: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    var onChange: ((Bool) -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    private func spoken(_ node: Markup) -> String {
        if let code = node as? CodeBlock {
            return code.language == "mermaid" ? "Диаграмма.".igpt : "Блок кода.".igpt
        }
        if node is HTMLBlock { return "" }
        if let readable = node as? PlainTextConvertibleMarkup { return readable.plainText }
        return node.children.map { spoken($0) }.joined(separator: " ")
    }

    func read(_ source: String) {
        stop()
        let text = spoken(Document(parsing: source)).trimmingCharacters(in: .whitespacesAndNewlines)
        let utterance = AVSpeechUtterance(string: text.isEmpty ? source : text)
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "chat.rate") != nil { utterance.rate = defaults.float(forKey: "chat.rate") }
        if let id = defaults.string(forKey: "chat.voice"), let voice = AVSpeechSynthesisVoice(identifier: id) {
            utterance.voice = voice
        } else if let language = NLLanguageRecognizer.dominantLanguage(for: utterance.speechString) {
            utterance.voice = AVSpeechSynthesisVoice(language: language.rawValue)
        }
        current = utterance
        onChange?(true)
        synthesizer.speak(utterance)
    }

    @objc func stop() {
        guard current != nil else { return }
        current = nil
        synthesizer.stopSpeaking(at: .immediate)
        onChange?(false)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.current === utterance else { return }
            self.current = nil
            self.onChange?(false)
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        speechSynthesizer(synthesizer, didFinish: utterance)
    }
}
