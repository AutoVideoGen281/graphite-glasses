import Foundation

/// For automatic tests with a real phone: one command per line in, one timed event per line out.
/// It makes no sound, but waits as long as the sound would take.
func runBench() -> Never {
    setbuf(stdout, nil)
    let start = Date()
    func say(_ text: String) { print(String(format: "%.3f ", Date().timeIntervalSince(start)) + text) }

    let engine = GlassesEngine()
    // KEEP <folder>: every reply is also saved there as reply-<turn>.wav.
    var keep: URL?
    engine.report = { say("NOTE \($0)") }
    engine.play = { pcm in
        let turn = engine.turn
        if let keep { try? Wave.data(pcm).write(to: keep.appendingPathComponent("reply-\(turn).wav")) }
        say(String(format: "PLAY %.3f %d", engine.replyTime ?? -1, turn))
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(pcm.count) / 16000) {
            if engine.turn == turn { engine.soundFinished() }
        }
    }
    // An open reply: PLAY when it starts, and the sound it played is kept once it ends.
    var heard: [Int16] = []
    engine.begin = {
        heard = []
        say(String(format: "PLAY %.3f %d open", engine.replyTime ?? -1, engine.turn))
    }
    engine.feed = { heard += $0 }
    engine.onStage = { stage in
        say("STAGE \(stage.rawValue)")
        if stage == .idle, !heard.isEmpty {
            if let keep { try? Wave.data(heard).write(to: keep.appendingPathComponent("reply-\(engine.turn).wav")) }
            say("ARRIVED " + engine.arrived.map(String.init).joined(separator: " "))
            say("STALLS \(engine.stalls) PLAYED \(heard.count / 16) ms")
            heard = []
        }
    }
    let radio = GlassesRadio(engine: engine) { text, up in say("LINK \(up ? 1 : 0) \(text)") }
    radio.onPhone = { say("PHONE \($0) \($1)") }
    // --phone <start of its ID>: ignore any other phone nearby.
    if let i = CommandLine.arguments.firstIndex(of: "--phone"), i + 1 < CommandLine.arguments.count { radio.only = CommandLine.arguments[i + 1] }

    Thread.detachNewThread {
        while let line = readLine() {
            let words = line.split(separator: " ").map(String.init)
            let numbers = words.dropFirst().compactMap { Int($0) }
            DispatchQueue.main.async {
                switch words.first {
                case "PRESS": engine.press()
                case "RELEASE": engine.release(voice: [Int16](repeating: 0, count: (numbers.first ?? 500) * 16))
                // SAY <file.wav>: "speak" this 16 kHz mono recording, as fast as it was said, then release the button.
                case "SAY":
                    let path = words.dropFirst().joined(separator: " ")
                    guard let pcm = Wave.samples(URL(fileURLWithPath: path)) else { say("NOTE Couldn't read \(path)"); break }
                    let turn = engine.turn
                    func next(_ from: Int) {
                        guard engine.stage == .recording, engine.turn == turn else { return }
                        guard from < pcm.count else { return engine.release() }
                        engine.talk(Array(pcm[from..<min(from + 1600, pcm.count)]))
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { next(from + 1600) }
                    }
                    next(0)
                // OPEN 0: act like glasses without the open reply.
                case "OPEN": engine.openReply = numbers.first != 0
                case "KEEP": keep = URL(fileURLWithPath: words.dropFirst().joined(separator: " "))
                case "POWER": radio.setPower(numbers.first == 1)
                case "LOSEREPLY": radio.loseReply = Set(numbers)
                case "LOSEVOICE": radio.loseVoice = Set(numbers)
                case "SILENT": radio.silent = numbers.first == 1
                case "QUIT": exit(0)
                default: break
                }
            }
        }
        exit(0)
    }
    withExtendedLifetime(radio) { dispatchMain() }
}

/// 16 kHz, 16-bit mono WAV files for the bench.
enum Wave {
    static func samples(_ url: URL) -> [Int16]? {
        guard let bytes = try? [UInt8](Data(contentsOf: url)), bytes.count > 12 else { return nil }
        // The sound follows the "data" mark and its 4-byte length.
        var at = 44
        for i in 12..<(bytes.count - 8) where bytes[i] == 0x64 && bytes[i + 1] == 0x61 && bytes[i + 2] == 0x74 && bytes[i + 3] == 0x61 { at = i + 8; break }
        return stride(from: at, to: bytes.count - 1, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
    }

    static func data(_ pcm: [Int16]) -> Data {
        func u32(_ v: Int) -> [UInt8] { [UInt8(v & 255), UInt8(v >> 8 & 255), UInt8(v >> 16 & 255), UInt8(v >> 24 & 255)] }
        let size = pcm.count * 2
        var d = [UInt8]("RIFF".utf8) + u32(36 + size) + [UInt8]("WAVEfmt ".utf8) + u32(16) + [1, 0, 1, 0] + u32(16000) + u32(32000)
        d += [2, 0, 16, 0] + [UInt8]("data".utf8) + u32(size)
        pcm.forEach { d += [UInt8(UInt16(bitPattern: $0) & 255), UInt8(UInt16(bitPattern: $0) >> 8)] }
        return Data(d)
    }
}
