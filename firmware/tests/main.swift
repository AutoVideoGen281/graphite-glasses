import Foundation

// Line-based transport used only for testing. Use the real phone state machine.
let bytes = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))
let clip = bytes.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
var sent = "-", played = 0, canceled = 0, samples = 0
let link = PhoneLink(answer: { pcm in
    precondition(!pcm.isEmpty)
    for i in stride(from: 0, to: pcm.count, by: 160) {
        precondition(Int(pcm[i]) == (i % 100) * 20 - 1000)
    }
    samples = pcm.count
    return clip
}, write: { data, confirmed in
    precondition(sent == "-")
    sent = (confirmed ? "+" : "~") + data.base64EncodedString()
}, report: { event in
    switch event {
    case .played: played += 1
    case .canceled: canceled += 1
    case .replying: break
    }
})
while let line = readLine() {
    sent = "-"
    switch line {
    case "connect": link.connected()
    case "disconnect": link.disconnected()
    case "ack": precondition(link.waiting); link.confirmed()
    default: link.receive(Data(base64Encoded: line)!)
    }
    print(sent, link.turn, played, canceled, samples)
    fflush(stdout)
}
