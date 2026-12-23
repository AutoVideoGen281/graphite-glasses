import Foundation

/// Finds the glasses, connects, and connects again when the link is lost. Call it on the main thread.
final class Glasses {
    enum State: String { case off, blocked, looking, connecting, connected }

    private(set) var state = State.off
    private(set) var problem: String?
    var onChange: (() -> Void)?

    private let voice: Voice

    private var connection: GlassesConnection?

    init(voice: Voice) { self.voice = voice }
    private var wanted = false
    /// False until iOS says Bluetooth is on and the person has allowed it.
    private var ready = false

    func start() {
        guard !wanted else { return }
        wanted = true
        #if targetEnvironment(simulator)
        // The simulator has no Bluetooth. GRAPHITE_FAKE_GLASSES is how many seconds the glasses take to connect.
        if let wait = ProcessInfo.processInfo.environment["GRAPHITE_FAKE_GLASSES"].flatMap(Double.init) {
            set(.looking, nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in if self?.wanted == true { self?.set(.connected, nil) } }
            return
        }
        #endif
        if connection == nil {
            connection = GlassesConnection(stream: { [voice] in voice.answer($0, reply: $1) }) { [weak self] in self?.heard($0) }
            connection?.onTalking = { [voice] in voice.wake() }
            connection?.onVoice = { [voice] in voice.listen($0) }
        }
        look()
    }

    func stop() {
        guard wanted else { return }
        wanted = false
        connection?.stopLooking()
        connection?.disconnect()
        set(.off, nil)
    }

    private func look() {
        guard wanted, state != .connecting, state != .connected else { return }
        if ready { set(.looking, nil) }
        connection?.startLooking()
    }

    private static let off = "Turn on Bluetooth"

    private func set(_ s: State, _ why: String?) {
        guard s != state || why != problem else { return }
        (state, problem) = (s, why)
        onChange?()
    }

    private func heard(_ u: GlassesConnection.Update) {
        if case .bluetooth(let why) = u { ready = why == nil }
        guard wanted else { return }
        switch u {
        case .bluetooth(let why?): set(why == Self.off ? .off : .blocked, why)
        case .bluetooth(nil):
            if state == .off || state == .blocked { set(.looking, nil) }
        case .found(let g):
            guard state == .looking else { return }
            set(.connecting, nil)
            connection?.connect(g)
        case .connected: set(.connected, nil)
        case .disconnected(let why):
            guard state == .connecting || state == .connected else { return }
            set(.looking, why)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.look() }
        case .turn(let e): if e == .canceled { voice.cancel() }
        }
    }
}
