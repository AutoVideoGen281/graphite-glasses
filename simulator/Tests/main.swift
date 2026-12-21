import Foundation

// Plays the phone against the pretend glasses, with no Bluetooth.
let pcm = [UInt8](try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
let clip = stride(from: 0, to: pcm.count, by: 2).map { Int16(bitPattern: UInt16(pcm[$0]) | UInt16(pcm[$0 + 1]) << 8) }

final class Phone {
    let glasses = GlassesEngine()
    var loseVoice: Set<Int> = [], loseReply: Set<Int> = [], cutAfter = Int.max
    var plays: [[Int16]] = [], done = 0, canceled = 0, sent: [Data] = [], confirms: [Bool] = [], heardSamples = 0, asked = 0
    /// For open replies: when playing started, and when the phone had made the last of the sound.
    var began: Date?, madeAll: Date?, loseTotal = 0
    private(set) var link: PhoneLink!

    /// `thinking`: how long the answer takes, like speech to text and ChatGPT. `sound`: what the answer is.
    /// `open`: the glasses take an open reply. `at`: the sound is made in 0.25 s chunks, chunk i after this many seconds.
    init(thinking: Double = 0, sound: [Int16] = clip, open: Bool = false, at: ((Int) -> Double)? = nil) {
        glasses.openReply = open
        glasses.begin = { self.began = Date(); self.plays.append([]) }
        glasses.feed = { self.plays[self.plays.count - 1] += $0 }
        glasses.send = { d in
            if let f = G4.Frame(d), f.kind == 1, self.loseVoice.remove(f.k) != nil { return }
            DispatchQueue.main.async { self.link.receive(d) }
        }
        glasses.play = { self.plays.append($0); DispatchQueue.main.async { self.glasses.soundFinished() } }
        link = PhoneLink(
            stream: { voice, reply in
                self.heardSamples = voice.count
                self.asked += 1
                guard let at else {
                    if thinking == 0 { reply.add(sound); reply.end(); self.madeAll = Date(); return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + thinking) { reply.add(sound); reply.end(); self.madeAll = Date() }
                    return
                }
                let chunks = stride(from: 0, to: sound.count, by: 4000).map { Array(sound[$0..<min($0 + 4000, sound.count)]) }
                for (i, chunk) in chunks.enumerated() {
                    DispatchQueue.main.asyncAfter(deadline: .now() + thinking + at(i)) {
                        reply.add(chunk)
                        if i == chunks.count - 1 { reply.end(); self.madeAll = Date() }
                    }
                }
                if chunks.isEmpty { reply.end() }
            },
            write: { d, confirm in
                self.sent.append(d)
                self.confirms.append(confirm)
                let f = G4.Frame(d)!
                if f.kind == 3, f.k >= self.cutAfter { return }
                if f.kind == 20, self.loseTotal > 0 { self.loseTotal -= 1; DispatchQueue.main.async { if self.link.waiting { self.link.confirmed() } }; return }
                if f.kind != 3 || self.loseReply.remove(f.k) == nil { self.glasses.receive(d) }
                DispatchQueue.main.async { if self.link.waiting { self.link.confirmed() } }
            },
            report: { if $0 == .played { self.done += 1 } else if $0 == .canceled { self.canceled += 1 } })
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

let slow = Phone(thinking: 3)
slow.turn()
wait("a slow answer still plays") { slow.done == 1 && slow.plays.count == 1 }
precondition(slow.asked == 1, "FAILED: the answer was asked for \(slow.asked) times")
print("PASS the glasses wait for a slow answer, and it is asked for once")

let none = Phone(thinking: 0.5, sound: [])
none.turn()
wait("no answer cancels the turn") { none.canceled == 1 && none.glasses.stage == .idle }
precondition(none.plays.isEmpty, "FAILED: something played")
precondition(none.sent.contains { G4.Frame($0)?.kind == 18 }, "FAILED: the glasses weren't told")



// Open replies: the glasses start playing while the phone is still making the sound.
let o = Phone(open: true)
o.turn()
wait("an open reply plays") { o.done == 1 && o.plays.count == 1 }
let openNoise = zip(o.plays[0], clip).reduce(0.0) { $0 + pow(Double($1.0) - Double($1.1), 2) }
precondition(o.plays[0].count == clip.count && 10 * log10(signal / openNoise) > 20, "FAILED: the open reply was damaged")
let total = o.sent.compactMap(G4.Frame.init).filter { $0.kind == 20 }
precondition(total.count == 1 && total[0].n == 166, "FAILED: the total was \(total.map(\.n))")
precondition(o.sent.compactMap(G4.Frame.init).filter { $0.kind == 3 }.allSatisfy { $0.n == 0 }, "FAILED: open pieces must have n = 0")
precondition(o.confirms.indices.filter { o.confirms[$0] } == [0, 20, 40, 60, 80, 100, 120, 140, 160, 167], "FAILED: wrong pieces confirmed")
print("PASS an open reply sends pieces with n = 0, then the total, confirmed")

let ol = Phone(open: true)
ol.loseVoice = [0, 7]
ol.loseReply = [0, 40, 41, 165]
ol.turn()
wait("lost pieces of an open reply are asked for again") { ol.done == 1 && ol.plays.first?.count == clip.count }

let lostTotal = Phone(open: true)
lostTotal.loseTotal = 1
lostTotal.turn()
wait("a lost total is asked for again") { lostTotal.done == 1 && lostTotal.plays.first?.count == clip.count }

let fast = Phone(open: true, at: { Double($0) * 0.2 })
fast.turn()
wait("sound made faster than it plays starts before it is all made") { fast.done == 1 }
precondition(fast.began! < fast.madeAll! && fast.glasses.stalls == 0 && fast.plays[0].count == clip.count, "FAILED: began \(fast.began!.timeIntervalSince(fast.madeAll!)) s after it was all made, \(fast.glasses.stalls) stalls")
print("PASS it started \(String(format: "%.2f", fast.madeAll!.timeIntervalSince(fast.began!))) s before the phone had made it all, with no stalls")

let slowMade = Phone(open: true, at: { Double($0) * 0.4 })
slowMade.turn()
wait("sound made slower than it plays waits for the total") { slowMade.done == 1 }
precondition(slowMade.began! >= slowMade.madeAll! && slowMade.glasses.stalls == 0 && slowMade.plays[0].count == clip.count, "FAILED: it started early")
print("PASS it didn't start early and never ran dry")

let dry = Phone(open: true, at: { $0 < 3 ? Double($0) * 0.01 : 1.5 })
dry.turn()
wait("an open reply that runs dry waits for more, then plays it all") { dry.done == 1 }
precondition(dry.glasses.stalls == 1 && dry.plays[0].count == clip.count, "FAILED: \(dry.glasses.stalls) stalls")
print("PASS it ran dry once and played every piece")

let old121 = Phone(open: false, at: { Double($0) * 0.05 })
old121.turn()
wait("glasses without open replies still get the whole reply, made in chunks") { old121.done == 1 && old121.plays.first?.count == clip.count }
precondition(old121.sent.compactMap(G4.Frame.init).filter { $0.kind == 3 }.allSatisfy { $0.n == 166 } && !old121.sent.contains { G4.Frame($0)?.kind == 20 }, "FAILED: old glasses got an open reply")
print("PASS old glasses get exactly the old messages")
