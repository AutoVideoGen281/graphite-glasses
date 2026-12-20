import Foundation

/// The phone's side of the conversation: messages in, messages out. No Bluetooth here, so tests can run it.
/// Call everything on the main queue. The Android app has the same file in Kotlin.
///
/// The rules come from lukas-kit: one message at a time, and an ended turn never comes back.
/// Confirming every reply piece takes about 33 ms each, so only every 20th and the last one are confirmed.
/// The glasses ask again for any piece that gets lost.
final class PhoneLink {
    enum Event { case replying, played, canceled }

    private static let confirmEvery = 20

    private(set) var online = false
    /// A message is on its way and Bluetooth isn't ready for the next one yet.
    private(set) var waiting = false
    /// The current turn, or 0.
    private(set) var turn: UInt32 = 0

    private let answer: ([Int16]) -> [Int16]
    private let write: (Data, Bool) -> Void
    private let report: (Event) -> Void
    private var recent: UInt32 = 0
    private var input: G4.Input?
    private var control: Data?
    private var reply: [Data] = []
    private var next = 0
    private var repairs: [Int] = []

    /// `answer` gets the wearer's voice and returns the sound to play.
    /// `write` sends one message. When its flag is false, the glasses don't have to confirm it.
    init(answer: @escaping ([Int16]) -> [Int16], write: @escaping (Data, Bool) -> Void, report: @escaping (Event) -> Void) {
        self.answer = answer
        self.write = write
        self.report = report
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
        // Keep `waiting`: the last message still has to leave.
    }

    private func reset() {
        endTurn()
        online = false
        waiting = false
        recent = 0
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
                guard let input, input.accepted else { return }
                reply = G4.encode(answer(input.pcm), id: turn)
                report(.replying)
            } else if next == reply.count, repairs.isEmpty {
                // The glasses ask again when no piece has reached them.
                repairs = [0]
            }
        case 15, 19:
            if m.n == reply.count, repairs.isEmpty { repairs = m.missing.filter { $0 < next } }
        case 17, 18:
            endTurn()
            report(m.kind == 17 ? .played : .canceled)
        default: return
        }
        pump()
    }

    private func isNewer(_ id: UInt32) -> Bool {
        id != 0 && (recent == 0 || (id != recent && id &- recent < 0x8000_0000))
    }

    private func pump() {
        guard online, !waiting, turn != 0 else { return }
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
            confirm = next % Self.confirmEvery == 0 || next == reply.count
        } else { return }
        waiting = true
        write(out, confirm)
    }
}
