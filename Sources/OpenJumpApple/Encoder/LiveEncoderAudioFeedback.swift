#if os(iOS)
import AVFAudio
import AVFoundation
import Combine
import Foundation
import OpenJumpCore
import QuartzCore
import UIKit

/// Synthesizes tiny in-memory mono 16-bit PCM WAV cues routed through
/// `AVAudioSession` (`.playback` + `.duckOthers`) so tones play cleanly over
/// AirPods/Bluetooth at media volume and never fight the hardware mute switch.
private enum LiveToneKind: CaseIterable {
    case countdownTick
    case countdownGo
    case repOk
    case repAlert
    case autoStopDone
}

private enum LiveToneSynthesizer {
    private static let sampleRate: Int = 22_050
    private static let cache: [LiveToneKind: Data] = {
        var dict: [LiveToneKind: Data] = [:]
        for kind in LiveToneKind.allCases {
            dict[kind] = buildWav(for: kind)
        }
        return dict
    }()

    static func wavData(for kind: LiveToneKind) -> Data? {
        cache[kind]
    }

    private struct Segment {
        let freqHz: Double
        let durationMs: Int
        let amplitude: Double
    }

    private static func buildWav(for kind: LiveToneKind) -> Data {
        let segments: [Segment]
        switch kind {
        case .countdownTick:
            segments = [Segment(freqHz: 660, durationMs: 70, amplitude: 0.35)]
        case .countdownGo:
            segments = [Segment(freqHz: 1046, durationMs: 140, amplitude: 0.42)]
        case .repOk:
            segments = [Segment(freqHz: 880, durationMs: 75, amplitude: 0.36)]
        case .repAlert:
            segments = [
                Segment(freqHz: 440, durationMs: 70, amplitude: 0.40),
                Segment(freqHz: 0, durationMs: 25, amplitude: 0.0),
                Segment(freqHz: 330, durationMs: 90, amplitude: 0.40),
            ]
        case .autoStopDone:
            segments = [
                Segment(freqHz: 660, durationMs: 80, amplitude: 0.36),
                Segment(freqHz: 0, durationMs: 25, amplitude: 0.0),
                Segment(freqHz: 880, durationMs: 110, amplitude: 0.40),
            ]
        }

        var pcmSamples: [Int16] = []
        let fadeSamples = max(1, sampleRate * 8 / 1000) // 8 ms smooth fade
        for seg in segments {
            let count = max(1, sampleRate * seg.durationMs / 1000)
            for i in 0..<count {
                if seg.freqHz <= 0.0 || seg.amplitude <= 0.0 {
                    pcmSamples.append(0)
                    continue
                }
                let t = Double(i) / Double(sampleRate)
                let wave = sin(2.0 * .pi * seg.freqHz * t)
                let env: Double
                if i < fadeSamples {
                    env = 0.5 * (1.0 - cos(.pi * Double(i) / Double(fadeSamples)))
                } else if i >= count - fadeSamples {
                    let rem = count - 1 - i
                    env = 0.5 * (1.0 - cos(.pi * Double(rem) / Double(fadeSamples)))
                } else {
                    env = 1.0
                }
                let sample = max(-1.0, min(1.0, wave * seg.amplitude * env))
                pcmSamples.append(Int16((sample * 32_767.0).rounded()))
            }
        }

        let dataSize = pcmSamples.count * 2
        let byteRate = sampleRate * 2
        var wav = Data(capacity: 44 + dataSize)
        func appendASCII(_ s: String) { wav.append(contentsOf: s.utf8) }
        func appendLE32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        func appendLE16(_ v: UInt16) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
        }
        appendASCII("RIFF")
        appendLE32(UInt32(36 + dataSize))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(1) // mono
        appendLE32(UInt32(sampleRate))
        appendLE32(UInt32(byteRate))
        appendLE16(2) // block align
        appendLE16(16) // bits per sample
        appendASCII("data")
        appendLE32(UInt32(dataSize))
        for s in pcmSamples {
            appendLE16(UInt16(bitPattern: s))
        }
        return wav
    }
}

