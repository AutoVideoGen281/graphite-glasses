import Foundation

// Plays the phone against the pretend glasses, with no Bluetooth.
let pcm = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let clip = stride(from: 0, to: pcm.count, by: 2).map { Int16(bitPattern: UInt16(pcm[$0]) | UInt16(pcm[$0 + 1]) << 8) }

final class Phone {
    let glasses = GlassesEngine()
    var loseVoice: Set<Int> = [], loseReply: Set<Int> = [], stopAfter = Int.max
    var plays: [[Int16]] = [], done = 0, sent: [Data] = []
    private var input: G4.Input?
    private var answer: [Data] = []

    init() {
        glasses.send = { d in DispatchQueue.main.async { self.hear(d) } }
        glasses.play = { self.plays.append($0); DispatchQueue.main.async { self.glasses.soundFinished() } }
    }
    func turn() { glasses.press(); glasses.release(voice: [Int16](repeating: 0, count: 8000)) }
    private func hear(_ d: Data) {
        let f = G4.Frame(d)!
        if f.kind == 1, loseVoice.remove(f.k) != nil { return }
        if input?.id != f.id { input = G4.Input(id: f.id); answer = [] }
        switch f.kind {
        case 1, 10: if let r = input!.ingest(f) { glasses.receive(r) }
        case 14 where answer.isEmpty:
            answer = G4.encode(clip, id: f.id)
            sent = answer
            for (k, a) in answer.enumerated().prefix(stopAfter) where loseReply.remove(k) == nil { glasses.receive(a) }
        case 15: f.missing.forEach { glasses.receive(answer[$0]) }
        case 17: done += 1
        default: break
        }
    }
}
func wait(_ what: String, _ ok: () -> Bool) {
    let end = Date().addingTimeInterval(8)
    while !ok() {
        precondition(Date() < end, "FAILED: \(what)")
        RunLoop.main.run(until: Date().addingTimeInterval(0.005))
    }
    print("PASS \(what)")
}

let a = Phone()
a.turn()
wait("one press plays the clip once") { a.done == 1 && a.plays.count == 1 }
let signal = clip.reduce(0.0) { $0 + Double($1) * Double($1) }
let noise = zip(a.plays[0], clip).reduce(0.0) { $0 + pow(Double($1.0) - Double($1.1), 2) }
// The compression always loses a little. About 24 dB is normal for this clip.
precondition(a.plays[0].count == clip.count && 10 * log10(signal / noise) > 20, "FAILED: the sound was damaged")
print("PASS the sound survives the trip")

let b = Phone()
b.loseVoice = [0, 7]
b.loseReply = [0, 40, 41, 165]
b.turn()
wait("lost pieces are asked for again") { b.done == 1 && b.plays.first?.count == clip.count }

let c = Phone()
c.stopAfter = 80
c.turn()
wait("reply is half way") { c.glasses.stage == .receiving }
c.glasses.linkLost()
c.sent.forEach(c.glasses.receive)
precondition(c.plays.isEmpty && c.glasses.stage == .idle, "FAILED: old reply played after a lost connection")
print("PASS an old reply never plays after a lost connection")
c.stopAfter = .max
c.turn()
wait("a new press works after reconnecting") { c.done == 1 && c.plays.count == 1 }
c.sent.forEach(c.glasses.receive)
precondition(c.plays.count == 1, "FAILED: played twice")
print("PASS late pieces don't play it twice")
