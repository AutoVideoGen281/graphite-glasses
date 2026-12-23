import AVFoundation
import SwiftUI

/// Speech to text mode: you talk once, and every model writes what it heard.
final class HearLab: ObservableObject {
    struct Heard { let text: String, ms: Int, wrong: Int? }
    @Published var ready: Set<String> = []
    @Published var failed: Set<String> = []
    @Published var heard: [String: Heard] = [:]
    @Published var waiting: Set<String> = []
    @Published var talking = false
    @Published var hasSound = false
    @Published var problem: String?
    @Published var reading = true
    @Published var sentence = 0
    /// Wrong words by model and sentence. Reading a sentence again replaces its score.
    @Published var scores: [String: [Int: Int]] = [:]
    var phone: Phone? = .high
    private let engine = SpeechEngine()
    private let mic = Microphone()
    private var player: AVAudioPlayer?
    private var turn = 0
    private var released = Date()
    private var seconds = 0.0
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("graphite-heard-\(UUID().uuidString).wav")

    static let sentences = [
        "What is the tallest mountain in the world?",
        "Send Sarah a message saying I'll be there in ten minutes.",
        "How do I say good morning in Japanese?",
        "Remind me what we talked about yesterday.",
        "What's the weather going to be like tomorrow afternoon?",
        "Tell Adam I left the keys under the blue chair.",
        "How many calories are in a plate of rice and chicken?",
        "Who painted the ceiling of the Sistine Chapel?",
        "Is there a pharmacy open near me right now?",
        "Translate this sentence into French for me.",
        "Why does the moon look bigger near the horizon?",
        "What should I pack for a week of skiing?",
        "Give me a quick recipe with eggs and tomatoes.",
        "How far is it from Beirut to Istanbul?",
        "Read me the last message from my brother.",
        "What does this sign on the wall mean?",
        "Explain how a battery works in one sentence.",
        "Yes, send it.",
        "No, change the time to half past seven.",
        "Which of these two phones has the better camera?",
    ]

    init() {
        // Every model hears the whole recording at once, and some need a lot of memory for that.
        mic.longest = 30 * 16000
        engine.onAnswer = { [weak self] in self?.answer($0) }
        engine.onStopped = { [weak self] in self?.problem = "The speech program stopped. Switch modes to start it again." }
    }

    func open() {
        problem = nil
        ready = []
        failed = []
        engineStart()
        mic.open()
    }

    func engineStart() {
        engine.start()
        HearModel.all.forEach { engine.send("load", $0.id) }
    }

    func close() {
        turn += 1
        talking = false
        waiting = []
        player?.stop()
        mic.close()
        engine.stop()
        try? FileManager.default.removeItem(at: file)
        hasSound = false
    }

    func press() {
        player?.stop()
        turn += 1
        heard = [:]
        waiting = []
        problem = nil
        talking = true
        mic.press()
    }

    func release() {
        guard talking else { return }
        talking = false
        let mine = turn
        mic.release { [weak self] pcm in
            guard let self, self.turn == mine else { return }
            guard let pcm else { self.problem = "This Mac's microphone isn't available. Allow it in System Settings › Privacy & Security."; return }
            self.hear(pcm)
        }
    }

    func hear(_ pcm: [Int16]) {
        LabSound.write(LabSound.throughLink(pcm), to: file)
        hasSound = true
        seconds = Double(pcm.count) / 16000
        released = Date()
        for m in HearModel.all where !failed.contains(m.id) {
            waiting.insert(m.id)
            engine.send("hear", "\(turn):\(m.id)", m.id, file.path)
        }
    }

    func playBack() {
        player = try? AVAudioPlayer(contentsOf: file)
        player?.play()
    }

    func next() { sentence = (sentence + 1) % Self.sentences.count; heard = [:]; turn += 1; waiting = [] }
    func clearScores() { scores = [:]; sentence = 0; heard = [:] }