/// Thread-safe holder ensuring speech/tones stop and the audio session
/// deactivates even if `LiveEncoderAudioFeedback` is deallocated without an
/// explicit `stop()`.
private final class AudioCleanupBox: @unchecked Sendable {
    private let lock = NSLock()
    let synthesizer = AVSpeechSynthesizer()
    private var tonePlayer: AVAudioPlayer?
    private weak var playerDelegate: AVAudioPlayerDelegate?
    private var audioConfigured = false
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw),
                  type == .began else { return }
            self?.resetAudioRouteState()
        }
        let routeChange = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: nil
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  reason == .oldDeviceUnavailable else { return }
            self?.resetAudioRouteState()
        }
        observers = [interruption, routeChange]
    }

    private func resetAudioRouteState() {
        lock.lock()
        let oldPlayer = tonePlayer
        tonePlayer = nil
        audioConfigured = false
        lock.unlock()
        oldPlayer?.stop()
    }

    func setPlayerDelegate(_ delegate: AVAudioPlayerDelegate?) {
        lock.lock()
        playerDelegate = delegate
        lock.unlock()
    }

    func configureIfNeeded() {
        lock.lock()
        let shouldConfigure = !audioConfigured
        if shouldConfigure { audioConfigured = true }
        lock.unlock()
        guard shouldConfigure else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers, .duckOthers])
        try? session.setActive(true, options: [])
    }

    func playTone(_ kind: LiveToneKind) {
        guard let data = LiveToneSynthesizer.wavData(for: kind) else { return }
        configureIfNeeded()
        guard let player = try? AVAudioPlayer(data: data, fileTypeHint: AVFileType.wav.rawValue) else {
            releaseIfIdle()
            return
        }
        player.volume = 0.85
        lock.lock()
        player.delegate = playerDelegate
        tonePlayer?.stop()
        tonePlayer = player
        lock.unlock()
        player.prepareToPlay()
        if !player.play() {
            releaseIfIdle()
        }
    }

    func releaseIfIdle() {
        lock.lock()
        let toneActive = tonePlayer?.isPlaying == true
        let shouldRelease = audioConfigured && !synthesizer.isSpeaking && !toneActive
        if shouldRelease {
            audioConfigured = false
            tonePlayer = nil
        }
        lock.unlock()
        guard shouldRelease else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        lock.lock()
        tonePlayer?.stop()
        tonePlayer = nil
        let wasConfigured = audioConfigured
        audioConfigured = false
        lock.unlock()
        if wasConfigured {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
        stop()
    }
}

