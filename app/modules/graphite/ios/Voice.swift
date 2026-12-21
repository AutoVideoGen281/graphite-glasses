import AVFoundation
import Foundation
import UIKit
import os
import whisper

/// One spoken question from the glasses, answered on the phone: speech to text with whisper.cpp, the question to
/// ChatGPT, and the answer back to speech with a Piper voice. It works while the phone is locked.
/// Nothing but the question's text leaves the phone.
///
/// The answer is spoken sentence by sentence while ChatGPT is still writing, and the sound goes to the glasses as it
/// is made. Connectors work by voice too: what they prepare waits for a spoken yes (see `Connectors`).
final class Voice: @unchecked Sendable {
    private let gpt: ChatGPT
    private let connectors: Connectors
    private let log = Logger(subsystem: "com.graphiteglasses.graphite", category: "voice")
    /// whisper.cpp and Piper run here, one at a time.
    private let queue = DispatchQueue(label: "glasses-voice", qos: .utility)
    private var whisper: OpaquePointer?
    private var task: Task<Void, Never>?
    private var builtIn: AVSpeechSynthesizer?
    let speaker = Speaker()
    // Only the main thread touches these.
    /// The last few questions and answers, so "and tomorrow?" makes sense. Forgotten after a few quiet minutes.
    private var memory: [ChatGPT.Message] = []
    private var lastTalk = Date.distantPast
    /// Something a connector prepared, waiting for "yes".
    private var waiting: (action: Action, since: Date)?

    init(gpt: ChatGPT, connectors: Connectors) {
        self.gpt = gpt
        self.connectors = connectors
    }

    /// Plays a voice on the phone's speaker, for Settings.
    func preview(_ which: String) { queue.async { self.speaker.preview(which) } }

