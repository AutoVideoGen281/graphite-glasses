import Foundation

/// The glasses' side of the conversation: messages in, messages out.
/// No Bluetooth or sound here, so tests can run it without hardware.
/// Call everything on the main queue. Follows protocol/BLUETOOTH.md.
final class GlassesEngine {
    enum Stage: String { case idle, recording, sending, waiting, receiving, playing }

    private(set) var stage = Stage.idle { didSet { if stage != oldValue { onStage(stage) } } }
    private(set) var turn: UInt32 = 0
    /// Seconds from releasing the button to starting the sound.
    private(set) var replyTime: TimeInterval?

    var send: (Data) -> Void = { _ in }
    var play: ([Int16]) -> Void = { _ in }
    var stopSound: () -> Void = {}
    var onStage: (Stage) -> Void = { _ in }
    var report: (String) -> Void = { _ in }

    private var voice: [Data] = []
    private var answer: [Int: [UInt8]] = [:]
    private var total = 0
    private var released = Date()
    private var timer: DispatchWorkItem?
    private var tries = 0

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
        case (3, .waiting), (3, .receiving):
            guard f.n > 0, f.n <= 1200, f.k < f.n, total == 0 || total == f.n else { return }
            total = f.n
            stage = .receiving
            answer[f.k] = f.body
            if answer.count == total { startSound() } else { after(0.4) { $0.askForMissing() } }
        case (18, _) where stage != .idle && stage != .recording:
            reset()
            report("The phone canceled")
        default: break
        }
    }

    private func reset() {
        timer?.cancel()
        timer = nil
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
        send(G4.packet(14, turn))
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
