import AVFAudio
import Combine
import Foundation

/// Main-thread bridge from deterministic navigation cues to iOS speech.
/// Audio-session ducking is temporary and only enabled by an explicit user
/// setting. The synthesizer is retained for the complete utterance lifetime.
@MainActor
final class NavigationSpeechController: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var ownsActiveAudioSession = false
    private var activeUtterance: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(
        _ cue: NavigationSpeechCue,
        volume: Double,
        ducksOtherAudio: Bool
    ) {
        if synthesizer.isSpeaking {
            activeUtterance = nil
            synthesizer.stopSpeaking(at: .immediate)
        }
        guard activateAudioSession(ducksOtherAudio: ducksOtherAudio) else {
            return
        }

        let utterance = AVSpeechUtterance(string: cue.spokenText)
        utterance.voice = AVSpeechSynthesisVoice(language: Locale.current.identifier)
            ?? AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.volume = Float(min(max(volume, 0.1), 1.0))
        activeUtterance = utterance
        NotificationCenter.default.post(
            name: .navigationSpeechWillUseAudioSession,
            object: nil,
            userInfo: ["ducksOtherAudio": ducksOtherAudio]
        )
        synthesizer.speak(utterance)
    }

    func stop() {
        activeUtterance = nil
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        deactivateAudioSession()
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.finishIfCurrent(utterance) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.finishIfCurrent(utterance) }
    }

    private func finishIfCurrent(_ utterance: AVSpeechUtterance) {
        guard activeUtterance === utterance else { return }
        activeUtterance = nil
        deactivateAudioSession()
    }

    private func activateAudioSession(ducksOtherAudio: Bool) -> Bool {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = ducksOtherAudio
            ? [.duckOthers]
            : [.mixWithOthers]
        do {
            try session.setCategory(.playback, mode: .voicePrompt, options: options)
            try session.setActive(true)
            ownsActiveAudioSession = true
            return true
        } catch {
            ownsActiveAudioSession = false
            return false
        }
    }

    private func deactivateAudioSession() {
        guard ownsActiveAudioSession else { return }
        ownsActiveAudioSession = false
        try? AVAudioSession.sharedInstance().setActive(
            false,
            options: .notifyOthersOnDeactivation
        )
        NotificationCenter.default.post(name: .navigationSpeechDidReleaseAudioSession, object: nil)
    }
}
