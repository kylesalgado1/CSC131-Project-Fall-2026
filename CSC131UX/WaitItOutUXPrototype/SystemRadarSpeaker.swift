import AVFoundation
import WaitItOutUX

/// The host's `RadarSpeaking` adapter: the Traffic Radar's voice alerts, spoken by the system's
/// speech synthesizer, which the package never names. It only speaks and stops. The model
/// decides what is said and when: one sentence at a time, and only while the driver has
/// turned voice alerts on (they are off by default).
///
/// Other audio is not stopped for an alert. While a sentence is spoken the audio session
/// lowers it (music, a podcast, another app's directions) and gives it back as soon as the
/// sentence ends or is stopped. The session is taken only for that time, and the synthesizer
/// is made only when the first sentence is spoken.
@MainActor
final class SystemRadarSpeaker: NSObject, RadarSpeaking {
    /// The alerts are English sentences, so they are read by an English voice whatever the
    /// device's language is.
    static let voiceLanguage = "en-US"

    private var synthesizer: AVSpeechSynthesizer?
    /// The sentence being spoken, or `nil` when none is. It is held here so that the report
    /// of an earlier sentence can never be taken for this one.
    private var current: AVSpeechUtterance?
    /// True while this adapter holds the audio session active for a sentence.
    private var holdsAudioSession = false

    /// Speaks one sentence. A sentence still being spoken is cut off, never queued behind.
    func speak(_ sentence: String) {
        let text = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let synthesizer = self.synthesizer ?? makeSynthesizer()
        if current != nil {
            synthesizer.stopSpeaking(at: .immediate)
        }
        beginAudioSession()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: Self.voiceLanguage)
        current = utterance
        synthesizer.speak(utterance)
    }

    /// Stops speaking at once. The audio session is given back when the synthesizer reports
    /// that the sentence was cancelled, or here when there was nothing to cancel.
    func stop() {
        if current != nil, synthesizer?.stopSpeaking(at: .immediate) == true {
            return
        }
        current = nil
        endAudioSession()
    }

    private func makeSynthesizer() -> AVSpeechSynthesizer {
        let made = AVSpeechSynthesizer()
        made.delegate = self
        synthesizer = made
        return made
    }

    /// Lowers other audio for the sentence instead of stopping it. When the session cannot be
    /// set up, the sentence is still spoken on the session the app already has.
    private func beginAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers])
            try session.setActive(true)
            holdsAudioSession = true
        } catch {
            holdsAudioSession = false
        }
    }

    /// Gives the audio back to whatever was playing.
    private func endAudioSession() {
        guard holdsAudioSession else { return }
        holdsAudioSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// Called after a sentence ended or was cancelled. When a newer sentence has started
    /// meanwhile, the session stays with it.
    private func sentenceDidEnd(_ ended: ObjectIdentifier) {
        guard current.map(ObjectIdentifier.init) == ended else { return }
        current = nil
        endAudioSession()
    }
}

extension SystemRadarSpeaker: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let ended = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.sentenceDidEnd(ended) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let ended = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.sentenceDidEnd(ended) }
    }
}