    /// Call on the main thread. Gives the sound to the glasses through `reply`, on the main thread, as it is made.
    /// No sound cancels the turn.
    func answer(_ voice: [Int16], reply: PhoneLink.Reply) {
        task?.cancel()
        task = Task { @MainActor in
            // iOS gives an app in the background about 30 seconds once it asks for them.
            let time = UIApplication.shared.beginBackgroundTask(withName: "glasses-voice")
            let out = Out(reply)
            await self.talk(voice, out)
            out.end()
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    /// The glasses canceled the turn. Call on the main thread.
    func cancel() {
        task?.cancel()
        task = nil
    }

    /// Sound on its way to the glasses: at most 12 seconds, faded out if it had to be cut.
    @MainActor private final class Out {
        private let reply: PhoneLink.Reply
        private(set) var samples = 0
        private var full = false, ended = false
        init(_ reply: PhoneLink.Reply) { self.reply = reply }

        func add(_ pcm: [Int16]) {
            guard !full, !ended, !pcm.isEmpty else { return }
            let room = Sound.longest - samples
            var part = pcm
            if pcm.count >= room { part = Sound.fadeOut(Array(pcm.prefix(room))); full = true }
            samples += part.count
            reply.add(part)
        }

        func end() {
            guard !ended else { return }
            ended = true
            reply.end()
        }
    }

    @MainActor private func talk(_ voice: [Int16], _ out: Out) async {
        let start = Date()
        func ms() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        guard Self.loudness(voice) >= Self.quiet else { return out.add(await say("I didn't catch that.")) }
        guard let question = await hear(voice) else { return out.add(await say("Speech isn't set up in this version of Graphite.")) }
        let heard = ms()
        guard question.contains(where: { $0.isLetter || $0.isNumber }) else { return out.add(await say("I didn't catch that.")) }
        if Task.isCancelled { return }

        if Date().timeIntervalSince(lastTalk) > Self.forget { memory = [] }
        lastTalk = Date()
        // "Should I send it?" was asked last time: a plain yes or no is the answer. Anything else drops it.
        if let w = waiting {
            waiting = nil
            let said = Connectors.reply(question)
            log.info("Waiting for yes: heard \(String(describing: said))")
            if Date().timeIntervalSince(w.since) < Self.waitFor {
                switch said {
                case .yes:
                    let said = await w.action.perform()
                    out.add(await say(said))
                    return remember(question, said)
                case .no:
                    let said = "OK, I won't send it."
                    out.add(await say(said))
                    return remember(question, said)
                case .other: break
                }
            }
        }

        let drafted = Drafted()
        let tools = connectors.tools(files: [], aloud: true) { [connectors] d in drafted.set(connectors.message(d)) }
        let text = Pieces()
        var first: Int?
        let firstText = FirstText()
        let (sentences, feed) = AsyncStream.makeStream(of: String.self)
        let cutter = Sentences { feed.yield($0) }
        let speaking = Task { @MainActor in
            for await sentence in sentences {
                if Task.isCancelled { break }
                out.add(await self.say(sentence))
                if first == nil { first = ms() }
            }
        }
        var problem: ChatGPT.Problem.Kind?
        do {
            try await gpt.ask(memory + [ChatGPT.Message(role: "user", text: "\(question)\n\n\(Self.spoken)")], tools: tools, quick: true) {
                firstText.mark(Int(Date().timeIntervalSince(start) * 1000))
                text.add($0)
                cutter.add($0)
            }
        } catch let p as ChatGPT.Problem {
            problem = p.kind
        } catch {
            problem = .other
        }
        if problem == .canceled || Task.isCancelled {
            feed.finish()
            speaking.cancel()
            return
        }
        cutter.finish()
        feed.finish()
        await speaking.value
        let asked = ms()
        var answer = text.all.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem, out.samples == 0 {
            answer = Self.trouble(problem)
            out.add(await say(answer))
        } else if answer.isEmpty, out.samples == 0 {
            answer = "Sorry, I have no answer to that."
            out.add(await say(answer))
        }
        if let action = drafted.get() {
            log.info("Prepared \(action.spoken), waiting for yes")
            waiting = (action, Date())
            if answer.range(of: "send it", options: .caseInsensitive) == nil { out.add(await say("Should I send it?")) }
        }
        remember(question, answer)
        log.info("Heard in \(heard) ms, first text at \(firstText.at) ms, first sound ready at \(first ?? 0) ms, all text and sound at \(asked) ms, done at \(ms()) ms, \(out.samples / 16) ms of sound")
    }

    @MainActor private func remember(_ question: String, _ answer: String) {
        memory += [ChatGPT.Message(role: "user", text: question), ChatGPT.Message(role: "assistant", text: answer)]
        if memory.count > Self.remember { memory.removeFirst(memory.count - Self.remember) }
    }

    private static func trouble(_ kind: ChatGPT.Problem.Kind) -> String {
        switch kind {
        case .signIn: "Sign in to ChatGPT in the Graphite app first."
        case .offline: "I can't reach ChatGPT right now."
        case .limit: "You've reached your ChatGPT limit for now."
        case .planOff, .notAllowed: "Your ChatGPT plan can't answer from the glasses."
        case .busy: "ChatGPT is busy. Try again in a moment."
        default: "Something went wrong. Try again."
        }
    }

    /// Speech to text, or nil when the app has no speech model.
    private func hear(_ voice: [Int16]) async -> String? {
        await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            queue.async {
                if self.whisper == nil, let path = Bundle.main.path(forResource: "ggml-base.en-q5_1", ofType: "bin") {
                    var c = whisper_context_default_params()
                    c.use_gpu = false
                    self.whisper = whisper_init_from_file_with_params(path, c)
                }
                guard let ctx = self.whisper else { return done.resume(returning: nil) }
                done.resume(returning: Self.transcribe(ctx, voice.map { Float($0) / 32768 }))
            }
        }
    }

    private static func transcribe(_ ctx: OpaquePointer, _ pcm: [Float]) -> String {
        var p = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        p.translate = false
        p.no_timestamps = true
        p.single_segment = true
        p.no_context = true
        p.print_progress = false
        p.print_realtime = false
        p.print_special = false
        p.print_timestamps = false
        p.suppress_blank = true
        // More threads starve each other in the background, where iOS gives the app fewer cores.
        p.n_threads = 2
        let seconds = Double(pcm.count) / 16000
        // Whisper looks at 30 s windows (1500 steps). A question needs only its length plus 2 s; less makes it repeat itself.
        let steps = Int((seconds + 2) * 50)
        p.audio_ctx = steps < 1500 ? Int32((steps + 63) / 64 * 64) : 0
        // About what fits in the time spoken, so a loop can't run on.
        p.max_tokens = Int32(seconds * 6 + 8)
        let failed: Int32 = "en".withCString { lang in
            p.language = lang
            return pcm.withUnsafeBufferPointer { whisper_full(ctx, p, $0.baseAddress, Int32(pcm.count)) }
        }
        guard failed == 0 else { return "" }
        let text = (0..<whisper_full_n_segments(ctx)).map { String(cString: whisper_full_get_segment_text(ctx, $0)) }.joined()
        // Whisper writes sounds it hears in brackets, like [BLANK_AUDIO] or (wind blowing).
        let clean = text.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Short clips can make it repeat a sentence.
        let sentences = clean.replacingOccurrences(of: #"([.!?])\s+"#, with: "$1\n", options: .regularExpression).split(separator: "\n").map(String.init)
        return sentences.enumerated().filter { $0.offset == 0 || $0.element.lowercased() != sentences[$0.offset - 1].lowercased() }
            .map(\.element).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Sound for the glasses: the chosen Piper voice, or the phone's own voice in a build without Piper.
    @MainActor private func say(_ text: String) async -> [Int16] {
        let piper: [Int16]? = await withCheckedContinuation { done in queue.async { done.resume(returning: self.speaker.speak(text)) } }
        if let piper { return piper }
        return await phoneVoice(text)
    }

    /// The phone's own voice, as 16 kHz sound.
    @MainActor private func phoneVoice(_ text: String) async -> [Int16] {
        await withCheckedContinuation { (done: CheckedContinuation<[Int16], Never>) in
            let synth = AVSpeechSynthesizer()
            builtIn = synth
            var out: [Int16] = []
            var converter: AVAudioConverter?
            var over = false
            let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
            func end(_ sound: [Int16]) {
                guard !over else { return }
                over = true
                builtIn = nil
                done.resume(returning: sound)
            }
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
            synth.write(utterance) { buffer in
                MainActor.assumeIsolated {
                    guard let pcm = buffer as? AVAudioPCMBuffer else { return }
                    if pcm.frameLength == 0 { return end(out) }
                    if converter == nil { converter = AVAudioConverter(from: pcm.format, to: target) }
                    guard let converter else { return end([]) }
                    let room = AVAudioFrameCount(Double(pcm.frameLength) * 16000 / pcm.format.sampleRate) + 32
                    guard let piece = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return end([]) }
                    var given = false
                    _ = converter.convert(to: piece, error: nil) { _, status in
                        if given { status.pointee = .noDataNow; return nil }
                        given = true
                        status.pointee = .haveData
                        return pcm
                    }
                    if let data = piece.int16ChannelData { out += UnsafeBufferPointer(start: data[0], count: Int(piece.frameLength)) }
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { end([]) }
        }
    }

    private static func loudness(_ pcm: [Int16]) -> Double {
        guard !pcm.isEmpty else { return 0 }
        return (pcm.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(pcm.count)).squareRoot()
    }

    /// Below this the recording is silence. Real speech is in the hundreds or more.
    private static let quiet = 30.0
    private static let spoken = "(Asked out loud through the glasses. The answer will be read aloud: one or two short sentences, no lists, links or symbols.)"
    /// Questions and answers kept for the next question, and how long they last without talking.
    private static let remember = 6
    private static let forget: TimeInterval = 5 * 60
    /// How long "Should I send it?" waits for an answer.
    private static let waitFor: TimeInterval = 2 * 60

    private final class FirstText: @unchecked Sendable {
        private let lock = NSLock()
        private var ms = 0
        func mark(_ now: Int) { lock.withLock { if ms == 0 { ms = now } } }
        var at: Int { lock.withLock { ms } }
    }

    /// What a connector prepared during this answer. Tools run off the main thread.
    private final class Drafted: @unchecked Sendable {
        private let lock = NSLock()
        private var action: Action?
        func set(_ a: Action) { lock.withLock { action = a } }
        func get() -> Action? { lock.withLock { action } }
    }

    private final class Pieces: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        func add(_ s: String) { lock.withLock { text += s } }
        var all: String { lock.withLock { text } }
    }
}

/// Sound for the glasses: 16 kHz, one channel, at most 12 seconds (the glasses hold 1,200 pieces of 10 ms).
enum Sound {
    static let longest = 16000 * 119 / 10

    /// Changes the rate to 16 kHz.
    static func to16k(_ pcm: [Int16], rate: Int) -> [Int16] {
        guard rate != 16000, !pcm.isEmpty else { return pcm }
        let step = Double(rate) / 16000
        return (0..<Int(Double(pcm.count) / step)).map { n in
            let at = Double(n) * step, i = Int(at)
            let next = i + 1 < pcm.count ? pcm[i + 1] : pcm[i]
            return Int16(Double(pcm[i]) + Double(Int(next) - Int(pcm[i])) * (at - Double(i)))
        }
    }

    /// A WAV file of 16 kHz sound, to play on the phone.
    static func wav(_ pcm: [Int16]) -> Data {
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24 & 255)] }
        var d = [UInt8]("RIFF".utf8) + u32(36 + pcm.count * 2) + [UInt8]("WAVEfmt ".utf8) + u32(16) + [1, 0, 1, 0] + u32(16000) + u32(32000)
        d += [2, 0, 16, 0] + [UInt8]("data".utf8) + u32(pcm.count * 2)
        pcm.forEach { d += [UInt8(UInt16(bitPattern: $0) & 255), UInt8(UInt16(bitPattern: $0) >> 8)] }
        return Data(d)
    }

