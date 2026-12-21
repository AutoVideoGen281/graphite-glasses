import Foundation

/// The phone's side of the conversation: messages in, messages out. No Bluetooth here, so tests can run it.
/// Call everything on the main queue. The Android app has the same file in Kotlin.
///
/// The rules come from lukas-kit: one message at a time, and an ended turn never comes back.
/// Confirming every reply piece takes about 33 ms each, so only every 20th and the last one are confirmed.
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
        fileprivate init(link: PhoneLink, turn: UInt32) { self.link = link; self.turn = turn }
        func add(_ samples: [Int16]) { link?.add(samples, turn: turn) }
        func end() { link?.end(turn: turn) }
    }

    private static let confirmEvery = 20
    private static let most = 1200

    private(set) var online = false
    /// A message is on its way and Bluetooth isn't ready for the next one yet.
    private(set) var waiting = false
    /// The current turn, or 0.
    private(set) var turn: UInt32 = 0

    private let stream: ([Int16], Reply) -> Void
    private let write: (Data, Bool) -> Void
    private let report: (Event) -> Void
    private var recent: UInt32 = 0
    private var input: G4.Input?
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
        input = nil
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
            (m.kind == 1 && m.k < 800 && m.body[2] < 89 && m.body[82] < 16)
            || (m.kind == 10 && (1...800).contains(m.k)))
        if startsTurn, isNewer(m.id) {
            if turn != 0 {
                endTurn()
                report(.canceled)
            }
            turn = m.id
            recent = m.id
            input = G4.Input(id: m.id)
        }
        guard turn != 0, m.id == turn else { return }
        switch m.kind {
        case 1, 10:
            guard m.n == 0 else { return }
            if let out = input?.ingest(m) { control = out }
        case 14:
            if reply.isEmpty {
                guard let input, input.accepted, !thinking, !ended else { return }
                thinking = true
                open = m.body[0] & 1 == 1
                stream(input.pcm, Reply(link: self, turn: turn))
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
                repairs = m.missing.filter { $0 < next }
            }
        case 17, 18:
            endTurn()
            report(m.kind == 17 ? .played : .canceled)
        default: return
        }
        pump()
    }

    // A canceled or newer turn never gets an old answer.
    private func add(_ more: [Int16], turn id: UInt32) {
        guard thinking, id == turn, !more.isEmpty else { return }
        let room = Self.most * 160 - samples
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

    /// Types 15 and 19 with n = 0: the gaps the glasses list, among the pieces sent so far.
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
