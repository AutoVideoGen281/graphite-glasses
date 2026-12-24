import AVFoundation
import SwiftUI

/// Text to speech mode: any text, said by any model, sentence by sentence like the app does it.
final class SpeakLab: ObservableObject {
    struct Said { var first: Int?, pauses = 0, silence = 0, late = false }
    enum Doing: Equatable { case loading, thinking, talking }
    @Published var text = "Mount Everest is the tallest mountain in the world, at about 8,849 meters. It grows by a few millimeters every year. Your message to Sarah is ready: I'll be there in ten minutes. Should I send it?"
    @Published var voice: [String: SpeakModel.Voice] = Dictionary(uniqueKeysWithValues: SpeakModel.all.compactMap { m in m.voices.first.map { (m.id, $0) } })
    @Published var now: String?
    @Published var doing = Doing.loading
    @Published var said: [String: Said] = [:]
    @Published var problem: String?
    @Published var likeGlasses = true
    var phone: Phone? = .high
    /// For checks without sound.
    var silent = false
    var onDone: () -> Void = {}
    private let engine = SpeechEngine()
    private let audio = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private static let rate = 48000.0
    private var turn = 0
    private var loaded: String?
    private var parts: [String] = []
    private var asked = Date()
    /// When the phone would have the latest sentence ready, and when the sound so far ends.
    private var phoneReady = Date()
    private var soundEnds = Date()
    private var gain: Float?
    /// Sentences made before, so playing the same text again starts without this Mac's own delay.
    private var made: [String: (file: URL, seconds: Double)] = [:]
    private func key(_ v: SpeakModel.Voice, _ part: String) -> String { "\(v.model) \(v.number) \(part)" }
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("graphite-said-\(UUID().uuidString)")

    init() {
        engine.onAnswer = { [weak self] in self?.answer($0) }
        engine.onStopped = { [weak self] in self?.now = nil; self?.loaded = nil; self?.problem = "The speech program stopped. Switch modes to start it again." }
        audio.attach(node)
        audio.connect(node, to: audio.mainMixerNode, format: AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Self.rate, channels: 1, interleaved: false))
    }

    func open() {
        problem = nil
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        engine.start()
    }

    func close() {
        stop()
        audio.stop()
        engine.stop()
        loaded = nil
        made = [:]
        try? FileManager.default.removeItem(at: folder)
    }

    func stop() {
        turn += 1
        node.stop()
        now = nil
    }

    func play(_ m: SpeakModel) {
        stop()
        problem = nil
        parts = Self.sentences(text)
        guard let v = voice[m.id], !parts.isEmpty else { problem = "Write something to say first."; return }
        now = m.id
        doing = .loading
        said[m.id] = nil
        gain = nil
        let before = parts.compactMap { made[key(v, $0)] }
        if before.count == parts.count {
            begin(m.id)
            for (i, b) in before.enumerated() { ready(b.file, b.seconds, i, m) }
            return
        }
        // One voice model in memory at a time. Loading isn't counted: the phone would have it ready.
        if let loaded, loaded != v.model { engine.send("drop", loaded) }
        loaded = v.model
        engine.send("load", v.model)
    }

    private func answer(_ f: [String]) {
        guard let now, let m = SpeakModel.all.first(where: { $0.id == now }), let v = voice[now], f.count > 1 else { return }
        if f[0] == "loaded", f[1] == v.model, doing == .loading {
            begin(now)
            for (i, p) in parts.enumerated() { engine.send("say", "\(turn):\(i)", v.model, "\(v.number)", folder.appendingPathComponent("\(turn)-\(i).wav").path, p) }
            return
        }
        if f[0] == "failed", f[1] == v.model || f[1].hasPrefix("\(turn):") { stop(); problem = "\(m.name): \(f.last ?? "It failed")."; onDone(); return }
        guard f[0] == "said", f.count > 3, f[1].hasPrefix("\(turn):"), let i = Int(f[1].split(separator: ":")[1]), let length = Double(f[3]) else { return }
        let file = folder.appendingPathComponent("\(turn)-\(i).wav")
        made[key(v, parts[i])] = (file, length / 1000)
        ready(file, length / 1000, i, m)
    }

    private func begin(_ id: String) {
        asked = Date()
        phoneReady = asked
        soundEnds = asked
        doing = .thinking
        said[id] = Said()
    }

    /// The Mac has the sentence. It plays once the phone would have it too.
    private func ready(_ file: URL, _ length: Double, _ i: Int, _ m: SpeakModel) {
        let now = m.id
        guard let sound = sound(file) else { stop(); problem = "\(m.name) made no sound."; onDone(); return }
        // The phone makes one sentence after another, so each is ready after the one before it.
        var due = Date()
        if let phone {
            phoneReady += m.ms(phone, sound: length) / 1000
            if due.timeIntervalSince(phoneReady) > 0.15, due > soundEnds { said[now]?.late = true }
            due = max(due, phoneReady)
        }
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, due.timeIntervalSinceNow)) {
            guard self.turn == mine else { return }
            self.start(sound, i, now)
        }
    }

    private func start(_ sound: AVAudioPCMBuffer, _ i: Int, _ id: String) {
        if i == 0 {
            said[id]?.first = Int(Date().timeIntervalSince(asked) * 1000)
            doing = .talking
            if !silent {
                if !audio.isRunning { do { try audio.start() } catch { stop(); problem = "This Mac couldn't play the sound."; return } }
                node.play()
            }
        } else {
            let gap = Date().timeIntervalSince(soundEnds)
            if gap > 0.05 { said[id]?.pauses += 1; said[id]?.silence += Int(gap * 1000) }
        }
        if !silent { node.scheduleBuffer(sound) }
        soundEnds = max(Date(), soundEnds) + Double(sound.frameLength) / Self.rate
        guard i == parts.count - 1 else { return }
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + soundEnds.timeIntervalSinceNow + 0.15) {
            guard self.turn == mine else { return }
            self.stop()
            self.onDone()
        }
    }

    /// The sentence as the glasses would play it, or as the model made it. All models are brought to the same loudness, so the louder one doesn't win.
    private func sound(_ file: URL) -> AVAudioPCMBuffer? {
        guard let f = try? AVAudioFile(forReading: file), let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), (try? f.read(into: b)) != nil else { return nil }
        var s = LabSound.convert(b, to: likeGlasses ? 16000 : Self.rate)
        let loud = s.filter { abs($0) > 0.01 }
        guard !loud.isEmpty else { return nil }
        let g = gain ?? min(8, 0.11 / (loud.reduce(0) { $0 + $1 * $1 } / Float(loud.count)).squareRoot())
        gain = g
        s = s.map { max(-0.98, min(0.98, $0 * g)) }
        guard likeGlasses else { return LabSound.buffer(s, rate: Self.rate) }
        let link = LabSound.throughLink(s.map { Int16($0 * 32767) }).map { Float($0) / 32768 }
        guard let at16 = LabSound.buffer(link, rate: 16000) else { return nil }
        return LabSound.buffer(LabSound.convert(at16, to: Self.rate), rate: Self.rate)
    }

    /// Cut like the phone apps do while ChatGPT writes: the first part has 30 letters or more, later ones 60.
    static func sentences(_ text: String) -> [String] {
        let t = Array(text.trimmingCharacters(in: .whitespacesAndNewlines))
        var parts: [String] = [], from = 0
        for i in t.indices {
            let ends = t[i] == "\n" || (".!?".contains(t[i]) && (i + 1 == t.count || t[i + 1].isWhitespace))
            let word = String(t[from..<i].reversed().prefix { $0.isLetter || $0 == "." }.reversed()).lowercased()
            if t[i] == ".", ["mr", "mrs", "ms", "dr", "st", "vs", "e.g", "i.e", "etc"].contains(word) { continue }
            if ends, i + 1 - from >= (parts.isEmpty ? 30 : 60) { parts.append(String(t[from...i])); from = i + 1 }
        }
        if from < t.count { parts.append(String(t[from...])) }
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { $0.contains { $0.isLetter || $0.isNumber } }
    }
}

