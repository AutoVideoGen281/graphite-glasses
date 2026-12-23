import CoreBluetooth

/// Makes the Mac look like the glasses over real Bluetooth.
final class GlassesRadio: NSObject, CBPeripheralManagerDelegate {
    private let engine: GlassesEngine
    private let onLink: (String, Bool) -> Void
    private var manager: CBPeripheralManager!
    private var notify: CBMutableCharacteristic?
    private var phone: CBCentral?
    private var queue: [Data] = []
    private var on = true

    // Faults for the automatic tests.
    var loseReply: Set<Int> = []
    var loseVoice: Set<Int> = []
    var silent = false
    /// With two phones around, only this one: the start of its ID.
    var only = ""
    /// Who is connected, for the bench: its ID and how long its messages may be.
    var onPhone: (String, Int) -> Void = { _, _ in }

    init(engine: GlassesEngine, onLink: @escaping (String, Bool) -> Void) {
        self.engine = engine
        self.onLink = onLink
        super.init()
        engine.send = { [weak self] in self?.enqueue($0) }
        manager = CBPeripheralManager(delegate: self, queue: .main)
    }

    /// Off removes the service, which the phone sees as a lost connection.
    func setPower(_ value: Bool) {
        on = value
        if value { start() } else {
            manager.stopAdvertising()
            manager.removeAllServices()
            drop()
            onLink("Glasses are off", false)
        }
    }

    private func start() {
        guard on else { return }
        guard manager.state == .poweredOn else {
            onLink(manager.state == .unauthorized ? "Allow Bluetooth in System Settings" : "Turn on Bluetooth on this Mac", false)
            return
        }
        manager.removeAllServices()
        let out = CBMutableCharacteristic(type: CBUUID(string: G4.notify), properties: .notify, value: nil, permissions: .readable)
        let into = CBMutableCharacteristic(type: CBUUID(string: G4.write), properties: [.write, .writeWithoutResponse], value: nil, permissions: .writeable)
        let service = CBMutableService(type: CBUUID(string: G4.service), primary: true)
        service.characteristics = [out, into]
        notify = out
        manager.add(service)
    }

    private func drop() {
        phone = nil
        queue = []
        engine.linkLost()
    }

    private func enqueue(_ data: Data) {
        guard phone != nil else { return }
        if let f = G4.Frame(data), f.kind == 1, loseVoice.remove(f.k) != nil { return }
        queue.append(data)
        flush()
    }

    private func flush() {
        guard let notify, let phone else { return }
        while let next = queue.first, manager.updateValue(next, for: notify, onSubscribedCentrals: [phone]) {
            queue.removeFirst()
        }
    }

    func peripheralManagerDidUpdateState(_ p: CBPeripheralManager) {
        if p.state != .poweredOn { drop() }
        start()
    }

    func peripheralManager(_ p: CBPeripheralManager, didAdd service: CBService, error: Error?) {
        guard error == nil, on else { onLink("Bluetooth couldn't start", false); return }
        p.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service.uuid], CBAdvertisementDataLocalNameKey: "Graphite"])
        onLink("Waiting for a phone", false)
    }

    func peripheralManager(_ p: CBPeripheralManager, central: CBCentral, didSubscribeTo c: CBCharacteristic) {
        onPhone(String(central.identifier.uuidString.prefix(8)), central.maximumUpdateValueLength)
        guard phone == nil || phone?.identifier == central.identifier, only.isEmpty || central.identifier.uuidString.hasPrefix(only) else { return }
        phone = central
        onLink(central.maximumUpdateValueLength >= 97 ? "Phone connected" : "Phone connected, but its messages are too short", true)
    }

    func peripheralManager(_ p: CBPeripheralManager, central: CBCentral, didUnsubscribeFrom c: CBCharacteristic) {
        guard phone?.identifier == central.identifier else { return }
        drop()
        if on { onLink("Waiting for a phone", false) }
    }

    func peripheralManager(_ p: CBPeripheralManager, didReceiveWrite requests: [CBATTRequest]) {
        guard let first = requests.first else { return }
        if silent { return }
        p.respond(to: first, withResult: .success)
        for r in requests where r.central.identifier == phone?.identifier {
            guard let data = r.value else { continue }
            if let f = G4.Frame(data), f.kind == 3, loseReply.remove(f.k) != nil { continue }
            engine.receive(data)
        }
    }

    func peripheralManagerIsReady(toUpdateSubscribers p: CBPeripheralManager) { flush() }
}
