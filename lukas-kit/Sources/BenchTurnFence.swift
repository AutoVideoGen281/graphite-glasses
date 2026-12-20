import Foundation

// Pure state. Call everything on the same serial queue as the central.
struct BenchTurnFence {
    struct Turn: Equatable {
        let epoch: UInt64
        let ordinal: UInt64
        let id: UInt32
    }
    struct Write: Equatable {
        let turn: Turn
        let ordinal: UInt64
    }

    private(set) var epoch: UInt64 = 0
    private(set) var active: Turn?
    private(set) var pending: Write?
    private(set) var online = false
    private var counter: UInt64 = 0
    private var recent: UInt32?

    mutating func linkReady() {
        epoch &+= 1
        active = nil
        pending = nil
        recent = nil
        online = true
    }

    // Call only after a terminal disconnect or radio-off. During a pending
    // disconnect the owner must drop callbacks and refrain from writes.
    mutating func linkEnded() {
        epoch &+= 1
        active = nil
        pending = nil
        recent = nil
        online = false
    }

    mutating func begin(id: UInt32) -> Turn? {
        guard online, active == nil, id != 0 else { return nil }
        if let recent {
            let distance = id &- recent
            guard distance != 0, distance < 0x8000_0000 else { return nil }
        }
        counter &+= 1
        let turn = Turn(epoch: epoch, ordinal: counter, id: id)
        recent = id
        active = turn
        return turn
    }

    func accepts(_ turn: Turn) -> Bool { online && active == turn }

    // A canceled turn doesn't free a live ATT slot. Let the old ACK finish,
    // or retire the link. CoreBluetooth doesn't return an application write ID.
    mutating func closeTurn() { active = nil }

    mutating func reserveWrite(for turn: Turn) -> Write? {
        guard pending == nil, accepts(turn) else { return nil }
        counter &+= 1
        let w = Write(turn: turn, ordinal: counter)
        pending = w
        return w
    }

    mutating func acknowledge(_ ticket: Write) -> Bool {
        guard online, ticket.turn.epoch == epoch, pending == ticket else { return false }
        pending = nil
        return true
    }
}

/// Stages of one CoreBluetooth link; callbacks advance only their own stage.
struct BenchLinkGate {
    enum Phase: Equatable {
        case idle, opening, services, characteristics, subscribing, ready, retiring
    }
    private(set) var phase: Phase = .idle

    mutating func advance(from expected: Phase, to next: Phase) -> Bool {
        guard phase == expected else { return false }
        phase = next
        return true
    }
    func mayIssueFreshConnect(localStateDown: Bool) -> Bool {
        phase == .opening && localStateDown
    }

    mutating func retire() -> Bool {
        guard phase != .retiring else { return false }
        phase = .retiring
        return true
    }
    mutating func terminal() { phase = .idle }
}

/// Policy for an operator-controlled bench, not an authenticated radio handshake.
/// The owner calls observedReset only from a separate confirmation control, after
/// obtaining a new record for an observed cold boot on the selected test unit.
struct BenchRecoveryGate {
    private(set) var resetRequired = false
    private(set) var setupToken: UInt64?
    private var counter: UInt64 = 0
    private var usedBootRecords = Set<UUID>()

    init(requireInitialBoot: Bool = false) { resetRequired = requireInitialBoot }


    mutating func beginSetup() -> UInt64? {
        guard !resetRequired, setupToken == nil else { return nil }
        counter &+= 1
        setupToken = counter
        return counter
    }

    func isCurrentSetup(_ token: UInt64) -> Bool { setupToken == token }
    mutating func endSetup() { setupToken = nil }
    mutating func uncertainTermination() {
        endSetup()
        resetRequired = true
    }

    mutating func observedReset(_ record: UUID, localCleanupComplete: Bool, radioReady: Bool) -> Bool {
        guard resetRequired, localCleanupComplete, radioReady, setupToken == nil,
              usedBootRecords.insert(record).inserted else { return false }
        resetRequired = false
        return true
    }
}