/// Speech, synthesized PCM tone, and haptic feedback manager for Live Encoder sets.
/// Routes all audio through `AVAudioSession` `.playback` with `.mixWithOthers` +
/// `.duckOthers` so cues work over AirPods/Bluetooth without pausing gym music.
@MainActor
final class LiveEncoderAudioFeedback: NSObject, ObservableObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private let audioBox = AudioCleanupBox()
    private let notificationHaptic = UINotificationFeedbackGenerator()
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let heavyHaptic = UIImpactFeedbackGenerator(style: .heavy)
    private var lastLostCueTime: CFTimeInterval = 0
    private var pendingSpeechTask: Task<Void, Never>?
    private var didPrewarmSpeech = false

    override init() {
        super.init()
        audioBox.synthesizer.delegate = self
        audioBox.setPlayerDelegate(self)
    }

    private func ensureAudioSession() {
        audioBox.configureIfNeeded()
    }

    private func releaseAudioSessionIfIdle() {
        audioBox.releaseIfIdle()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.releaseAudioSessionIfIdle()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            self?.releaseAudioSessionIfIdle()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.pendingSpeechTask == nil else { return }
            self.releaseAudioSessionIfIdle()
        }
    }

    private func playTone(_ kind: LiveToneKind) {
        audioBox.playTone(kind)
    }

    /// Pre-warms `AVSpeechSynthesizer` when entering a live set so the first
    /// spoken rep velocity has minimal startup latency.
    func prewarmSpeech() {
        guard !didPrewarmSpeech else { return }
        didPrewarmSpeech = true
        ensureAudioSession()
        let utterance = AVSpeechUtterance(string: " ")
        utterance.volume = 0.0
        audioBox.synthesizer.speak(utterance)
    }

    func announceCountdownTick(config: LiveEncoderAlertConfig) {
        lightHaptic.impactOccurred()
        guard config.beepsEnabled else { return }
        playTone(.countdownTick)
    }

    func announceStartGo(config: LiveEncoderAlertConfig) {
        notificationHaptic.notificationOccurred(.success)
        if config.beepsEnabled {
            playTone(.countdownGo)
        }
        if config.voiceEnabled {
            prewarmSpeech()
        }
    }

    func announceRep(
        _ rep: LiveEncoderRep,
        config: LiveEncoderAlertConfig,
        units: UnitProfile,
        language: AppLanguage,
        locale: Locale
    ) {
        pendingSpeechTask?.cancel()
        pendingSpeechTask = nil

        let isAlert = rep.alertKind.isTriggered || rep.shortRomAlert
        notificationHaptic.notificationOccurred(isAlert ? .warning : .success)

        if config.beepsEnabled {
            playTone(isAlert ? .repAlert : .repOk)
        }

        guard config.voiceEnabled else { return }
        let displaySpeed = MeasurementPresentation.speed(rep.mcvMps, as: units.speed)
        let mcvText = displaySpeed.formatted(.number.precision(.fractionLength(2)).locale(locale))
        var utteranceParts: [String] = []
        switch config.voiceMode {
        case .velocityOnly:
            utteranceParts.append(mcvText)
        case .velocityAndLoss:
            if rep.repNumber >= 2 && rep.velocityLossPercent >= 1.0 {
                let lossInt = Int(rep.velocityLossPercent.rounded())
                utteranceParts.append("\(mcvText), -\(lossInt)%")
            } else {
                utteranceParts.append(mcvText)
            }
        case .limitOnly:
            if rep.alertKind.isTriggered {
                utteranceParts.append(mcvText)
                utteranceParts.append(AppText.string("encoder.live.voice.stop", language: language))
            }
        }
        if config.speakRomAlerts && rep.shortRomAlert {
            utteranceParts.append(AppText.string("encoder.live.voice.shortRom", language: language))
        }
        guard !utteranceParts.isEmpty else { return }
        let speechText = utteranceParts.joined(separator: ". ")
        if config.beepsEnabled {
            // Brief stagger so the PCM chime finishes before the first digit.
            pendingSpeechTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 110_000_000)
                guard !Task.isCancelled, let self else { return }
                self.speak(speechText, language: language, locale: locale)
            }
        } else {
            speak(speechText, language: language, locale: locale)
        }
    }

    func announceAutoStop(
        config: LiveEncoderAlertConfig,
        language: AppLanguage,
        locale: Locale
    ) {
        pendingSpeechTask?.cancel()
        pendingSpeechTask = nil
        notificationHaptic.notificationOccurred(.success)
        if config.beepsEnabled {
            playTone(.autoStopDone)
        }
        guard config.voiceEnabled else { return }
        let text = AppText.string("encoder.live.voice.autoStop", language: language)
        if config.beepsEnabled {
            pendingSpeechTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled, let self else { return }
                self.speak(text, language: language, locale: locale)
            }
        } else {
            speak(text, language: language, locale: locale)
        }
    }

    func announceEccentricPauseReached(config: LiveEncoderAlertConfig) {
        heavyHaptic.impactOccurred()
        guard config.beepsEnabled else { return }
        playTone(.repOk)
    }

    func announceTrackingLost(config: LiveEncoderAlertConfig) {
        let now = CACurrentMediaTime()
        guard now - lastLostCueTime >= 2.5 else { return }
        lastLostCueTime = now
        notificationHaptic.notificationOccurred(.warning)
        guard config.beepsEnabled else { return }
        playTone(.repAlert)
    }

    /// Plays a sample cue matching the current audio/voice configuration so
    /// users can verify tones and speech volume from Settings or Live Encoder.
    func playTestCue(
        config: LiveEncoderAlertConfig,
        units: UnitProfile,
        language: AppLanguage,
        locale: Locale
    ) {
        pendingSpeechTask?.cancel()
        pendingSpeechTask = nil
        guard config.beepsEnabled || config.voiceEnabled else { return }
        let isLimitTest = config.voiceEnabled && config.voiceMode == .limitOnly
        notificationHaptic.notificationOccurred(isLimitTest ? .warning : .success)
        if config.beepsEnabled {
            playTone(isLimitTest ? .repAlert : .repOk)
        }
        guard config.voiceEnabled else { return }
        let sampleSpeed = MeasurementPresentation.speed(0.72, as: units.speed)
        let speedText = sampleSpeed.formatted(.number.precision(.fractionLength(2)).locale(locale))
        let speechText: String
        switch config.voiceMode {
        case .velocityOnly:
            speechText = speedText
        case .velocityAndLoss:
            speechText = "\(speedText), -12%"
        case .limitOnly:
            speechText = "\(speedText). \(AppText.string("encoder.live.voice.stop", language: language))"
        }
        if config.beepsEnabled {
            pendingSpeechTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 110_000_000)
                guard !Task.isCancelled, let self else { return }
                self.speak(speechText, language: language, locale: locale)
            }
        } else {
            speak(speechText, language: language, locale: locale)
        }
    }

    func stop() {
        pendingSpeechTask?.cancel()
        pendingSpeechTask = nil
        audioBox.stop()
    }

    private func speak(_ text: String, language: AppLanguage, locale: Locale) {
        ensureAudioSession()
        let synthesizer = audioBox.synthesizer
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = min(max(AVSpeechUtteranceDefaultSpeechRate * 1.12, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        if let id = language.localeIdentifier, let voice = AVSpeechSynthesisVoice(language: id) {
            utterance.voice = voice
        } else if let voice = AVSpeechSynthesisVoice(language: locale.identifier) {
            utterance.voice = voice
        }
        synthesizer.speak(utterance)
    }
}
#endif
