import AVFoundation
import Foundation
import UIKit
import os

/// One spoken question from the glasses, answered on the phone: speech to text (see `Hearer`), the question to ChatGPT,
/// and the answer back to speech (see `Speaker`). It works while the phone is locked.
/// Nothing but the question's text leaves the phone.
///
/// The answer is spoken sentence by sentence while ChatGPT is still writing, and the sound goes to the glasses as it
/// is made. Connectors work by voice too: what they prepare waits for a spoken yes (see `Connectors`).
final class Voice: @unchecked Sendable {
    private let gpt: ChatGPT
    private let connectors: Connectors
    private let log = Logger(subsystem: "com.graphiteglasses.graphite", category: "voice")
    /// The speech models run here, one at a time.
    private let queue = DispatchQueue(label: "glasses-voice", qos: .utility)
    let models = Models()
    private let hearer: Hearer
    private var task: Task<Void, Never>?
    private var builtIn: AVSpeechSynthesizer?
    let speaker: Speaker
    // Only the main thread touches these.
    /// The last few questions and answers, so "and tomorrow?" makes sense. Forgotten after a few quiet minutes.
    private var memory: [ChatGPT.Message] = []
    private var lastTalk = Date.distantPast
    /// Something a connector prepared, waiting for "yes".
    private var waiting: (action: Action, since: Date)?

    init(gpt: ChatGPT, connectors: Connectors) {
        self.gpt = gpt
        self.connectors = connectors
        hearer = Hearer(models)
        speaker = Speaker(models)
        models.onReady = { [weak self] id in
            guard let self else { return }
            if id == UserDefaults.standard.string(forKey: Self.next) { self.use(id) }
            // One sentence, so Settings can say if this phone is too slow for it.
            if id != Models.hearing { self.queue.async { _ = self.speaker.speak("This is how your glasses will sound from now on.", level: id); self.models.onChange() } }
            if id == Models.hearing { self.prepare() }
            DispatchQueue.main.async { self.restLater() }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in self?.rest() }
        prepare()
    }

    /// When the queue started loading models, while it does.
    private let loading = OSAllocatedUnfairLock<Date?>(initialState: nil)

    /// Call on the queue.
    private func load(_ work: () -> Void) {
        loading.withLock { $0 = Date() }
        work()
        loading.withLock { $0 = nil }
    }

    /// After a download, and after every new version of the app, iOS prepares the models for this phone's Neural Engine.
    /// That takes a minute or more, so it happens as soon as the app runs, not during the first question. Otherwise it takes a second or two.
    private func prepare() {
        DispatchQueue.main.async {
            var time = UIBackgroundTaskIdentifier.invalid
            func giveBack() {
                guard time != .invalid else { return }
                UIApplication.shared.endBackgroundTask(time)
                time = .invalid
            }
            time = UIApplication.shared.beginBackgroundTask(withName: "models") { giveBack() }
            self.queue.async {
                self.load {
                    self.hearer.ready()
                    self.speaker.prepare()
                }
                DispatchQueue.main.async { giveBack(); self.restLater() }
            }
        }
    }

    /// Answers with this level from now on. One that isn't on the phone yet is downloaded first, and the voice changes when it's here.
    func use(_ level: String) {
        speaker.level = level
        if speaker.level == level { UserDefaults.standard.removeObject(forKey: Self.next) } else {
            UserDefaults.standard.set(level, forKey: Self.next)
            models.get(level)
        }
        models.onChange()
    }

    /// What the wearer is saying. Its parts become text while they are still talking.
    private final class Question: @unchecked Sendable {
        /// Only the main thread touches it.
        var parts = Parts()
        // Only the queue touches these.
        var words: [String] = []
        var count = 0
        /// The model isn't on the phone.
        var deaf = false
        private let lock = NSLock()
        private var ended = false
        var over: Bool { get { lock.withLock { ended } } set { lock.withLock { ended = newValue } } }
    }
    /// Only the main thread touches it.
    private var question: Question?

    /// The wearer started talking: the models load while they speak. Call on the main thread.
    func wake() {
        question?.over = true
        question = Question()
        queue.async {
            self.load {
                self.hearer.ready()
                self.speaker.ready()
            }
        }
        warm()
        restLater()
    }

    /// ChatGPT's connection opens, and stays open, while they speak.
    private func warm() { Task { await gpt.warm() } }

    /// More of what the wearer is saying, in order. Call on the main thread.
    func listen(_ more: [Int16]) {
        guard let q = question else { return }
        for part in q.parts.add(more) {
            restLater()
            warm()
            queue.async { if !q.over { self.hear(part, q) } }
        }
    }

