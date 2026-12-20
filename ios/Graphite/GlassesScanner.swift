import CoreBluetooth

struct FoundGlasses: Identifiable, Equatable {
    let id: UUID
    let name: String
}

/// Finds nearby glasses so the person can pick one.
/// It stops before BenchCentral starts, so only one Bluetooth manager runs at a time.
final class GlassesScanner: NSObject, CBCentralManagerDelegate {
    private let onFound: (FoundGlasses) -> Void
    private let onProblem: (String?) -> Void
    private var central: CBCentralManager!

    init(onFound: @escaping (FoundGlasses) -> Void, onProblem: @escaping (String?) -> Void) {
        self.onFound = onFound
        self.onProblem = onProblem
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func stop() {
        if central.state == .poweredOn { central.stopScan() }
        central.delegate = nil
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            onProblem(nil)
            c.scanForPeripherals(withServices: [CBUUID(string: G4.service)])
        case .unauthorized: onProblem("Allow Bluetooth for Graphite in Settings")
        case .unsupported: onProblem("This device has no Bluetooth")
        case .poweredOff: onProblem("Turn on Bluetooth")
        default: break
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = ad[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? "Glasses"
        onFound(FoundGlasses(id: p.identifier, name: name))
    }
}
