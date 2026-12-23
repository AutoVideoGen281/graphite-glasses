import Foundation

/// Cuts a long question into parts at the wearer's pauses, so each part becomes text while they are still talking.
/// A question shorter than `soon` stays whole. The Android app has the same in Parts.kt.
struct Parts {
    /// In steps of 10 ms: the shortest part, when to start looking for a pause, when to cut even without one, and how long a pause is.
    static let least = 800, soon = 1200, most = 2500, pause = 30
    private static let step = 160
    /// Samples already given out in parts.
    private(set) var used = 0
    private var sound: [Int16] = []
    /// How loud each 10 ms is.
    private var power: [Double] = []

    /// The parts that are ready, mostly none or one. `more` is the sound that follows what was added before.
    mutating func add(_ more: [Int16]) -> [[Int16]] {
        sound += more
        let before = power.count
        while (power.count + 1) * Self.step <= sound.count {
            let at = power.count * Self.step
            power.append(sound[at..<at + Self.step].reduce(0) { $0 + Double($1) * Double($1) })
        }
        // Looking for a pause ten times a second is enough.
        guard power.count / 10 > before / 10 else { return [] }
        var parts: [[Int16]] = []
        while let part = cut() { parts.append(part) }
        return parts
    }

    private mutating func cut() -> [Int16]? {
        let n = min(power.count, Self.most)
        guard n >= Self.soon else { return nil }
        // The quietest 0.3 s after the shortest part.
        var window = power[Self.least..<Self.least + Self.pause].reduce(0, +)
        var quietest = window, at = Self.least
        for i in Self.least + Self.pause..<n {
            window += power[i] - power[i - Self.pause]
            if window < quietest { quietest = window; at = i - Self.pause + 1 }
        }
        // A pause is at least 17 dB below the part as a whole.
        let isPause = quietest / Double(Self.pause) < power[0..<n].reduce(0, +) / Double(n) * 0.02
        guard isPause || n >= Self.most else { return nil }
        let steps = at + Self.pause / 2
        let part = Array(sound[0..<steps * Self.step])
        sound.removeFirst(part.count)
        power.removeFirst(steps)
        used += part.count
        return part
    }
}