    /// On the queue.
    private func hear(_ sound: [Int16], _ q: Question) {
        guard !q.deaf, Self.loudness(sound) >= Self.quiet else { return }
        let start = Date()
        guard let text = hearer.hear(sound) else { q.deaf = true; return }
        q.count += 1
        if text.contains(where: { $0.isLetter || $0.isNumber }) { q.words.append(text) }
        log.info("Part \(q.count): \(sound.count / 16) ms of voice heard in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
    }

    private var resting: DispatchWorkItem?
    /// Up to 1.6 GB of models shouldn't stay in memory all day. They go after a few quiet minutes, or when iOS runs low.
    private func restLater() {
        resting?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.rest() }
        resting = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.restAfter, execute: item)
    }
    private func rest() {
        queue.async {
            self.hearer.release()
            self.speaker.release()
        }
    }

    /// A sample in Settings started or ended by itself. `levels` is how loud it is, 25 times a second, from 0 to 1. Empty when it ended.
    var onPreview: (_ which: String, _ ms: Int, _ levels: [Double]) -> Void = { _, _, _ in }
    private var player: AVAudioPlayer?
    private var previews = 0

    /// Plays a voice on the phone's speaker, for Settings. It doesn't choose the voice. The samples are inside the app,
    /// made by the same models, so a level can be heard before it is downloaded.
    func preview(_ which: String, level: String) {
        DispatchQueue.main.async {
            self.player?.stop()
            self.previews += 1
            self.play(which, Bundle.main.url(forResource: "\(level)-\(which)", withExtension: "wav", subdirectory: "speech/samples").flatMap { try? Data(contentsOf: $0) }, self.previews)
        }
    }

    func stopPreview() {
        DispatchQueue.main.async {
            self.previews += 1
            self.silence()
        }
    }

    private func play(_ which: String, _ wav: Data?, _ mine: Int) {
        // Other sound gets quieter during the sample.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        guard let wav, let player = try? AVAudioPlayer(data: wav), player.play() else { return onPreview(which, 0, []) }
        self.player = player
        let ms = Int(player.duration * 1000)
        // 16-bit samples after the 44 bytes of the file's header.
        let sound = wav.dropFirst(44).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        onPreview(which, ms, Sound.levels(sound))
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms + 150)) {
            guard mine == self.previews else { return }
            self.silence()
            self.onPreview(which, 0, [])
        }
    }

    private func silence() {
        guard let player else { return }
        player.stop()
        self.player = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Call on the main thread. Gives the sound to the glasses through `reply`, on the main thread, as it is made.
    /// No sound cancels the turn.
    func answer(_ voice: [Int16], reply: PhoneLink.Reply) {
        task?.cancel()
        restLater()
        let q = question ?? Question()
        question = nil
        let last = Array(voice[q.parts.used...])
        task = Task { @MainActor in
            // iOS gives an app in the background about 30 seconds once it asks for them.
            // A long answer can take longer. Then this has to be given back, or iOS ends the app. The glasses keep asking for
            // the next piece, and each time they do, iOS lets the app go on.
            var time = UIBackgroundTaskIdentifier.invalid
            func giveBack() {
                guard time != .invalid else { return }
                UIApplication.shared.endBackgroundTask(time)
                time = .invalid
            }
            time = UIApplication.shared.beginBackgroundTask(withName: "glasses-voice") { [log] in
                log.info("The background time is over, the answer goes on")
                giveBack()
            }
            let out = Out(reply)
            await self.talk(last, q, out)
            out.end()
            giveBack()
        }
    }

    /// The glasses canceled the turn. Call on the main thread.
    func cancel() {
        question?.over = true
        question = nil
        task?.cancel()
        task = nil
    }

    /// Sound on its way to the glasses: at most what they can take, faded out if it had to be cut.
    @MainActor private final class Out {
        private let reply: PhoneLink.Reply
        private(set) var samples = 0
        private var full = false, ended = false
        /// A minute, or 12 seconds on older glasses. Just under it, so the fade is never lost.
        private let longest: Int
        let short: Bool
        init(_ reply: PhoneLink.Reply) {
            self.reply = reply
            longest = reply.longest - 1600
            short = reply.longest < 30 * 16000
        }

        func add(_ pcm: [Int16]) {
            guard !full, !ended, !pcm.isEmpty else { return }
            let room = longest - samples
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

    /// `last` is the end of the question. The parts before it are already in `q`.
    @MainActor private func talk(_ last: [Int16], _ q: Question, _ out: Out) async {
        let start = Date()
        func ms() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        // Loading takes a second or two. Much longer means iOS is still preparing the models, and the glasses would only hear silence.
        while let since = loading.withLock({ $0 }) {
            if Task.isCancelled { return }
            if Date().timeIntervalSince(since) > Self.patience {
                log.info("Still preparing the models, so this question isn't heard")
                q.over = true
                return out.add(await phoneVoice("I'm still getting ready after an update. Try again in a minute or two."))
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let (question, parts) = await finish(last, q) else {
            return out.add(await say(models.state(Models.hearing) == .loading ? "I'm still downloading what I need to hear you. Try again in a few minutes."
                : "I need one download before I can hear you. Open Graphite's settings on your phone."))
        }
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
            try await gpt.ask(memory + [ChatGPT.Message(role: "user", text: "\(question)\n\n\(Self.spoken(short: out.short))")], tools: tools, quick: true) {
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
        log.info("Heard in \(heard) ms (\(parts) parts), first text at \(firstText.at) ms, first sound ready at \(first ?? 0) ms, all text and sound at \(asked) ms, done at \(ms()) ms, \(out.samples / 16) ms of sound")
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

    /// The whole question as text, and how many parts it had. Nil when the model isn't on the phone.
    private func finish(_ last: [Int16], _ q: Question) async -> (String, Int)? {
        await withCheckedContinuation { done in queue.async {
            self.hear(last, q)
            done.resume(returning: q.deaf ? nil : (q.words.joined(separator: " "), q.count))
        } }
    }

    /// Sound for the glasses: the chosen voice, or the phone's own voice in a build without voices.
    @MainActor private func say(_ text: String) async -> [Int16] {
        let made: [Int16]? = await withCheckedContinuation { done in queue.async { done.resume(returning: self.speaker.speak(text)) } }
        if let made { return made }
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
    /// About 2.5 words are said in a second.
    private static func spoken(short: Bool) -> String {
        "(Asked out loud through the glasses. The answer will be read aloud: one or two short sentences"
            + (short ? "" : ". If they ask for more, like an explanation, a story or something to be read out, take the room you need, up to 120 words")
            + ". No lists, links or symbols. Write numbers and units as they are said, in words: \"thirty kilometers per hour\", not \"30 km/h\". Messages you prepare stay as usual.)"
    }
    /// Questions and answers kept for the next question, and how long they last without talking.
    private static let remember = 6
    private static let forget: TimeInterval = 5 * 60
    /// How long a question waits for the models to load.
    private static let patience: TimeInterval = 8
    /// How long the models stay in memory without talking.
    private static let restAfter: TimeInterval = 5 * 60
    /// Where the level to change to is kept until its download is finished.
    private static let next = "next"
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

/// Sound for the glasses: 16 kHz, one channel.
enum Sound {
    /// Changes the rate to 16 kHz. Everything above what 16 kHz can hold is filtered out first (a windowed sinc):
    /// without that it folds back as a metallic edge.
    static func to16k(_ pcm: [Int16], rate: Int) -> [Int16] {
        guard rate != 16000, !pcm.isEmpty else { return pcm }
        let step = Double(rate) / 16000, cut = min(1, 0.95 / step), reach = 16
        return (0..<Int(Double(pcm.count) / step)).map { n in
            let at = Double(n) * step, middle = Int(at)
            var sum = 0.0, weights = 0.0
            for i in max(0, middle - reach + 1)...min(pcm.count - 1, middle + reach) {
                let x = Double(i) - at
                let sinc = abs(x) < 1e-9 ? 1 : sin(.pi * x * cut) / (.pi * x * cut)
                let weight = sinc * (0.5 + 0.5 * cos(.pi * x / Double(reach + 1)))
                sum += Double(pcm[i]) * weight
                weights += weight
            }
            return Int16(max(-32768, min(32767, (sum / weights).rounded())))
        }
    }

    /// How loud the sound is, 25 times a second, from 0 to 1.
    static func levels(_ pcm: [Int16]) -> [Double] {
        let size = 640
        let loud = (0..<pcm.count / size).map { f in
            (pcm[f * size..<(f + 1) * size].reduce(0.0) { $0 + Double($1) * Double($1) } / Double(size)).squareRoot()
        }
        let most = max(1, loud.max() ?? 0)
        return loud.map { ($0 / most).squareRoot() }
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

    /// Where the next piece to speak ends, if it has. A long first sentence starts at a comma, so the wearer doesn't wait for all of it.
    private func end() -> Int? {
        let whole = sentence()
        guard spoken == 0, whole ?? text.count > Self.long else { return whole }
        return (30..<Self.long).last { (text[$0] == "," || text[$0] == ";") && text[$0 + 1].isWhitespace }.map { $0 + 1 } ?? whole
    }
    private static let long = 80

    /// Where the next whole sentence ends: after . ! ? or a line break, followed by a space.
    private func sentence() -> Int? {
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
