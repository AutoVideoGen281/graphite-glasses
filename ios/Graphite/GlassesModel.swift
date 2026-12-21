import Foundation

/// The first hardware test: press the glasses' button, hear one recorded reply.
@MainActor
final class GlassesModel: ObservableObject {
    enum Step { case choosing, ready, connecting, connected }

    @Published private(set) var step = Step.choosing
    @Published private(set) var found: [FoundGlasses] = []
    @Published private(set) var chosen: FoundGlasses?
    @Published private(set) var note = ""
    @Published private(set) var problem: String?
    @Published private(set) var bluetoothProblem: String?
    @Published private(set) var replies = 0

    private var connection: GlassesConnection?

    func start() {
        guard connection == nil else { return }
        #if DEBUG
        if CommandLine.arguments.contains("-previewConnected") {
            chosen = FoundGlasses(id: UUID(), name: "Graphite")
            (step, replies, note) = (.connected, 2, "Hold the button on the glasses, then let go")
            return
        }
        #endif
        guard let clip = try? BenchReply() else {
            problem = "The test sound is missing from the app"
            return
        }
        // This test app always answers with Lukas's test sound.
        let samples = clip.samples
        connection = GlassesConnection(answer: { _, done in done(samples) }) { [weak self] u in
            MainActor.assumeIsolated { self?.heard(u) }
        }
        connection?.startLooking()
    }

    func choose(_ g: FoundGlasses) {
        chosen = g
        replies = 0
        connect()
    }

    func connect() {
        guard let chosen else { return }
        problem = nil
        note = ""
        step = .connecting
        connection?.connect(chosen)
    }

    func disconnect() { connection?.disconnect() }

    func chooseAgain() {
        connection?.disconnect()
        chosen = nil
        found = []
        problem = nil
        note = ""
        step = .choosing
        connection?.startLooking()
    }

    private func heard(_ u: GlassesConnection.Update) {
        switch u {
        case .bluetooth(let p): bluetoothProblem = p
        case .found(let g):
            if let i = found.firstIndex(where: { $0.id == g.id }) { found[i] = g } else { found.append(g) }
        case .connected:
            step = .connected
            note = "Hold the button on the glasses, then let go"
        case .disconnected(let p):
            guard chosen != nil else { return }
            note = ""
            problem = p
            step = .ready
        case .turn(.replying): note = "Sending the reply"
        case .turn(.played):
            replies += 1
            note = "Played. Press again to repeat"
        case .turn(.canceled): note = "The glasses canceled that one"
        }
    }
}
