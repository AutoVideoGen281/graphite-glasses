import AVFoundation
import SwiftUI

@main
enum Entry {
    static func main() {
        if CommandLine.arguments.contains("--stdio") { runStdio() }
        if CommandLine.arguments.contains("--bench") { runBench() }
        GlassesApp.main()
    }
}

struct GlassesApp: App {
    @StateObject private var model = GlassesModel()
    var body: some Scene {
        Window("Pretend glasses", id: "main") { GlassesView(model: model) }
            .windowResizability(.contentSize)
    }
}

final class GlassesModel: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var link = "Starting Bluetooth"
    @Published var connected = false
    @Published var power = true
    @Published var stage = GlassesEngine.Stage.idle
    @Published var last = ""
    private let engine = GlassesEngine()
    private var radio: GlassesRadio?
    private var player: AVAudioPlayer?
    private var pressed = Date()
    // An open reply plays through this, 10 ms at a time.
    private let audio = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!

    init(radio useRadio: Bool = true) {
        super.init()
        engine.onStage = { [weak self] in self?.stage = $0 }
        engine.report = { [weak self] in self?.last = $0 }
        engine.play = { [weak self] in self?.play($0) }
        engine.stopSound = { [weak self] in self?.player?.stop(); self?.player = nil; self?.node.stop() }
        audio.attach(node)
        audio.connect(node, to: audio.mainMixerNode, format: format)
        engine.begin = { [weak self] in self?.beginStream() }
        engine.feed = { [weak self] in self?.feed($0) }
        // Ask for the microphone now, so the first press already records.
        if useRadio, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
        if useRadio {
            radio = GlassesRadio(engine: engine) { [weak self] text, up in
                self?.link = text
                self?.connected = up
            }
        }
    }

    func setPower(_ on: Bool) { power = on; last = ""; radio?.setPower(on) }
    func press() {
        guard connected else { return }
        last = ""
        pressed = Date()
        heard = []
        listen()
        engine.press()
    }

    /// Sends what the Mac's microphone heard while the button was held, or silence without a microphone.
    func release() {
        mic.inputNode.removeTap(onBus: 0)
        mic.stop()
        let seconds = min(8, max(0.2, Date().timeIntervalSince(pressed)))
        engine.release(voice: heard.isEmpty ? [Int16](repeating: 0, count: Int(seconds * 16000)) : Array(heard.prefix(8 * 16000)))
    }

    // The Mac's microphone, as 16 kHz mono like the glasses' microphone.
    private let mic = AVAudioEngine()
    private var heard: [Int16] = []

    private func listen() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
            return
        }
        let input = mic.inputNode
        let from = input.outputFormat(forBus: 0)
        let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        guard from.sampleRate > 0, let converter = AVAudioConverter(from: from, to: to) else { return }
        input.installTap(onBus: 0, bufferSize: 4096, format: from) { [weak self] buffer, _ in
            let room = AVAudioFrameCount(Double(buffer.frameLength) * 16000 / from.sampleRate) + 32
            guard let out = AVAudioPCMBuffer(pcmFormat: to, frameCapacity: room) else { return }
            var given = false
            _ = converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true
                status.pointee = .haveData
                return buffer
            }
            guard let data = out.int16ChannelData else { return }
            let samples = Array(UnsafeBufferPointer(start: data[0], count: Int(out.frameLength)))
            DispatchQueue.main.async { self?.heard += samples }
        }
        do { try mic.start() } catch { input.removeTap(onBus: 0) }
    }

    private func play(_ pcm: [Int16]) {
        player = try? AVAudioPlayer(data: wav(pcm))
        player?.delegate = self
        if player?.play() != true { last = "This Mac couldn't play the sound"; engine.cancel() }
    }

    private func beginStream() {
        do { try audio.start() } catch { last = "This Mac couldn't play the sound"; engine.cancel(); return }
        node.stop()
        // A little silence first, so the sound never runs ahead of the pieces.
        feed([Int16](repeating: 0, count: 1600))
        node.play()
    }

    private func feed(_ pcm: [Int16]) {
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(pcm.count)) else { return }
        b.frameLength = b.frameCapacity
        for (i, s) in pcm.enumerated() { b.floatChannelData![0][i] = Float(s) / 32768 }
        node.scheduleBuffer(b)
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) {
        DispatchQueue.main.async { if p === self.player { self.engine.soundFinished() } }
    }
}

