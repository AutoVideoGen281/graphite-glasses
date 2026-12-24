import Foundation

/// The phone's side of the conversation: messages in, messages out. No Bluetooth here, so tests can run it.
/// Call everything on the main queue. The Android app has the same file in Kotlin.
///
/// The rules come from lukas-kit: one message at a time, and an ended turn never comes back.
/// Confirming a reply piece costs a whole Bluetooth round, so only every 200th and the last one are confirmed. iOS says when it has
/// room for more. With every 20th, sound arrived barely faster than it plays.
/// The glasses ask again for any piece that gets lost.
///
/// Glasses that can take an open reply (protocol/BLUETOOTH.md) get the sound piece by piece while it is being made.
/// Others get it all at once, when it is finished.
final class PhoneLink {
    enum Event { case replying, played, canceled }

    /// Where the answer's sound goes. Call it on the main queue: `add` as sound is made, then `end` once.
    /// Ending with no sound at all cancels the turn.
    final class Reply {
        fileprivate weak var link: PhoneLink?
        fileprivate let turn: UInt32
        /// The most sound these glasses can take, in samples. Anything after it is dropped.
        let longest: Int
        fileprivate init(link: PhoneLink, turn: UInt32, pieces: Int) { self.link = link; self.turn = turn; longest = pieces * 160 }
        func add(_ samples: [Int16]) { link?.add(samples, turn: turn) }
        func end() { link?.end(turn: turn) }
    }

    private static let confirmEvery = 200
    /// A piece that was asked for is asked for again when this many newer ones came and it didn't.
    private static let askAgain = 25
    /// In pieces of 10 ms: 5 minutes of voice, and 60 s of sound for glasses that say they can take it. Others take 12 s.
    static let longestVoice = 30_000, longestReply = 6000, shortReply = 1200

    /// The wearer started talking. The rest of the voice, and the wish for an answer, come later.
    var onTalking: () -> Void = {}
    /// More of the voice, in order and without gaps, while the wearer is still talking. All of it comes again at the end.
    var onVoice: ([Int16]) -> Void = { _ in }
    private(set) var online = false
    /// A message is on its way and Bluetooth isn't ready for the next one yet.
    private(set) var waiting = false
    /// The current turn, or 0.
    private(set) var turn: UInt32 = 0

    private let stream: ([Int16], Reply) -> Void
    private let write: (Data, Bool) -> Void
    private let report: (Event) -> Void
    private var recent: UInt32 = 0
    /// The voice so far, up to the first piece that is missing: `got` pieces.
    private var voice: [Int16] = []
    private var got = 0
    /// Pieces that came after a missing one.
    private var later: [Int: [Int16]] = [:]
    /// The highest piece so far, and the last one asked for again, when the highest was `askedAt`.
    private var top = -1, asked = -1, askedAt = 0
    /// How many pieces there are, once the wearer let go.
    private var pieces = 0
    /// All of the voice is here.
    private var heard = false
    private var control: Data?
    private var reply: [Data] = []
    private var next = 0
    private var repairs: [Int] = []
    /// The answer is being worked out. The glasses keep saying they are ready until it comes.
    private var thinking = false
    /// A cancel for a turn that has already ended here.
    private var farewell: Data?
    /// The glasses take an open reply: pieces go out as the sound is made.
    private var open = false
    /// The most pieces these glasses take.
    private var most = PhoneLink.shortReply
    /// Sound not yet in a piece: less than one piece in an open reply, all of it otherwise.
    private var sound: [Int16] = []
    private var samples = 0
    /// The answer has ended, and in an open reply, its total still has to be sent.
    private var ended = false
    private var total: Data?

    /// `stream` gets the wearer's voice and gives the sound to play through `Reply`, as it is made.
    /// `write` sends one message. When its flag is false, the glasses don't have to confirm it.
    init(stream: @escaping ([Int16], Reply) -> Void, write: @escaping (Data, Bool) -> Void, report: @escaping (Event) -> Void) {
        self.stream = stream
        self.write = write
        self.report = report
    }

    /// The whole sound at once, later, on the main queue.
    convenience init(answer: @escaping ([Int16], @escaping ([Int16]) -> Void) -> Void, write: @escaping (Data, Bool) -> Void, report: @escaping (Event) -> Void) {
        self.init(stream: { voice, reply in answer(voice) { reply.add($0); reply.end() } }, write: write, report: report)
    }

    /// For tests and the bench: the same sound for every turn, straight away.
    convenience init(answer: @escaping ([Int16]) -> [Int16], write: @escaping (Data, Bool) -> Void, report: @escaping (Event) -> Void) {
        self.init(stream: { voice, reply in reply.add(answer(voice)); reply.end() }, write: write, report: report)
    }

    func connected() {
        reset()
        online = true
    }

    /// The turn is over. Nothing from it is sent again after reconnecting.
    func disconnected() { reset() }

    func endTurn() {
        turn = 0
        voice = []
        got = 0
        later = [:]
        (top, asked, askedAt) = (-1, -1, 0)
        pieces = 0
        heard = false
        control = nil
        reply = []
        next = 0
        repairs = []
        thinking = false
        open = false
        sound = []
        samples = 0
        ended = false
        total = nil
        // Keep `waiting`: the last message still has to leave.
    }

    private func reset() {
        endTurn()
        online = false
        waiting = false
        recent = 0
        farewell = nil
    }

    func confirmed() {
        waiting = false
        pump()
    }