    private func answer(_ f: [String]) {
        if f[0] == "loaded" { ready.insert(f[1]); return }
        if f[0] == "failed", !f[1].contains(":") { failed.insert(f[1]); return }
        guard f.count > 2, let colon = f[1].firstIndex(of: ":"), f[1][..<colon] == "\(turn)" else { return }
        let id = String(f[1][f[1].index(after: colon)...])
        guard let model = HearModel.all.first(where: { $0.id == id }) else { return }
        guard f[0] == "heard" else { waiting.remove(id); heard[id] = Heard(text: "It failed", ms: 0, wrong: nil); return }
        let text = f.count > 3 ? f[3].trimmingCharacters(in: .whitespaces) : ""
        // The Mac is faster than the phones, so the answer waits until the phone would have it.
        let ms = phone.map { model.ms($0, sound: seconds) } ?? Int(f[2]) ?? 0
        let wait = phone == nil ? 0 : max(0, Double(ms) / 1000 - Date().timeIntervalSince(released))
        let mine = turn
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            guard self.turn == mine else { return }
            let wrong = self.reading ? Self.wrong(text, Self.sentences[self.sentence]) : nil
            self.waiting.remove(id)
            self.heard[id] = Heard(text: text.isEmpty ? "Heard nothing" : text, ms: ms, wrong: wrong)
            if let wrong { self.scores[id, default: [:]][self.sentence] = wrong }
        }
    }

    func total(_ id: String) -> String? {
        guard let s = scores[id], !s.isEmpty else { return nil }
        let words = s.keys.reduce(0) { $0 + Self.words(Self.sentences[$1]).count }
        return "\(s.values.reduce(0, +)) wrong in \(words) words"
    }

    /// Words that are missing, extra or different. Capitals, commas and "10" for "ten" don't count.
    static func wrong(_ a: String, _ b: String) -> Int {
        let x = words(a), y = words(b)
        var row = Array(0...y.count)
        for (i, w) in x.enumerated() {
            var last = row[0]
            row[0] = i + 1
            for (j, v) in y.enumerated() {
                let keep = row[j + 1]
                row[j + 1] = min(last + (w == v ? 0 : 1), row[j] + 1, keep + 1)
                last = keep
            }
        }
        return row[y.count]
    }

    static func words(_ s: String) -> [String] {
        var t = s.lowercased().replacingOccurrences(of: "’", with: "'")
        for (short, long) in [("won't", "will not"), ("can't", "can not"), ("cannot", "can not"), ("n't", " not"), ("'ll", " will"), ("'re", " are"), ("'ve", " have"), ("'m", " am"), ("'s", " is"), ("7:30", "half past seven")] {
            t = t.replacingOccurrences(of: short, with: long)
        }
        let spell = NumberFormatter()
        spell.numberStyle = .spellOut
        spell.locale = Locale(identifier: "en_US")
        return t.split { !$0.isLetter && !$0.isNumber }.flatMap { w -> [String] in
            guard let n = Int(w), let said = spell.string(from: NSNumber(value: n)) else { return [String(w)] }
            return said.split { !$0.isLetter }.map(String.init)
        }
    }
}

struct HearView: View {
    @ObservedObject var lab: HearLab

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .center, spacing: 28) {
                Talk(down: lab.talking, size: 128, label: lab.talking ? "Listening" : "Hold to talk", press: lab.press, release: lab.release)
                    .disabled(lab.ready.isEmpty).opacity(lab.ready.isEmpty ? 0.4 : 1)
                VStack(alignment: .leading, spacing: 12) {
                    Picker("What to say", selection: $lab.reading) {
                        Text("Read a sentence").tag(true)
                        Text("Say anything").tag(false)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                    Text(lab.reading ? HearLab.sentences[lab.sentence] : "Hold the button and say anything, for up to 30 seconds.")
                        .font(.system(size: 21, weight: .medium)).lineLimit(2).frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                    HStack(spacing: 14) {
                        if lab.reading {
                            Button("Next sentence", action: lab.next).buttonStyle(Quiet())
                            Text("\(lab.sentence + 1) of \(HearLab.sentences.count)").foregroundStyle(.white.opacity(0.6))
                        }
                        Button("Play what it heard", action: lab.playBack).buttonStyle(Quiet()).disabled(!lab.hasSound)
                    }
                }
            }
            VStack(spacing: 0) {
                ForEach(HearModel.all) { row($0) }
            }
            HStack {
                Text(lab.problem ?? "The recording goes through the glasses' Bluetooth compression first.").foregroundStyle(.white.opacity(0.6))
                Spacer()
                if !lab.scores.isEmpty { Button("Clear the scores", action: lab.clearScores).buttonStyle(Quiet()) }
            }.font(.system(size: 12))
        }
        .onChange(of: lab.reading) { lab.heard = [:] }
    }

    private func row(_ m: HearModel) -> some View {
        let h = lab.heard[m.id]
        return HStack(alignment: .firstTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(m.name).fontWeight(.medium)
                Text(lab.failed.contains(m.id) ? "Didn't load" : lab.ready.contains(m.id) ? m.size : "Loading").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
            }.frame(width: 190, alignment: .leading)
            Group {
                if let h { Text(h.text).textSelection(.enabled).transition(.opacity) }
                else if lab.waiting.contains(m.id) { ProgressView().controlSize(.small) }
                else { Text(" ") }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                Text(h.map { seconds($0.ms) } ?? " ").monospacedDigit()
                Text(h?.wrong.map { $0 == 0 ? "All right" : "\($0) wrong" } ?? " ").font(.system(size: 12)).foregroundStyle((h?.wrong ?? 0) > 0 ? .white : .white.opacity(0.6))
            }.frame(width: 76, alignment: .trailing)
            Text(lab.total(m.id) ?? " ").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).frame(width: 130, alignment: .trailing)
        }
        .padding(.vertical, 11)
        .frame(minHeight: 58)
        .overlay(alignment: .top) { Rectangle().fill(.white.opacity(0.14)).frame(height: 1) }
        .animation(.easeOut(duration: 0.15), value: h?.text)
    }
}

/// A small button that stays readable on black.
struct Quiet: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 13)).foregroundStyle(.white.opacity(enabled ? 1 : 0.35))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(configuration.isPressed ? 0.3 : 0.12)))
            .contentShape(Capsule())
    }
}

func seconds(_ ms: Int) -> String { ms < 995 ? "0.\(String(format: "%02d", max(1, Int((Double(ms) / 10).rounded())))) s" : String(format: "%.1f s", Double(ms) / 1000) }
