import CoreBluetooth

struct FoundGlasses: Identifiable, Equatable {
    let id: UUID
    let name: String
}

/// Finds the glasses and keeps one Bluetooth connection to them. Everything runs on the main queue.
/// The "bluetooth-central" background mode keeps it working behind other apps and while the phone is locked.
final class GlassesConnection: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Update {
        /// Nil when Bluetooth is ready.
        case bluetooth(problem: String?)
        case found(FoundGlasses)
        case connected
        /// Nil when the person asked to disconnect.
        case disconnected(problem: String?)
        case turn(PhoneLink.Event)
    }

    /// The wearer started talking.
    var onTalking: () -> Void { get { link.onTalking } set { link.onTalking = newValue } }
    var onVoice: ([Int16]) -> Void { get { link.onVoice } set { link.onVoice = newValue } }

    private let update: (Update) -> Void
    private var link: PhoneLink!
    private var central: CBCentralManager!
    private var peer: CBPeripheral?
    private var service: CBService?
    private var fromGlasses: CBCharacteristic?
    private var toGlasses: CBCharacteristic?
    private var closing = false
    /// The message on its way is one that Bluetooth doesn't confirm.
    private var unconfirmed = false
    private var problem: String?
    private var looking = false
    private var timers: [String: DispatchWorkItem] = [:]

    /// `stream` gets the wearer's voice and gives the sound to play, on the main queue, as it is made.
    init(stream: @escaping ([Int16], PhoneLink.Reply) -> Void, update: @escaping (Update) -> Void) {
        self.update = update
        super.init()
        link = PhoneLink(stream: stream,
                         write: { [weak self] in self?.write($0, confirm: $1) },
                         report: { [weak self] in self?.onTurn($0) })
        central = CBCentralManager(delegate: self, queue: .main)
    }

    /// `answer` gets the wearer's voice and later, on the main queue, gives the whole sound to play.
    convenience init(answer: @escaping ([Int16], @escaping ([Int16]) -> Void) -> Void, update: @escaping (Update) -> Void) {
        self.init(stream: { voice, reply in answer(voice) { reply.add($0); reply.end() } }, update: update)
    }

    func startLooking() {
        looking = true
        if central.state == .poweredOn { central.scanForPeripherals(withServices: [CBUUID(string: G4.service)]) }
    }

    func stopLooking() {
        looking = false
        if central.state == .poweredOn { central.stopScan() }
    }

    func connect(_ glasses: FoundGlasses) {
        if peer != nil { forget() }
        guard central.state == .poweredOn else { return update(.disconnected(problem: "Turn on Bluetooth")) }
        stopLooking()
        problem = nil
        guard let p = central.retrievePeripherals(withIdentifiers: [glasses.id]).first else {
            return update(.disconnected(problem: "Couldn't find the glasses. Are they on and nearby?"))
        }
        peer = p
        p.delegate = self
        after("setup", 15) { $0.end("Couldn't connect. Are the glasses on and nearby?") }
        central.connect(p)
    }

    func disconnect() { end(nil) }

    // MARK: Ending

    private func end(_ why: String?) {
        guard !closing, let peer else { return }
        closing = true
        problem = why
        link.disconnected()
        stopTimers()
        if central.state == .poweredOn { central.cancelPeripheralConnection(peer) }
        // Normally iOS reports the disconnect before this.
        after("close", 2) { $0.closed() }
    }

    private func closed() {
        forget()
        update(.disconnected(problem: problem))
    }

    /// After this, late callbacks from the old connection are ignored.
    private func forget() {
        stopTimers()
        link.disconnected()
        peer?.delegate = nil
        peer = nil
        service = nil
        fromGlasses = nil
        toGlasses = nil
        closing = false
        unconfirmed = false
    }

    private func after(_ name: String, _ seconds: Double, _ work: @escaping (GlassesConnection) -> Void) {
        stopTimer(name)
        let item = DispatchWorkItem { [weak self] in if let self { work(self) } }
        timers[name] = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }
    private func stopTimer(_ name: String) { timers.removeValue(forKey: name)?.cancel() }
    private func stopTimers() { timers.keys.forEach(stopTimer) }

    // MARK: Sending

    private func write(_ data: Data, confirm: Bool) {
        guard let peer, let toGlasses else { return }
        if !confirm, toGlasses.properties.contains(.writeWithoutResponse) {
            peer.writeValue(data, for: toGlasses, type: .withoutResponse)
            unconfirmed = true
            if peer.canSendWriteWithoutResponse {
                DispatchQueue.main.async { [weak self] in if self?.peer === peer { self?.sentUnconfirmed() } }
            } else {
                // iOS says when it has room again. If it stays quiet, go on: the glasses ask for lost pieces.
                after("room", 0.1) { $0.sentUnconfirmed() }
            }
        } else {
            after("write", 3) { $0.end("The glasses stopped answering") }
            peer.writeValue(data, for: toGlasses, type: .withResponse)
        }
    }

    private func sentUnconfirmed() {
        guard unconfirmed, !closing else { return }
        unconfirmed = false
        stopTimer("room")
        link.confirmed()
    }

    private func onTurn(_ event: PhoneLink.Event) {
        stopTimer("turn")
        // A minute of sound, on a phone that makes it slowly.
        if event == .replying { after("turn", 180) { $0.end("That took too long") } }
        update(.turn(event))
    }

    // MARK: Finding and connecting

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            update(.bluetooth(problem: nil))
            if looking { startLooking() }
            return
        case .unauthorized: update(.bluetooth(problem: "Allow Bluetooth for Graphite in Settings"))
        case .unsupported: update(.bluetooth(problem: "This device has no Bluetooth"))
        case .poweredOff: update(.bluetooth(problem: "Turn on Bluetooth"))
        default: break
        }
        if peer != nil {
            problem = "The connection was lost"
            closed()
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        update(.found(FoundGlasses(id: p.identifier, name: ad[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "Glasses")))
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        guard live(p) else { return }
        p.discoverServices([CBUUID(string: G4.service)])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p === peer else { return }
        if !closing { problem = "Couldn't connect. Try again" }
        closed()
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peer else { return }
        if !closing { problem = "The connection was lost" }
        closed()
    }

    private func live(_ p: CBPeripheral) -> Bool { p === peer && !closing }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard live(p), service == nil else { return }
        guard let s = p.services?.first(where: { $0.uuid == CBUUID(string: G4.service) }) else {
            return end("These glasses don't support this test")
        }
        service = s
        p.discoverCharacteristics([CBUUID(string: G4.notify), CBUUID(string: G4.write)], for: s)
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        guard live(p), s === service, toGlasses == nil else { return }
        guard let from = s.characteristics?.first(where: { $0.uuid == CBUUID(string: G4.notify) }),
              let to = s.characteristics?.first(where: { $0.uuid == CBUUID(string: G4.write) }) else {
            return end("These glasses don't support this test")
        }
        guard p.maximumWriteValueLength(for: .withoutResponse) >= 97 else {
            return end("This Bluetooth connection can't carry the messages")
        }
        fromGlasses = from
        toGlasses = to
        p.setNotifyValue(true, for: from)
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard live(p), c === fromGlasses else { return }
        guard error == nil, c.isNotifying else { return end(link.online ? "The connection was lost" : "Couldn't connect. Try again") }
        guard !link.online else { return }
        stopTimer("setup")
        link.connected()
        update(.connected)
    }

    func peripheral(_ p: CBPeripheral, didModifyServices gone: [CBService]) {
        if live(p), gone.contains(where: { $0.uuid == CBUUID(string: G4.service) }) { end("The connection was lost") }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if live(p), c === fromGlasses, error == nil, let data = c.value { link.receive(data) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) {
        if live(p) { sentUnconfirmed() }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        guard live(p), c === toGlasses, link.waiting else { return }
        stopTimer("write")
        if error == nil { link.confirmed() } else { end("The connection was lost") }
    }
}
