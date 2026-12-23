import Foundation
import os

/// Speech to text on the phone: NVIDIA's Parakeet v2 (English), see `Parakeet`. Call it from one background queue at a time.
final class Hearer: @unchecked Sendable {
    private let models: Models
    private let log = Logger(subsystem: "com.graphiteglasses.graphite", category: "voice")
    private var parakeet: Parakeet?

    init(_ models: Models) { self.models = models }

    /// Loads the model. False when it isn't on the phone yet.
    @discardableResult func ready() -> Bool {
        if parakeet != nil { return true }
        guard let at = models.folder(Models.hearing) else { return false }
        let start = Date()
        do { parakeet = try Parakeet(at) } catch {
            log.error("Parakeet didn't load: \(error)")
            return false
        }
        log.info("Parakeet loaded in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
        return true
    }

    /// What was said in 16 kHz sound, or nil when the model isn't on the phone.
    func hear(_ voice: [Int16]) -> String? {
        guard ready(), let parakeet else { return nil }
        do { return try parakeet.hear(voice) } catch {
            log.error("Parakeet stopped: \(error)")
            return ""
        }
    }

    func release() { parakeet = nil }
}
