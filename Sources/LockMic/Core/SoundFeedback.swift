import AppKit
import AVFoundation
import Foundation

/// Plays short mute/unmute cues on the **default output** device via `NSSound`.
@MainActor
final class SoundFeedback {
    private let audio: AudioDeviceService

    init(audio: AudioDeviceService) {
        self.audio = audio
    }

    func play(muted: Bool) {
        // Resolve on every cue so output changes are respected. Never fall back to
        // the separate system-effects output if routing or playback fails.
        guard let deviceID = try? audio.defaultOutputDeviceID(),
              let deviceUID = audio.deviceUID(deviceID) else { return }
        let name = muted ? "Tink" : "Pop"
        let path = "/System/Library/Sounds/\(name).aiff"
        guard let sound = NSSound(contentsOfFile: path, byReference: true) else {
            return
        }
        sound.playbackDeviceIdentifier = deviceUID
        sound.volume = 0.7
        sound.delegate = SoundPlaybackDelegate.shared
        if sound.play() {
            SoundPlaybackDelegate.shared.retain(sound)
        }
    }
}

/// Retains `NSSound` until playback finishes (otherwise ARC can cut it off).
private final class SoundPlaybackDelegate: NSObject, NSSoundDelegate {
    static let shared = SoundPlaybackDelegate()
    private var retained: [NSSound] = []

    func retain(_ sound: NSSound) {
        retained.append(sound)
    }

    func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
        retained.removeAll { $0 === sound }
    }
}

/// Render each phrase once. Never stream synthesizer callbacks to the output
/// device while Core Audio is changing the microphone state.
@MainActor
final class MuteSpeech: NSObject, AVAudioPlayerDelegate {
    private var clips: [Bool: Data] = [:]
    private var synthesizer: AVSpeechSynthesizer?
    private var player: AVAudioPlayer?
    private var playing: Bool?
    private var pending: (muted: Bool, stillCurrent: () -> Bool)?
    private lazy var voice: AVSpeechSynthesisVoice? = {
        guard let preferred = AVSpeechSynthesisVoice(language: Bundle.main.preferredLocalizations.first)
        else { return nil }
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == preferred.language && $0.quality.rawValue > preferred.quality.rawValue }
            .max { $0.quality.rawValue < $1.quality.rawValue } ?? preferred
    }()

    func prepare() {
        guard synthesizer == nil else { return }
        let missing = [true, false].filter { clips[$0] == nil }
        guard !missing.isEmpty else { return }
        render(missing)
    }

    private func render(_ states: [Bool]) {
        guard let muted = states.first else { return }
        let synth = AVSpeechSynthesizer()
        synthesizer = synth
        let message = AVSpeechUtterance(string: muted ? L10n.tr("speech.muted") : L10n.tr("speech.unmuted"))
        message.voice = voice
        message.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
        SpeechClipWriter().write(message, with: synth) { [weak self, weak synth] data in
            guard let self, let synth, self.synthesizer === synth else { return }
            self.synthesizer = nil
            self.clips[muted] = data
            self.playIfReady()
            self.render(Array(states.dropFirst()))
        }
    }

    func play(muted: Bool, stillCurrent: @escaping () -> Bool) {
        // Finish the current phrase. Keep only the latest requested change.
        pending = playing == muted ? nil : (muted, stillCurrent)
        prepare()
        playIfReady()
    }

    private func playIfReady() {
        guard player == nil, let next = pending, let clip = clips[next.muted] else { return }
        pending = nil
        guard next.stillCurrent(), let audio = try? AVAudioPlayer(data: clip) else { return }
        audio.delegate = self
        guard audio.prepareToPlay(), audio.play() else { return }
        player = audio
        playing = next.muted
    }

    nonisolated func audioPlayerDidFinishPlaying(_ audio: AVAudioPlayer, successfully flag: Bool) {
        let id = ObjectIdentifier(audio)
        Task { @MainActor [weak self] in
            guard let self, let current = self.player, ObjectIdentifier(current) == id else { return }
            self.player = nil
            self.playing = nil
            self.playIfReady()
        }
    }

    func reset() {
        pending = nil
        player?.stop()
        player = nil
        playing = nil
    }
}

/// The synthesizer delivers ordered buffers off the main thread. Close the CAF
/// before reading it so the header contains the actual frame count.
final class SpeechClipWriter {
    private let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString).appendingPathExtension("caf")
    private var file: AVAudioFile?
    private var failed = false

    deinit { try? FileManager.default.removeItem(at: url) }

    func write(_ message: AVSpeechUtterance, with synth: AVSpeechSynthesizer,
               completion: @escaping @MainActor (Data?) -> Void) {
        synth.write(message) { [self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 {
                file = nil
                let data = failed ? nil : try? Data(contentsOf: url)
                Task { @MainActor in completion(data) }
                return
            }
            guard !failed else { return }
            do {
                if file == nil {
                    file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                           commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                try file?.write(from: pcm)
            } catch {
                failed = true
            }
        }
    }
}