    /// Fades out the last quarter second.
    static func fadeOut(_ pcm: [Int16]) -> [Int16] {
        var out = pcm
        let fade = min(4000, out.count)
        for k in 0..<fade { out[out.count - fade + k] = Int16(Int(out[out.count - fade + k]) * (fade - k) / fade) }
        return out
    }
}

/// Cuts ChatGPT's text into sentences as it streams in, so each can be spoken while the rest is still being written.
/// The first goes once it has 30 characters, about a second of speech. Later ones are joined up to a comfortable length, which sounds smoother.
final class Sentences: @unchecked Sendable {
    private let lock = NSLock()
    private let speak: (String) -> Void
    private var text: [Character] = []
    private var spoken = 0

    init(_ speak: @escaping (String) -> Void) { self.speak = speak }

    func add(_ piece: String) {
        lock.withLock {
            text += piece
            while let end = end() {
                let sentence = Self.clean(String(text[..<end]))
                text.removeFirst(end)
                if sentence.contains(where: { $0.isLetter || $0.isNumber }) { spoken += 1; speak(sentence) }
            }
        }
    }

    func finish() {
        lock.withLock {
            let rest = Self.clean(String(text))
            text = []
            if rest.contains(where: { $0.isLetter || $0.isNumber }) { speak(rest) }
        }
    }

