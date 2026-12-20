import Foundation

/// A local prerecorded reply for the A5 Central responder. No API calls,
/// file access during the turn, microphone retention, or live TTS.
struct BenchReply {
    let samples: [Int16]

    init(bundle: Bundle = .main) throws {
        guard let url = bundle.url(forResource: "ptt_test_reply_16k", withExtension: "pcm") else {
            throw FixtureError.missing
        }
        let data = try Data(contentsOf: url)
        guard data.count >= 320, data.count <= 384_000, data.count % 2 == 0 else {
            throw FixtureError.invalid
        }
        let bytes = Array(data)
        var loaded = [Int16]()
        loaded.reserveCapacity(bytes.count / 2)
        for k in stride(from: 0, to: bytes.count, by: 2) {
            let sample = Int16(bitPattern: UInt16(bytes[k]) | (UInt16(bytes[k + 1]) << 8))
            guard abs(Int(sample)) <= 1700 else { throw FixtureError.invalid }
            loaded.append(sample)
        }
        guard loaded.contains(where: { $0 != 0 }) else { throw FixtureError.invalid }
        self.samples = loaded
    }

    enum FixtureError: Error { case missing, invalid }
}

// Wire once, in the user's test iOS app after explicit accessory selection:
// let clip = try BenchReply()
// let link = Central(fast: false) { _, _, finish in finish(clip.samples) }
// Keep link alive. Use only the deliberately selected bench device.
// Existing macOS Echo.swift/main.swift are not part of the iOS app target.
