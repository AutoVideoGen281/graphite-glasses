import Foundation
import os
import SherpaOnnxC
import UIKit

/// The glasses' voice, made on the phone: female or male, in one of three levels, as chosen in Settings.
/// Low is Piper and is inside the app. Medium is Supertonic 3 and high is Kokoro, which are downloaded first (see `Models`).
/// Medium runs on the Neural Engine (see `Smooth`), the other two on the processor.
/// Call it from one background queue at a time.
final class Speaker: @unchecked Sendable {
    static let female = "female", male = "male"
    static let low = "low", medium = "medium", high = "high"
    // Kokoro's voices "af_heart" and "am_michael". Supertonic uses the first of its five female and five male voices.
    private static let heart = 3, michael = 16
    private let log = Logger(subsystem: "com.graphiteglasses.graphite", category: "voice")
    private let models: Models
    private enum Engine { case processor(SherpaOnnxOfflineTtsWrapper), neural(Smooth) }
    private var tts: Engine?
    private var loaded: String?

    /// Graphite isn't on the screen, so iOS counts its processor time (see `spent`).
    private let away = OSAllocatedUnfairLock(initialState: false)

    init(_ models: Models) {
        self.models = models
        for (name, gone) in [(UIApplication.didEnterBackgroundNotification, true), (UIApplication.willEnterForegroundNotification, false)] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [away] _ in away.withLock { $0 = gone } }
        }
        DispatchQueue.main.async { [away] in
            let gone = UIApplication.shared.applicationState == .background
            away.withLock { $0 = gone }
        }
    }

    // iOS ends an app in the background that uses more than 48 s of processor time in a minute.
    private static let most = 38.0
    private var used: [(at: Date, processor: Double)] = []
    /// Processor time in the last minute, as far as it was watched.
    private func spent() -> Double {
        var r = rusage()
        getrusage(RUSAGE_SELF, &r)
        let now = Double(r.ru_utime.tv_sec + r.ru_stime.tv_sec) + Double(r.ru_utime.tv_usec + r.ru_stime.tv_usec) / 1e6
        used = used.filter { $0.at.timeIntervalSinceNow > -60 } + [(Date(), now)]
        return now - used[0].processor
    }

    /// female or male.
    var choice: String {
        get { UserDefaults.standard.string(forKey: "voice") ?? Self.female }
        set { UserDefaults.standard.set(newValue == Self.male ? Self.male : Self.female, forKey: "voice") }
    }

    /// low, medium or high. Only one that is on the phone.
    var level: String {
        get { UserDefaults.standard.string(forKey: "level").flatMap { $0 == Self.low || models.folder($0) != nil ? $0 : nil } ?? Self.low }
        set { if newValue == Self.low || models.folder(newValue) != nil { UserDefaults.standard.set(newValue, forKey: "level") } }
    }

    /// Making the sound takes nearly as long as saying it, or longer: this level would stop between sentences on this phone.
    func slow(_ level: String) -> Bool { UserDefaults.standard.double(forKey: "pace.\(level)") > 0.85 }

    /// 16 kHz sound for the glasses. Nil when the phone's own voice has to say it: this build has no voices, or iOS would end the app.
    func speak(_ text: String, level: String? = nil) -> [Int16]? {
        let level = fitting(level ?? self.level)
        if level != Self.medium, away.withLock({ $0 }), spent() > Self.most {
            log.info("Close to iOS's processor limit, so the phone's own voice says this")
            return nil
        }
        // A model that doesn't load must not leave the glasses silent.
        guard let engine = engine(level) else { return level == Self.low ? nil : speak(text, level: Self.low) }
        let male = choice == Self.male
        let start = Date(), sound: [Float], rate: Int
        switch engine {
        case .neural(let smooth):
            rate = Smooth.rate
            do { sound = try smooth.speak(Self.spelled(text), voice: male ? "M1" : "F1") } catch {
                log.error("Smooth stopped: \(error)")
                return speak(text, level: Self.low)
            }
        case .processor(let tts):
            var how = SherpaOnnxGenerationConfigSwift()
            if level == Self.high { how.sid = male ? Self.michael : Self.heart }
            let audio = tts.generateWithConfig(text: text, config: how, callback: nil, arg: nil)
            sound = audio.samples
            rate = Int(audio.sampleRate)
        }
        let took = Date().timeIntervalSince(start)
        _ = spent()
        guard rate > 0, !sound.isEmpty else { return [] }
        let seconds = Double(sound.count) / Double(rate)
        if seconds > 1 { UserDefaults.standard.set(took / seconds, forKey: "pace.\(level)") }
        log.info("Spoke \(Int(seconds * 1000)) ms in \(Int(took * 1000)) ms")
        // Supertonic is quieter than the other two.
        let gain: Float = level == Self.medium ? 1.35 : 1
        return Sound.to16k(sound.map { Int16(max(-1, min(1, $0 * gain)) * 32767) }, rate: rate)
    }

    /// Supertonic stumbles over numbers like 8,849, so they become words. Years have no comma, and it says those well.
    private static func spelled(_ text: String) -> String {
        let words = NumberFormatter()
        words.numberStyle = .spellOut
        words.locale = Locale(identifier: "en_US")
        return text.replacing(#/\d{1,3}(,\d{3})+(?!\d)/#) { m in
            Int(m.0.replacing(",", with: "")).flatMap { words.string(from: NSNumber(value: $0)) } ?? String(m.0)
        }
    }

    /// Loads the chosen voice, so the first answer doesn't wait for it.
    func ready() { _ = engine(fitting(level)) }

    /// Gets Smooth ready for the Neural Engine, if it can be needed. Lifelike becomes Smooth in the background.
    func prepare() {
        if level != Self.low, models.folder(Self.medium) != nil { _ = engine(Self.medium) }
    }

    /// In the background Lifelike takes far too much of the processor. Smooth hardly takes any.
    private func fitting(_ level: String) -> String {
        guard level == Self.high, away.withLock({ $0 }) else { return level }
        return models.folder(Self.medium) != nil ? Self.medium : Self.low
    }

    func release() {
        tts = nil
        loaded = nil
    }

    private func engine(_ level: String) -> Engine? {
        // Piper has a model for each voice. The others have all their voices in one.
        let want = level == Self.low ? "\(level)-\(choice)" : level
        if loaded == want { return tts }
        release()
        if level == Self.medium {
            guard let at = models.folder(level) else { return nil }
            let start = Date()
            do { tts = .neural(try Smooth(at)) } catch { log.error("Smooth didn't load: \(error)"); return nil }
            log.info("Smooth loaded in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
            loaded = want
            return tts
        }
        guard let piper = Bundle.main.resourceURL?.appendingPathComponent("piper") else { return nil }
        let data = piper.appendingPathComponent("espeak-ng-data").path
        var model: SherpaOnnxOfflineTtsModelConfig
        if level == Self.low {
            let at = piper.appendingPathComponent(choice).path
            guard FileManager.default.fileExists(atPath: at + "/model.onnx") else { log.error("No Piper voice in this build"); return nil }
            model = sherpaOnnxOfflineTtsModelConfig(vits: sherpaOnnxOfflineTtsVitsModelConfig(model: at + "/model.onnx", tokens: at + "/tokens.txt", dataDir: data), numThreads: 2)
        } else {
            guard let at = models.folder(level)?.path else { return nil }
            model = sherpaOnnxOfflineTtsModelConfig(kokoro: sherpaOnnxOfflineTtsKokoroModelConfig(
                model: at + "/model.onnx", voices: at + "/voices.bin", tokens: at + "/tokens.txt", dataDir: data, lexicon: at + "/lexicon-us-en.txt"), numThreads: 2)
        }
        var config = sherpaOnnxOfflineTtsConfig(model: model)
        let made = SherpaOnnxOfflineTtsWrapper(config: &config)
        guard made.tts != nil else { log.error("The \(want, privacy: .public) voice didn't load"); return nil }
        tts = .processor(made)
        loaded = want
        return tts
    }
}