    /// Where the next whole sentence ends, if one has: after . ! ? or a line break, followed by a space.
    private func end() -> Int? {
        let least = spoken == 0 ? 30 : 60
        guard text.count > 1 else { return nil }
        for i in 0..<(text.count - 1) {
            let c = text[i]
            let ends = c == "\n" || ((c == "." || c == "!" || c == "?") && text[i + 1].isWhitespace && !abbreviation(i))
            if ends && i + 1 >= least { return i + 1 }
        }
        return nil
    }

    /// "Mr." and "e.g." don't end a sentence.
    private func abbreviation(_ dot: Int) -> Bool {
        guard text[dot] == "." else { return false }
        var word = ""
        var i = dot - 1
        while i >= 0, text[i].isLetter || text[i] == "." { word = String(text[i]) + word; i -= 1 }
        word = word.lowercased()
        return ["mr", "mrs", "ms", "dr", "st", "vs", "e.g", "i.e", "etc", "approx"].contains(word) || (word.count == 1 && word.first!.isLetter)
    }

    /// Drops what can't be said: markdown marks and links.
    static func clean(_ s: String) -> String {
        s.replacingOccurrences(of: #"https?://\S+"#, with: "a link", options: .regularExpression)
            .replacingOccurrences(of: #"[*_#`>|]+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