/// The test clip is recorded very quietly for the glasses' amplifier, so the Mac makes it louder.
func wav(_ pcm: [Int16]) -> Data {
    let peak = pcm.map { abs(Int($0)) }.max() ?? 0
    let gain = peak == 0 ? 1 : min(12, 20000 / Double(peak))
    var d = Data()
    func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let bytes = UInt32(pcm.count * 2)
    d.append(contentsOf: "RIFF".utf8); put(36 + bytes); d.append(contentsOf: "WAVEfmt ".utf8)
    put(UInt32(16)); put(UInt16(1)); put(UInt16(1)); put(UInt32(16000)); put(UInt32(32000)); put(UInt16(2)); put(UInt16(16))
    d.append(contentsOf: "data".utf8); put(bytes)
    for s in pcm { put(Int16(max(-32768, min(32767, Double(s) * gain)))) }
    return d
}

struct GlassesView: View {
    @ObservedObject var model: GlassesModel
    @State private var down = false

    private var label: String {
        switch model.stage {
        case .idle: return "Hold to talk"
        case .recording: return "Release to send"
        case .sending: return "Sending"
        case .waiting: return "Waiting"
        case .receiving: return "Receiving"
        case .playing: return "Playing"
        }
    }

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 6) {
                Text(model.link).font(.system(size: 22, weight: .medium))
                Text(model.last.isEmpty ? " " : model.last).foregroundStyle(.white.opacity(0.65))
            }
            Text(label)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(down ? .black : .white)
                .frame(width: 190, height: 190)
                .background(Circle().fill(down ? .white : .white.opacity(0.1)))
                .overlay(Circle().strokeBorder(.white.opacity(0.35)))
                .contentShape(Circle())
                .opacity(model.connected ? 1 : 0.4)
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !down, model.connected { down = true; model.press() } }
                    .onEnded { _ in if down { down = false; model.release() } })
                .accessibilityLabel("Glasses button")
            Toggle("Glasses power", isOn: Binding(get: { model.power }, set: { model.setPower($0) }))
                .toggleStyle(.switch)
        }
        .padding(36)
        .frame(width: 380)
        .foregroundStyle(.white)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
    }
}

/// For tests: one command or one message (as hex) per line.
func runStdio() -> Never {
    setbuf(stdout, nil)
    let engine = GlassesEngine()
    engine.send = { print($0.map { String(format: "%02x", $0) }.joined()) }
    engine.play = { pcm in
        print("PLAY \(pcm.count)")
        DispatchQueue.main.async { engine.soundFinished() }
    }
    // An open reply plays in real time. Its length is printed when it ends.
    var streamed = 0
    engine.begin = { streamed = 0 }
    engine.feed = { streamed += $0.count }
    engine.ended = { print("PLAY \(streamed)") }
    Thread.detachNewThread {
        while let line = readLine() {
            DispatchQueue.main.async {
                switch line {
                case "PRESS": engine.press()
                case "RELEASE": engine.release(voice: [Int16](repeating: 0, count: 8000))
                case "LOST": engine.linkLost()
                default:
                    var bytes = [UInt8](), i = line.startIndex
                    while let j = line.index(i, offsetBy: 2, limitedBy: line.endIndex), i < j {
                        bytes.append(UInt8(line[i..<j], radix: 16) ?? 0)
                        i = j
                    }
                    engine.receive(Data(bytes))
                }
            }
        }
        exit(0)
    }
    dispatchMain()
}
