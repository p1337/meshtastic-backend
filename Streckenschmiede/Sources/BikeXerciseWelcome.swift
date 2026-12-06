import AVFAudio
import Combine
import SwiftUI
import UIKit

/// A one-time cold-launch greeting. The ambient category respects the
/// hardware silent switch and does not interrupt music from other apps.
@MainActor
final class BikeXerciseWelcome: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private let feedback = UIImpactFeedbackGenerator(style: .soft)
    private var didAttempt = false
    private var activeUtterance: AVSpeechUtterance?
    private var syllableTask: Task<Void, Never>?

    override init() {
        super.init()
        synthesizer.delegate = self
        synthesizer.usesApplicationAudioSession = true
    }

    func playOnce(enabled: Bool) {
        guard !didAttempt else { return }
        didAttempt = true
        let session = AVAudioSession.sharedInstance()
        guard enabled, session.outputVolume > 0 else { return }
        // Do not seize or duck an active playback/voice session.
        guard session.category == .soloAmbient || session.category == .ambient else { return }
        do { try session.setCategory(.ambient, mode: .default) }
        catch { return }
        let utterance = AVSpeechUtterance(string: "Let's bike exercise!")
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language == "en-US" && $0.gender == .female
        }.sorted { lhs, rhs in
            if lhs.quality.rawValue != rhs.quality.rawValue {
                return lhs.quality.rawValue > rhs.quality.rawValue
            }
            return lhs.name < rhs.name
        }
        utterance.voice = voices.first
            ?? AVSpeechSynthesisVoice(identifier: "com.apple.ttsbundle.Samantha-compact")
            ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
        utterance.pitchMultiplier = 1.08
        utterance.volume = 0.85
        activeUtterance = utterance
        feedback.prepare()
        synthesizer.speak(utterance)
    }

    func stop() {
        activeUtterance = nil
        syllableTask?.cancel()
        syllableTask = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        willSpeakRangeOfSpeechString characterRange: NSRange,
        utterance: AVSpeechUtterance
    ) {
        let spoken = (utterance.speechString as NSString).substring(with: characterRange).lowercased()
        Task { @MainActor in
            guard self.activeUtterance === utterance,
                  AVAudioSession.sharedInstance().outputVolume > 0 else { return }
            self.syllableTask?.cancel()
            // The first accent of each word follows the native speech callback.
            // iOS supplies word ranges, not phoneme timestamps; the remaining
            // unstressed/stressed syllable accents use short relative offsets.
            let intensity: CGFloat = spoken.contains("bike") || spoken.contains("exercise") ? 0.72 : 0.38
            self.feedback.impactOccurred(intensity: intensity)
            self.feedback.prepare()
            if spoken.contains("exercise") {
                self.syllableTask = Task { @MainActor in
                    do { try await Task.sleep(nanoseconds: 115_000_000) } catch { return }
                    guard self.activeUtterance === utterance else { return }
                    self.feedback.impactOccurred(intensity: 0.30)
                    self.feedback.prepare()
                    do { try await Task.sleep(nanoseconds: 125_000_000) } catch { return }
                    guard self.activeUtterance === utterance else { return }
                    self.feedback.impactOccurred(intensity: 0.52)
                }
            }
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.finish(utterance) }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in self.finish(utterance) }
    }

    private func finish(_ utterance: AVSpeechUtterance) {
        guard activeUtterance === utterance else { return }
        activeUtterance = nil
        syllableTask?.cancel()
        syllableTask = nil
    }
}
