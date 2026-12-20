import Foundation

/// Runs the first hardware test: press the glasses' button, hear one recorded reply.
/// The Bluetooth work is done by BenchCentral from lukas-kit, unchanged.
@MainActor
final class TestModel: ObservableObject {
    enum Step: Equatable { case choosing, confirmRestart, ready, connecting, connected }

    @Published private(set) var step = Step.choosing
    @Published private(set) var found: [FoundGlasses] = []
    @Published private(set) var chosen: FoundGlasses?
    @Published private(set) var note = ""
    @Published private(set) var problem: String?
    @Published private(set) var replies = 0

    private var scanner: GlassesScanner?
    private var bench: BenchCentral?
    private var radioReady = false
    private var giveUp: Task<Void, Never>?

    func start() {
        guard scanner == nil, bench == nil else { return }
        #if DEBUG
        if CommandLine.arguments.contains("-previewConnected") {
            chosen = FoundGlasses(id: UUID(), name: "Graphite")
            (step, replies, note) = (.connected, 2, "Hold the button on the glasses, then let go")
            return
        }
        #endif
        scanner = GlassesScanner(
            onFound: { [weak self] g in
                guard let self else { return }
                if let i = self.found.firstIndex(where: { $0.id == g.id }) { self.found[i] = g } else { self.found.append(g) }
            },
            onProblem: { [weak self] in self?.problem = $0 })
    }

    func choose(_ g: FoundGlasses) {
        scanner?.stop()
        scanner = nil
        do {
            let clip = try BenchReply()
            chosen = g
            problem = nil
            note = ""
            replies = 0
            radioReady = false
            step = .confirmRestart
            bench = BenchCentral(selectedID: g.id, fixture: clip) { [weak self] in self?.heard($0) }
        } catch {
            problem = "The test sound is missing from the app"
            start()
        }
    }

    /// A separate step on purpose: the kit wants a person to see the glasses restart.
    func confirmRestarted() {
        guard let bench else { return }
        if bench.rearmAfterObservedBenchReset(record: UUID()) {
            problem = nil
            step = .ready
        } else {
            problem = radioReady ? "Still disconnecting. Try again in a moment" : "Turn on Bluetooth"
        }
    }

    func connect() {
        guard let bench, step == .ready else { return }
        problem = nil
        note = ""
        step = .connecting
        bench.connectSelected()
        // The kit has its own 15 second limit. This covers the cases where it stays silent.
        giveUp?.cancel()
        giveUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(18))
            guard !Task.isCancelled, let self, self.step == .connecting else { return }
            self.problem = "Couldn't connect. Try again"
            self.step = .ready
        }
    }

    func disconnect() { bench?.stop() }

    func chooseAgain() {
        bench?.stop()
        bench = nil
        giveUp?.cancel()
        found = []
        chosen = nil
        problem = nil
        note = ""
        step = .choosing
        start()
    }

    /// BenchCentral only reports text, so this is the one place that turns it into steps.
    private func heard(_ text: String) {
        if text.hasPrefix("Bluetooth ready") {
            radioReady = true
            if problem == "Turn on Bluetooth" { problem = nil }
        } else if text.hasPrefix("Looking for") {
            note = "Looking for your glasses"
        } else if text.hasPrefix("Subscribed") {
            step = .connected
            note = "Hold the button on the glasses, then let go"
        } else if text.hasPrefix("Offline reply queued") {
            note = "Sending the reply"
        } else if text.hasPrefix("Wearable reported playback complete") {
            replies += 1
            note = "Played. Press again to repeat"
        } else if text.hasPrefix("Wearable canceled") {
            note = "The glasses canceled that one"
        } else {
            lost(text)
        }
    }

    private func lost(_ text: String) {
        giveUp?.cancel()
        note = ""
        if text.hasPrefix("Bluetooth unavailable") {
            radioReady = false
            problem = "Turn on Bluetooth"
        } else if text.hasPrefix("Bench stopped") || (text.hasPrefix("Disconnected") && problem != nil) {
            // Asked for, or already explained.
        } else if text.contains("setup timed out") {
            problem = "Couldn't find the glasses. Are they on and nearby?"
        } else if text.contains("shorter than 97") {
            problem = "This Bluetooth connection can't carry the messages"
        } else {
            problem = "The connection was lost"
        }
        let needsRestart = text.contains("parked") || text.contains("fresh accessory boot")
        if needsRestart { step = .confirmRestart } else if step != .confirmRestart { step = .ready }
    }
}
