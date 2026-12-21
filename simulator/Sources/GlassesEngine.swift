import Foundation

/// The glasses' side of the conversation: messages in, messages out.
/// No Bluetooth or sound here, so tests can run it without hardware.
/// Call everything on the main queue. Follows protocol/BLUETOOTH.md.
///
/// An open reply plays like the firmware: a 10 ms playhead that starts once 65 pieces are in hand, pauses when the
/// next piece hasn't come, and refills 40 pieces before going on.
final class GlassesEngine {
    enum Stage: String { case idle, recording, sending, waiting, receiving, playing }

    private(set) var stage = Stage.idle { didSet { if stage != oldValue { onStage(stage) } } }
    private(set) var turn: UInt32 = 0
    /// Seconds from releasing the button to starting the sound.
    private(set) var replyTime: TimeInterval?

    var send: (Data) -> Void = { _ in }
    /// A whole reply, to play now.
    var play: ([Int16]) -> Void = { _ in }
    /// An open reply starts playing. Its sound then comes 10 ms at a time through `feed`, as it plays.
    var begin: () -> Void = {}
    var feed: ([Int16]) -> Void = { _ in }
    /// The open reply's last piece has played. "I finished playing" follows shortly.
    var ended: () -> Void = {}
    /// Say in READY that these glasses can take an open reply. Off behaves like revision 1.2.1.
    var openReply = true
    var stopSound: () -> Void = {}
    var onStage: (Stage) -> Void = { _ in }
    var report: (String) -> Void = { _ in }

    private var voice: [Data] = []
    private var answer: [Int: [UInt8]] = [:]
    private var total = 0
    private var released = Date()
    private var timer: DispatchWorkItem?
    private var tries = 0
    // Open reply
    private var open = false
    private var ends = 0
    private var firstAt = Date(), lastAt = Date()
    private var head = 0
    private var hold = false
    private var due = Date()
    private var playhead: DispatchSourceTimer?
    /// Times the playhead ran dry in this reply.
    private(set) var stalls = 0

    func press() {
        if stage != .idle { cancel() }
        stage = .recording
    }

    func release(voice samples: [Int16]) {
        guard stage == .recording else { return }
        turn = turn == .max ? 1 : turn + 1
        released = Date()
        replyTime = nil
        answer = [:]
        total = 0
        tries = 0
        voice = G4.encode(samples, id: turn).prefix(800).enumerated().map {
            G4.packet(1, turn, $0.offset, 0, Array($0.element[10..<93]))
        }
        guard !voice.isEmpty else { stage = .idle; return }
        stage = .sending
        voice.forEach(send)
        sendEnd()
    }

    func cancel() {
        guard stage != .idle else { return }
        if stage != .recording { send(G4.packet(18, turn)) }
        reset()
        report("Canceled")
    }

    /// The old turn ends here and never comes back.
    func linkLost() {
        let busy = stage != .idle
        reset()
        if busy { report("Connection lost, reply dropped") }
    }

    func soundFinished() {
        guard stage == .playing else { return }
        send(G4.packet(17, turn))
        reset()
        report("Finished playing")
    }

    func receive(_ data: Data) {
        guard let f = G4.Frame(data), f.id == turn else { return }
        switch (f.kind, stage) {
        case (11, .sending) where f.k < voice.count:
            send(voice[f.k])
            sendEnd()
        case (13, .sending):
            stage = .waiting
            tries = 0
            askForReply()
        case (3, .waiting), (3, .receiving), (3, .playing):
            if f.n == 0 {
                guard openReply, total == 0, f.k < (ends > 0 ? ends : 1200), answer[f.k] == nil else { return }
                open = true
            } else {
                guard stage != .playing, !open, f.n <= 1200, f.k < f.n, total == 0 || total == f.n else { return }
                total = f.n
            }
            if stage == .waiting { stage = .receiving }
            if answer.isEmpty { firstAt = Date() }
            lastAt = Date()
            tries = 0
            answer[f.k] = f.body
            if open { openProgress() } else if answer.count == total { startSound() } else { after(0.4) { $0.askForMissing() } }
        case (20, .receiving), (20, .playing):
            guard open, ends == 0, f.n > 0, f.n <= 1200, f.n > (answer.keys.max() ?? -1) else { return }
            ends = f.n
            openProgress()
        case (18, _) where stage != .idle && stage != .recording:
            reset()
            report("The phone canceled")
        default: break
        }
    }

