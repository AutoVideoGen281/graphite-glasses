import AVFoundation

/// Talks to the speech-engine program, which holds the models. See Speech/engine.cpp.
final class SpeechEngine {
    private static let repo = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let program = repo.appendingPathComponent("simulator/build/speech/speech-engine")
    private static let vendor = repo.appendingPathComponent("app/modules/graphite/vendor")
    static var isHere: Bool { FileManager.default.isExecutableFile(atPath: program.path) && FileManager.default.fileExists(atPath: vendor.appendingPathComponent("lab").path) }

    /// On the main thread: the fields of each answer.
    var onAnswer: ([String]) -> Void = { _ in }
    var onStopped: () -> Void = {}
    private var process: Process?
    private var input: FileHandle?
    private var rest = Data()

    func start() {
        guard process == nil, Self.isHere else { return }
        let p = Process(), toIt = Pipe(), fromIt = Pipe()
        p.executableURL = Self.program
        p.arguments = [Self.vendor.path]
        p.standardInput = toIt
        p.standardOutput = fromIt
        p.standardError = FileHandle.nullDevice
        rest = Data()
        fromIt.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { if let self, let p, self.process === p { self.read(data) } }
        }
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async {
                guard let self, self.process === p else { return }
                self.process = nil
                self.input = nil
                self.onStopped()
            }
        }
        signal(SIGPIPE, SIG_IGN)
        do { try p.run() } catch { return onStopped() }
        process = p
        input = toIt.fileHandleForWriting
    }

    func stop() {
        let p = process
        process = nil
        input = nil
        p?.terminate()
    }

    func send(_ fields: String...) {
        let line = fields.map { $0.replacingOccurrences(of: "[\\t\\n\\r]+", with: " ", options: .regularExpression) }.joined(separator: "\t") + "\n"
        try? input?.write(contentsOf: Data(line.utf8))
    }

    private func read(_ data: Data) {
        rest.append(data)
        while let end = rest.firstIndex(of: 10) {
            let line = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
            rest.removeSubrange(rest.startIndex...end)
            onAnswer(line.components(separatedBy: "\t"))
        }
    }
}

/// Sound helpers for the two speech modes.
enum LabSound {
    /// Squeezes the sound for Bluetooth and back, exactly as the glasses link does.
    static func throughLink(_ pcm: [Int16]) -> [Int16] {
        var out: [Int16] = []
        var audio = A2.Audio()
        for (k, packet) in stride(from: 0, to: pcm.count, by: 160 * 1000).flatMap({ G4.encode(Array(pcm[$0..<min(pcm.count, $0 + 160 * 1000)]), id: 1) }).enumerated() {
            if k % 100 == 0 { audio = A2.Audio() }
            let at = k % 100
            guard audio.append(Data([1, 2, 1, 0, UInt8(at)] + Array(packet)[10..<93])) else { return pcm }
            out += audio.pcm[(160 * at)..<(160 * at + 160)]
        }
        return Array(out.prefix(pcm.count))
    }

    static func write(_ pcm: [Int16], to url: URL) { try? wav(pcm, louder: false).write(to: url) }

    /// Any sound as one channel at another rate, filtered properly.
    static func convert(_ from: AVAudioPCMBuffer, to rate: Double) -> [Float] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        guard let converter = AVAudioConverter(from: from.format, to: format),
              let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(from.frameLength) * rate / from.format.sampleRate) + 4096) else { return [] }
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        var given = false
        _ = converter.convert(to: out, error: nil) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return from
        }
        return Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))
    }

    static func buffer(_ samples: [Float], rate: Double) -> AVAudioPCMBuffer? {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        guard !samples.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)) else { return nil }
        b.frameLength = b.frameCapacity
        samples.withUnsafeBufferPointer { b.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
        return b
    }
}
