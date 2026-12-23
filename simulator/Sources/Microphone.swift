import AVFoundation

/// The Mac's microphone as the glasses' microphone: 16 kHz, one channel. It stays on while a talk button is on screen,
/// so a press never loses the first word, and a release waits for the last one.
final class Microphone {
    /// The most sound to keep: as long as the glasses record.
    var longest = 300 * 16000
    /// What is being said, as it is heard. Everything also comes at the end, in `release`.
    var onSound: ([Int16]) -> Void = { _ in }
    private let engine = AVAudioEngine()
    private var on = false
    private var recent: [Int16] = []
    private var heard: [Int16]?
    private let before = 16000 * 3 / 10

    static func ask() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in } }
    }

    func open() {
        guard !on else { return }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            AVCaptureDevice.requestAccess(for: .audio) { ok in if ok { DispatchQueue.main.async { self.open() } } }
            return
        }
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        let to = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        guard from.sampleRate > 0, let converter = AVAudioConverter(from: from, to: to) else { return }
        input.installTap(onBus: 0, bufferSize: 1024, format: from) { [weak self] buffer, _ in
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
            DispatchQueue.main.async { self?.take(samples) }
        }
        do { try engine.start(); on = true } catch { input.removeTap(onBus: 0) }
    }

    func close() {
        guard on else { return }
        on = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        recent = []
        heard = nil
    }

    private func take(_ samples: [Int16]) {
        if heard != nil {
            heard?.append(contentsOf: samples)
            onSound(samples)
        }
        recent = Array((recent + samples).suffix(before))
    }

    func press() {
        open()
        heard = recent
        if !recent.isEmpty { onSound(recent) }
    }

    /// What was said, a moment after the release. Nil without a microphone.
    func release(_ done: @escaping ([Int16]?) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            let all = self.heard ?? []
            self.heard = nil
            done(self.on && !all.isEmpty ? Array(all.prefix(self.longest)) : nil)
        }
    }
}