    private func reset() {
        timer?.cancel()
        timer = nil
        playhead?.cancel()
        playhead = nil
        open = false
        ends = 0
        head = 0
        hold = false
        if stage == .playing { stopSound() }
        voice = []
        answer = [:]
        total = 0
        stage = .idle
    }

    private func after(_ seconds: Double, _ work: @escaping (GlassesEngine) -> Void) {
        timer?.cancel()
        let item = DispatchWorkItem { [weak self] in if let self { work(self) } }
        timer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func sendEnd() {
        send(G4.packet(10, turn, voice.count, 0))
        after(1) { $0.retry { $0.sendEnd() } }
    }

    private func askForReply() {
        send(G4.packet(14, turn, 0, 0, openReply ? [1] : []))
        after(1) { $0.retry { $0.askForReply() } }
    }

    private func askForMissing() {
        retry { engine in
            let missing = (0..<engine.total).filter { engine.answer[$0] == nil }
            guard let first = missing.first else { return }
            var bits = [UInt8](repeating: 0, count: 83)
            for k in missing where k - first < 664 { bits[(k - first) / 8] |= 1 << UInt8((k - first) % 8) }
            engine.send(G4.packet(15, engine.turn, first, engine.total, bits))
            engine.after(0.4) { $0.askForMissing() }
        }
    }

    private func retry(_ work: (GlassesEngine) -> Void) {
        tries += 1
        if tries > 20 {
            reset()
            report("The phone stopped answering")
        } else { work(self) }
    }

    /// The first piece not in hand.
    private var firstGap: Int {
        var k = 0
        while answer[k] != nil { k += 1 }
        return k
    }

    private func openProgress() {
        if stage == .receiving {
            let gap = firstGap, count = answer.count
            let fast = lastAt.timeIntervalSince(firstAt) <= Double(count - 1) * 0.009
            if (ends > 0 && count == ends) || (ends == 0 && gap >= 65 && gap == count && fast) { beginOpen() }
        }
        guard ends == 0 || answer.count < ends else { return }
        after(0.4) { $0.askForMissingOpen() }
    }

    /// After a lull: the first piece not in hand, and the gaps below the highest one (or the total, once known).
    private func askForMissingOpen() {
        guard ends == 0 || answer.count < ends else { return }
        retry { engine in
            let first = engine.firstGap
            let top = engine.ends > 0 ? engine.ends : (engine.answer.keys.max() ?? -1)
            var bits = [UInt8](repeating: 0, count: 83)
            for k in first..<max(first, top) where engine.answer[k] == nil && k - first < 664 { bits[(k - first) / 8] |= 1 << UInt8((k - first) % 8) }
            engine.send(G4.packet(15, engine.turn, first, engine.ends, bits))
            engine.after(0.4) { $0.askForMissingOpen() }
        }
    }

    private func beginOpen() {
        let seconds = Date().timeIntervalSince(released)
        replyTime = seconds
        stalls = 0
        stage = .playing
        report(String(format: "Playing, %.1f seconds after release, while the reply is still coming", seconds))
        begin()
        due = Date()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
        t.setEventHandler { [weak self] in self?.tick() }
        playhead = t
        t.resume()
    }

    /// Plays every piece that is due, like the firmware's speaker loop.
    private func tick() {
        while stage == .playing, Date() >= due {
            if ends > 0, head >= ends {
                ended()
                playhead?.cancel()
                playhead = nil
                timer?.cancel()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.soundFinished() }
                return
            }
            guard head < 1200 else { return }
            guard let body = answer[head] else {
                if !hold { hold = true; stalls += 1; report("Ran dry at \(head * 10) ms, waiting for more") }
                due = Date()
                return
            }
            if hold {
                let gap = firstGap
                guard gap - head >= 40 || (ends > 0 && gap >= ends) else { due = Date(); return }
                hold = false
            }
            var one = A2.Audio()
            guard one.append(Data([1, 2, 1, 0, 0] + body)) else {
                reset()
                report("The reply was damaged")
                return
            }
            feed(Array(one.pcm[0..<160]))
            head += 1
            due += 0.01
        }
    }

    private func startSound() {
        timer?.cancel()
        var pcm: [Int16] = []
        for k in 0..<total {
            var one = A2.Audio()
            guard let body = answer[k], one.append(Data([1, 2, 1, 0, 0] + body)) else {
                reset()
                report("The reply was damaged")
                return
            }
            pcm += one.pcm[0..<160]
        }
        let seconds = Date().timeIntervalSince(released)
        replyTime = seconds
        stage = .playing
        report(String(format: "Playing, %.1f seconds after release", seconds))
        play(pcm)
    }
}