    func receive(_ data: Data) {
        guard online, let m = G4.Frame(data) else { return }
        // A lost PLAYED or CANCEL notification must not block the next press.
        // Keep any pending write occupied until its callback drains.
        let startsTurn = m.n == 0 && (
            (m.kind == 1 && m.k < Self.longestVoice && m.body[2] < 89 && m.body[82] < 16)
            || (m.kind == 10 && (1...Self.longestVoice).contains(m.k)))
        if startsTurn, isNewer(m.id) {
            if turn != 0 {
                endTurn()
                report(.canceled)
            }
            turn = m.id
            recent = m.id
            onTalking()
        }
        guard turn != 0, m.id == turn else { return }
        switch m.kind {
        case 1:
            if !heard, m.n == 0, m.k < Self.longestVoice { take(m) }
        case 10:
            if m.n == 0, (1...Self.longestVoice).contains(m.k) {
                if !heard { pieces = m.k }
                control = check()
            }
        case 14:
            if reply.isEmpty {
                guard heard, !thinking, !ended else { return }
                thinking = true
                open = m.body[0] & 1 == 1
                most = m.body[0] & 3 == 3 ? Self.longestReply : Self.shortReply
                stream(Array(voice.prefix(pieces * 160)), Reply(link: self, turn: turn, pieces: most))
                return
            } else if next == reply.count, repairs.isEmpty {
                // The glasses ask again when no piece has reached them.
                repairs = [0]
            }
        case 15, 19:
            guard repairs.isEmpty else { break }
            if m.n == 0, open {
                repairs = Self.missing(m, below: next)
                if m.kind == 15, ended, next == reply.count { total = G4.packet(20, turn, 0, reply.count) }
            } else if m.n == reply.count, ended {
                repairs = Self.missing(m, below: min(next, m.n))
            }
        case 17, 18:
            endTurn()
            report(m.kind == 17 ? .played : .canceled)
        default: return
        }
        pump()
    }

    /// The kit's `G4.Input` does this too, but stops at 8 seconds and only works once the wearer let go.
    private func take(_ m: G4.Frame) {
        guard m.k >= got, later[m.k] == nil else { return }
        var piece = A2.Audio()
        // A damaged piece counts as missing.
        guard piece.append(Data([1, 2, 1, 0, 0] + m.body)) else { return }
        later[m.k] = Array(piece.pcm[0..<160])
        top = max(top, m.k)
        let from = got
        while let next = later.removeValue(forKey: got) {
            voice += next
            got += 1
        }
        if got > from { onVoice(Array(voice[from * 160..<got * 160])) }
        if pieces > 0 {
            if got > from { control = check() }
        } else if got < top, got != asked || top >= askedAt + Self.askAgain {
            // Pieces arrive in order, so a gap is a lost piece. Asking now leaves less to repair at the end.
            (asked, askedAt) = (got, top)
            control = G4.packet(11, turn, got)
        }
    }

    /// The wearer let go: asks for the first piece that is missing, or says all of it is here.
    private func check() -> Data {
        if !heard, got < pieces { return G4.packet(11, turn, got) }
        heard = true
        later = [:]
        return G4.packet(13, turn, pieces)
    }

    // A canceled or newer turn never gets an old answer.
    private func add(_ more: [Int16], turn id: UInt32) {
        guard thinking, id == turn, !more.isEmpty else { return }
        let room = most * 160 - samples
        guard room > 0 else { return }
        let more = more.count > room ? Array(more.prefix(room)) : more
        samples += more.count
        sound += more
        guard open else { return }
        let whole = sound.count / 160 * 160
        guard whole > 0 else { return }
        let first = reply.isEmpty
        reply += Self.pieces(Array(sound.prefix(whole)), from: reply.count, turn: id)
        sound.removeFirst(whole)
        if first { report(.replying) }
        pump()
    }

    private func end(turn id: UInt32) {
        guard thinking, id == turn else { return }
        thinking = false
        ended = true
        if samples == 0 {
            endTurn()
            farewell = G4.packet(18, id)
            report(.canceled)
        } else if open {
            let first = reply.isEmpty
            if !sound.isEmpty { reply += Self.pieces(sound, from: reply.count, turn: id) }
            sound = []
            total = G4.packet(20, id, 0, reply.count)
            if first { report(.replying) }
        } else {
            reply = G4.encode(sound, id: id)
            sound = []
            report(.replying)
        }
        pump()
    }

    /// Pieces of an open reply: the same sound blocks as a whole reply, with n = 0.
    private static func pieces(_ sound: [Int16], from k: Int, turn: UInt32) -> [Data] {
        stride(from: 0, to: sound.count, by: 160).enumerated().map { i, start in
            let block = G4.encode(Array(sound[start..<min(start + 160, sound.count)]), id: turn)[0]
            return G4.packet(3, turn, k + i, 0, Array(block[10..<93]))
        }
    }

    /// Types 15 and 19: the gaps the glasses list, among the pieces sent so far.
    private static func missing(_ m: G4.Frame, below next: Int) -> [Int] {
        guard m.k < next else { return [] }
        if m.body[0] & 1 == 0 { return [m.k] }
        return (0..<min(next - m.k, 664)).compactMap { i in m.body[i / 8] & (1 << (i % 8)) != 0 ? m.k + i : nil }
    }

    private func isNewer(_ id: UInt32) -> Bool {
        id != 0 && (recent == 0 || (id != recent && id &- recent < 0x8000_0000))
    }

    private func pump() {
        guard online, !waiting else { return }
        if let farewell {
            self.farewell = nil
            waiting = true
            return write(farewell, true)
        }
        guard turn != 0 else { return }
        let out: Data
        var confirm = true
        if let control {
            out = control
            self.control = nil
        } else if !repairs.isEmpty {
            out = reply[repairs.removeFirst()]
        } else if next < reply.count {
            out = reply[next]
            next += 1
            confirm = next % Self.confirmEvery == 0 || (!open && next == reply.count)
        } else if let total {
            out = total
            self.total = nil
        } else { return }
        waiting = true
        write(out, confirm)
    }
}
