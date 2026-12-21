import AVFoundation
import Foundation
import os
import SherpaOnnxC

/// The glasses' voice: a Piper voice run by sherpa-onnx on the phone, female or male as chosen in Settings.
/// Call it from one background queue at a time.
final class Speaker: @unchecked Sendable {
    static let female = "female", male = "male"
    private let log = Logger(subsystem: "com.graphiteglasses.graphite", category: "voice")
    private var tts: SherpaOnnxOfflineTtsWrapper?
    private var loaded: String?
    private var player: AVAudioPlayer?

    /// female or male.
    var choice: String {
        get { UserDefaults.standard.string(forKey: "voice") ?? Self.female }
        set { UserDefaults.standard.set(newValue == Self.male ? Self.male : Self.female, forKey: "voice") }
    }

    /// 16 kHz sound for the glasses, or nil when this build has no voices.
    func speak(_ text: String) -> [Int16]? {
        guard let engine = engine() else { return nil }
        let audio = engine.generate(text: text, sid: 0, speed: 1.0)
        let samples = audio.samples.map { Int16(max(-1, min(1, $0)) * 32767) }
        return Sound.to16k(samples, rate: Int(audio.sampleRate))
    }

    /// Plays a short sample on the phone's own speaker, for Settings.
    func preview(_ which: String) {
        choice = which
        guard let sound = speak("Hi, I'm the voice of your Graphite glasses.") else { return }
        let wav = Sound.wav(sound)
        DispatchQueue.main.async {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            self.player = try? AVAudioPlayer(data: wav)
            self.player?.play()
        }
    }

    private func engine() -> SherpaOnnxOfflineTtsWrapper? {
        let want = choice
        if loaded == want { return tts }
        tts = nil
        loaded = nil
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("piper"),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(want)/model.onnx").path) else {
            log.error("No Piper voice in this build")
            return nil
        }
        let vits = sherpaOnnxOfflineTtsVitsModelConfig(
            model: folder.appendingPathComponent("\(want)/model.onnx").path,
            tokens: folder.appendingPathComponent("\(want)/tokens.txt").path,
            dataDir: folder.appendingPathComponent("espeak-ng-data").path)
        var config = sherpaOnnxOfflineTtsConfig(model: sherpaOnnxOfflineTtsModelConfig(vits: vits, numThreads: 2))
        let made = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard made.tts != nil else { log.error("The Piper voice didn't load"); return nil }
        tts = made
        loaded = want
        return made
    }
}
