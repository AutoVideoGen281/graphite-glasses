import Foundation

/// For automatic tests with a real phone: one command per line in, one timed event per line out.
/// It makes no sound, but waits as long as the sound would take.
func runBench() -> Never {
    setbuf(stdout, nil)
    let start = Date()
    func say(_ text: String) { print(String(format: "%.3f ", Date().timeIntervalSince(start)) + text) }

    let engine = GlassesEngine()
    engine.onStage = { say("STAGE \($0.rawValue)") }
    engine.report = { say("NOTE \($0)") }
    engine.play = { pcm in
        let turn = engine.turn
        say(String(format: "PLAY %.3f %d", engine.replyTime ?? -1, turn))
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(pcm.count) / 16000) {
            if engine.turn == turn { engine.soundFinished() }
        }
    }
    let radio = GlassesRadio(engine: engine) { text, up in say("LINK \(up ? 1 : 0) \(text)") }

    Thread.detachNewThread {
        while let line = readLine() {
            let words = line.split(separator: " ").map(String.init)
            let numbers = words.dropFirst().compactMap { Int($0) }
            DispatchQueue.main.async {
                switch words.first {
                case "PRESS": engine.press()
                case "RELEASE": engine.release(voice: [Int16](repeating: 0, count: (numbers.first ?? 500) * 16))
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
