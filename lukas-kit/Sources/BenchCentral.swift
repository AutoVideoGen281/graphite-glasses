import Foundation
import CoreBluetooth

/// Reference transport for the connected/locked voice bench only.
/// Instantiate on main, keep one manager per accessory, never auto-select a name.
final class BenchCentral: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    typealias Status = (String) -> Void
    private let selectedID: UUID
    private let reply: [Int16]
    private let report: Status
    private var central: CBCentralManager!
    private var peer: CBPeripheral?
    private var source: CBCharacteristic?
    private var sink: CBCharacteristic?
    private var service: CBService?
    private var lifecycle = BenchLinkGate()
    private var recovery = BenchRecoveryGate(requireInitialBoot: true)
    private var setupTimer: DispatchWorkItem?
    private var enabled = false
    private var fence = BenchTurnFence()
    private var input: G4.Input?
    private var controls: (BenchTurnFence.Turn, Data)?
    private var answer: [Data] = []
    private var cursor = 0
    private var repairs: [Int] = []
    private var deadline: DispatchWorkItem?
    private var ackTimer: DispatchWorkItem?

    init(selectedID: UUID, fixture: BenchReply, report: @escaping Status) {
        self.selectedID = selectedID
        self.reply = fixture.samples
        self.report = report
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    /// App-owned “Connect” action. Identifier must come from its explicit picker.
    func connectSelected() {
        guard lifecycle.phase == .idle, peer == nil else { return }
        guard !recovery.resetRequired else {
            report("Bench parked: verify a fresh accessory boot before rearming")
            return
        }
        guard central.state == .poweredOn, let token = recovery.beginSetup() else { return }
        enabled = true
        let timer = DispatchWorkItem { [weak self] in
            guard let self, self.recovery.isCurrentSetup(token) else { return }
            self.retire("Bluetooth setup timed out before subscription")
        }
        setupTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: timer)
        let known = central.retrievePeripherals(withIdentifiers: [selectedID])
        if let p = known.first(where: { $0.identifier == selectedID }) {
            open(p)
        } else {
            central.scanForPeripherals(withServices: [CBUUID(string: G4.service)])
            report("Looking for the selected bench device")
        }
    }

    /// Call from a separate bench confirmation action, never from Connect.
    /// The operator must see the selected wearable's fresh boot on its console.
    /// The record is an operator-created ID, not on-device attestation.
    @discardableResult
    func rearmAfterObservedBenchReset(record: UUID) -> Bool {
        return recovery.observedReset(record,
            localCleanupComplete: lifecycle.phase == .idle && peer == nil,
            radioReady: central.state == .poweredOn)
    }

    func stop() { retire("Bench stopped") }

    private func finishSetup() {
        recovery.endSetup()
        setupTimer?.cancel()
        setupTimer = nil
    }

    private func open(_ p: CBPeripheral) {
        guard enabled, !recovery.resetRequired, recovery.setupToken != nil,
              peer == nil, p.identifier == selectedID,
              lifecycle.advance(from: .idle, to: .opening) else { return }
        central.stopScan()
        peer = p
        p.delegate = self
        guard lifecycle.mayIssueFreshConnect(localStateDown: p.state == .disconnected) else {
            retire("The selected accessory was already connected or transitioning", unresolvedWrite: true)
            return
        }
        // Discovery waits for didConnect from our own central's attempt.
        central.connect(p)
    }

    private func matches(_ p: CBPeripheral) -> Bool {
        return peer === p && p.identifier == selectedID && lifecycle.phase != .retiring && enabled
    }

    private func closeTurn() {
        deadline?.cancel()
        deadline = nil
        fence.closeTurn()
        input = nil
        controls = nil
        answer.removeAll()
        repairs.removeAll()
        cursor = 0
        // Preserve ackTimer and the outstanding ATT slot until the ACK drains.
    }

    private func terminal() {
        // Capture the write before linkEnded() discards it.
        if fence.pending != nil { recovery.uncertainTermination() }
        finishSetup()
        closeTurn()
        fence.linkEnded()
        ackTimer?.cancel()
        ackTimer = nil
        peer?.delegate = nil
        peer = nil
        source = nil
        sink = nil
        service = nil
        lifecycle.terminal()
    }

    private func retire(_ why: String, unresolvedWrite: Bool = false) {
        guard lifecycle.retire() else { return }
        if unresolvedWrite || fence.pending != nil { recovery.uncertainTermination() }
        enabled = false
        finishSetup()
        if central.state == .poweredOn { central.stopScan() }
        closeTurn()
        service = nil
        source = nil
        sink = nil
        ackTimer?.cancel()
        ackTimer = nil
        if let p = peer {
            // A .disconnected snapshot alone does not drain queued delegates.
            // Await the terminal callback (or the manager becoming unavailable).
            central.cancelPeripheralConnection(p)
        } else {
            terminal()
        }
        report(recovery.resetRequired ? why + ". Bench parked; verify a fresh accessory boot." : why)
    }

    private func discover(_ p: CBPeripheral) {
        guard matches(p), lifecycle.advance(from: .opening, to: .services) else { return }
        p.discoverServices([CBUUID(string: G4.service)])
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn {
            report(recovery.resetRequired
                   ? "Bluetooth ready; bench still parked until verified accessory reset"
                   : "Bluetooth ready; connect manually")
        } else {
            terminal()
            enabled = false
            report("Bluetooth unavailable. Reconnect manually when ready.")
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        if p.identifier == selectedID { open(p) }
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { discover(p) }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard peer === p else { return }
        terminal()
        enabled = false
        report(recovery.resetRequired
               ? "Disconnected with an unresolved write. Verify a fresh accessory boot before rearming."
               : "Disconnected. Select Connect again; the old turn was cleared.")
    }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        centralManager(c, didDisconnectPeripheral: p, error: error)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard matches(p), lifecycle.phase == .services else { return }
        guard error == nil, let svc = p.services?.first(where: { $0.uuid == CBUUID(string: G4.service) }) else {
            retire("Graphite service missing")
            return
        }
        service = svc
        guard lifecycle.advance(from: .services, to: .characteristics) else { return }
        p.discoverCharacteristics([CBUUID(string: G4.notify), CBUUID(string: G4.write)], for: svc)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor svc: CBService, error: Error?) {
        guard matches(p), lifecycle.phase == .characteristics, svc === service else { return }
        guard error == nil,
              let rx = svc.characteristics?.first(where: { $0.uuid == CBUUID(string: G4.notify) }),
              let tx = svc.characteristics?.first(where: { $0.uuid == CBUUID(string: G4.write) }),
              rx.properties.contains(.notify), tx.properties.contains(.write) else {
            retire("Required BLE characteristics are unavailable")
            return
        }
        guard lifecycle.advance(from: .characteristics, to: .subscribing) else { return }
        source = rx
        sink = tx
        p.setNotifyValue(true, for: rx)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard matches(p), c === source,
              lifecycle.phase == .subscribing || lifecycle.phase == .ready else { return }
        guard error == nil, c.isNotifying, sink != nil else {
            retire("Notification subscription lost or failed; reconnect manually")
            return
        }
        if lifecycle.advance(from: .subscribing, to: .ready) {
            finishSetup()
            fence.linkReady()
            report("Subscribed. Hold and release the bench button.")
        }
    }

    func peripheral(_ p: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard matches(p),
              invalidatedServices.contains(where: { $0.uuid == CBUUID(string: G4.service) }) else { return }
        retire("Graphite service invalidated; reconnect manually")
    }

    private func push(_ d: Data, _ t: BenchTurnFence.Turn) {
        guard fence.accepts(t), fence.pending == nil, let p = peer, let s = sink,
              matches(p), p.state == .connected, d.count == 97 else { return }
        // With-response limits can allow ATT long writes. Also require the
        // no-response payload limit to prove room for a single 97-byte value.
        guard p.maximumWriteValueLength(for: .withResponse) >= 97,
              p.maximumWriteValueLength(for: .withoutResponse) >= 97 else {
            retire("BLE payload is shorter than 97 bytes")
            return
        }
        guard let ticket = fence.reserveWrite(for: t) else { return }
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.fence.pending == ticket else { return }
            self.retire("Write acknowledgment timed out; link retired")
        }
        ackTimer = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
        p.writeValue(d, for: s, type: .withResponse)
    }
    private func pump() {
        guard fence.pending == nil, let t = fence.active else { return }
        if let (stamp, data) = controls {
            controls = nil
            if stamp == t { push(data, t); return }
        }
        if !repairs.isEmpty {
            push(answer[repairs.removeFirst()], t)
        } else if cursor < answer.count {
            let d = answer[cursor]
            cursor += 1
            push(d, t)
        }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard matches(p), lifecycle.phase == .ready, c === sink else { return }
        guard let ticket = fence.pending else {
            retire("Unexpected write completion without a pending write", unresolvedWrite: true)
            return
        }
        // Fault before clearing the slot; errors never make it reusable.
        if error != nil { retire("BLE write failed", unresolvedWrite: true); return }
        guard fence.acknowledge(ticket) else {
            retire("Write bookkeeping mismatch", unresolvedWrite: true)
            return
        }
        ackTimer?.cancel()
        ackTimer = nil
        pump()
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard matches(p), fence.online, c === source, error == nil,
              let d = c.value, let f = G4.Frame(d) else { return }
        // Voice-only test. Do not accept or collect camera payloads.
        guard f.kind != 2, !(f.kind == 10 && f.n != 0) else { return }
        if fence.active == nil, [1, 10].contains(f.kind), let t = fence.begin(id: f.id) {
            input = G4.Input(id: t.id)
            let stop = DispatchWorkItem { [weak self] in
                guard let self, self.fence.accepts(t) else { return }
                self.retire("Voice turn timed out")
            }
            deadline = stop
            DispatchQueue.main.asyncAfter(deadline: .now() + 25, execute: stop)
        }
        guard let t = fence.active, t.id == f.id else { return }
        switch f.kind {
        case 1, 10:
            if let response = input?.ingest(f) { controls = (t, response) }
        case 14:
            if answer.isEmpty {
                guard input?.accepted == true else { return }
                answer = G4.encode(reply, id: t.id)
                // No deferred responder and no input retained once reply begins.
                input = nil
                report("Offline reply queued")
            } else if cursor == answer.count, repairs.isEmpty {
                // A8 re-announces readiness if it has seen no reply at all.
                // Resend only frame zero of the SAME turn, not the whole clip.
                repairs = [0]
            }
        case 15, 19:
            if f.n == answer.count, repairs.isEmpty {
                repairs = f.missing.filter { $0 < cursor }
            }
        case 17, 18:
            closeTurn()
            report(f.kind == 17 ? "Wearable reported playback complete" : "Wearable canceled")
            return
        default: return
        }
        pump()
    }
}
