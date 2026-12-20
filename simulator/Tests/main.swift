import Foundation

// Plays the phone against the pretend glasses, with no Bluetooth.
let pcm = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let clip = stride(from: 0, to: pcm.count, by: 2).map { Int16(bitPattern: UInt16(pcm[$0]) | UInt16(pcm[$0 + 1]) << 8) }

final class Phone {
    let glasses = GlassesEngine()
    var loseVoice: Set<Int> = [], loseReply: Set<Int> = [], cutAfter = Int.max
    var plays: [[Int16]] = [], done = 0, sent: [Data] = [], confirms: [Bool] = [], heardSamples = 0
    private(set) var link: PhoneLink!

    init() {
        glasses.send = { d in
            if let f = G4.Frame(d), f.kind == 1, self.loseVoice.remove(f.k) != nil { return }
            DispatchQueue.main.async { self.link.receive(d) }
        }
        glasses.play = { self.plays.append($0); DispatchQueue.main.async { self.glasses.soundFinished() } }
        link = PhoneLink(
            answer: { self.heardSamples = $0.count; return clip },
            write: { d, confirm in
                self.sent.append(d)
                self.confirms.append(confirm)
                let f = G4.Frame(d)!
                if f.kind == 3, f.k >= self.cutAfter { return }
                if f.kind != 3 || self.loseReply.remove(f.k) == nil { self.glasses.receive(d) }
                DispatchQueue.main.async { if self.link.waiting { self.link.confirmed() } }
            },
            report: { if $0 == .played { self.done += 1 } })
        link.connected()
    }
    func turn() { glasses.press(); glasses.release(voice: [Int16](repeating: 0, count: 8000)) }
    func cut() { link.disconnected(); glasses.linkLost() }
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
c.cutAfter = 80
c.turn()
wait("reply is half way") { c.glasses.stage == .receiving && c.sent.count > 80 }
c.cut()
c.link.connected()
c.cutAfter = .max
let old = c.sent
old.forEach(c.glasses.receive)
c.link.confirmed()
c.link.receive(G4.packet(14, 1))
precondition(c.plays.isEmpty && c.sent.count == old.count && c.glasses.stage == .idle, "FAILED: old reply came back")
print("PASS an old reply never plays after a lost connection")
c.turn()
wait("a new press works after reconnecting") { c.done == 1 && c.plays.count == 1 }
old.forEach(c.glasses.receive)
c.sent.forEach(c.glasses.receive)
precondition(c.plays.count == 1, "FAILED: played twice")
print("PASS late pieces don't play it twice")

let d = Phone()
d.turn()
wait("the second phone test plays too") { d.done == 1 }
precondition(d.heardSamples == 8000, "FAILED: the voice arrived with \(d.heardSamples) samples")
precondition(d.confirms.indices.filter { d.confirms[$0] } == [0, 20, 40, 60, 80, 100, 120, 140, 160, 166], "FAILED: wrong pieces confirmed")
print("PASS the first message, every 20th piece and the last one are confirmed")
for _ in 0..<4 { d.turn() }
d.turn()
wait("pressing again and again plays only the last one") { d.done == 2 && d.glasses.stage == .idle }
precondition(d.plays.count == 2, "FAILED: \(d.plays.count) played")

let e = Phone()
e.link.receive(G4.packet(10, .max, 1))
e.link.receive(G4.packet(18, .max))
e.link.confirmed()
e.link.receive(G4.packet(10, .max - 1, 1))
precondition(e.link.turn == 0, "FAILED: an older turn was accepted")
e.link.receive(G4.packet(10, 1, 1))
precondition(e.link.turn == 1, "FAILED: turn numbers must wrap around")
print("PASS turn numbers wrap around")