struct SpeakView: View {
    @ObservedObject var lab: SpeakLab

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            TextEditor(text: $lab.text)
                .font(.system(size: 17)).scrollContentBackground(.hidden).padding(12)
                .frame(height: 118)
                .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.08)))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.2)))
                .accessibilityLabel("Text to say")
            VStack(spacing: 0) { ForEach(SpeakModel.all) { row($0) } }
            HStack {
                Text(lab.problem ?? "Every voice plays at the same loudness.").foregroundStyle(.white.opacity(0.6))
                Spacer()
                Toggle("Sound like the glasses (16 kHz, compressed)", isOn: $lab.likeGlasses).toggleStyle(.checkbox)
            }.font(.system(size: 12))
        }
    }

    private func row(_ m: SpeakModel) -> some View {
        let on = lab.now == m.id
        return HStack(spacing: 16) {
            Button { on ? lab.stop() : lab.play(m) } label: {
                Image(systemName: on ? "stop.fill" : "play.fill").font(.system(size: 14)).foregroundStyle(on ? .black : .white)
                    .frame(width: 38, height: 38).background(Circle().fill(on ? .white : .white.opacity(0.12)))
            }.buttonStyle(.plain).accessibilityLabel(on ? "Stop" : "Play \(m.name)")
            VStack(alignment: .leading, spacing: 3) {
                Text(m.name).fontWeight(.medium)
                Text(m.size).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            }.frame(width: 160, alignment: .leading)
            Picker("Voice", selection: Binding(get: { lab.voice[m.id] }, set: { lab.voice[m.id] = $0; if let v = $0, m.voices.contains(v) { lab.play(m) } })) {
                ForEach(m.voices, id: \.self) { Text($0.name).tag(Optional($0)) }
            }.labelsHidden().frame(width: 160, alignment: .leading)
            Text(status(m, on)).foregroundStyle(.white.opacity(on ? 1 : 0.75)).frame(maxWidth: .infinity, alignment: .trailing).multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 10)
        .frame(minHeight: 60)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) }
    }

    private func status(_ m: SpeakModel, _ on: Bool) -> String {
        if on, lab.doing == .loading { return "Loading the voice" }
        guard let s = lab.said[m.id] else { return "" }
        guard let first = s.first else { return on ? "Making the first sentence" : "" }
        var t = "Starts after \(seconds(first))"
        if s.pauses > 0 { t += "\n\(s.pauses == 1 ? "1 pause" : "\(s.pauses) pauses"), \(seconds(s.silence)) of silence" }
        if s.late { t += "\nThis Mac was slower than the phone. Play it again for the right timing." }
        return t
    }
}
