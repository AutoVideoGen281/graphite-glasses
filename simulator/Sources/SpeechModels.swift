import Foundation

/// How fast each speech model is on a phone, and which phones the window can act like.
///
/// High end is measured on a Galaxy S25 Ultra (22 December 2026, power saving on, awake, 2 threads, model already loaded).
/// The other two are estimates: those times multiplied by how much slower the same models are on published tests of
/// slower chips. Mid-range: Parakeet v2 on a Cortex-A76, as in $150-200 phones. Low end: Piper and Kokoro on a
/// Raspberry Pi 4, like very cheap or old phones. https://k2-fsa.github.io/sherpa/onnx
enum Phone: String, CaseIterable, Identifiable {
    case high = "High end", mid = "Mid-range", low = "Low end"
    var id: String { rawValue }
    var about: String {
        switch self {
        case .high: return "Measured on the Galaxy S25 Ultra"
        case .mid: return "Estimated for a $150–200 phone"
        case .low: return "Estimated for a very cheap or old phone"
        }
    }
}

struct HearModel: Identifiable {
    let id: String, name: String, size: String
    /// Milliseconds on the S25: a fixed part, and a part for each second of speech.
    let fixed: Double, perSecond: Double
    func ms(_ phone: Phone, sound seconds: Double) -> Int {
        Int((fixed + perSecond * seconds) * [.high: 1, .mid: 3.7, .low: 10][phone]!)
    }
    static let all = [
        HearModel(id: "parakeet110", name: "Parakeet 110M", size: "129 MB", fixed: 5, perSecond: 12.3),
        HearModel(id: "moonshine", name: "Moonshine base", size: "133 MB", fixed: 0, perSecond: 22),
        HearModel(id: "parakeet", name: "Parakeet v2", size: "629 MB, in the app now", fixed: 15, perSecond: 34.5),
        HearModel(id: "whisper-base", name: "Whisper base", size: "57 MB", fixed: 130, perSecond: 52),
        HearModel(id: "whisper-small", name: "Whisper small", size: "181 MB", fixed: 430, perSecond: 180),
    ]
}

struct SpeakModel: Identifiable {
    struct Voice: Hashable { let name: String, model: String, number: Int }
    let id: String, name: String, size: String
    let voices: [Voice]
    /// Milliseconds on the S25 for each sentence: a fixed part, and a part for each second of speech.
    let fixed: Double, perSecond: Double
    /// How many times slower a low-end phone is.
    let low: Double
    func ms(_ phone: Phone, sound seconds: Double) -> Double { (fixed + perSecond * seconds) * [.high: 1, .mid: 3.7, .low: low][phone]! }

    private static func voices(_ model: String, _ list: [(String, Int)]) -> [Voice] { list.map { Voice(name: $0.0, model: model, number: $0.1) } }
    private static let kokoro = [("Heart, female", 3), ("Bella, female", 2), ("Nicole, female", 6), ("Sarah, female", 9), ("Michael, male", 16), ("Fenrir, male", 14), ("Puck, male", 18)]
    static let all = [
        SpeakModel(id: "piper", name: "Piper", size: "61 MB, in the app now", voices: voices("piper-female", [("Amy, female", 0)]) + voices("piper-male", [("Ryan, male", 0)]), fixed: 0, perSecond: 49, low: 9.8),
        SpeakModel(id: "kitten", name: "Kitten mini", size: "82 MB", voices: voices("kitten", [("Bella, female", 1), ("Luna, female", 3), ("Rosie, female", 5), ("Kiki, female", 7), ("Jasper, male", 0), ("Bruno, male", 2), ("Hugo, male", 4), ("Leo, male", 6)]), fixed: 290, perSecond: 320, low: 9),
        SpeakModel(id: "supertonic", name: "Supertonic 3", size: "145 MB", voices: voices("supertonic", (1...5).map { ("Female \($0)", $0 - 1) } + (1...5).map { ("Male \($0)", $0 + 4) }), fixed: 170, perSecond: 200, low: 9),
        SpeakModel(id: "kokoro", name: "Kokoro", size: "336 MB", voices: voices("kokoro", kokoro), fixed: 100, perSecond: 520, low: 8.3),
        SpeakModel(id: "kokoro-small", name: "Kokoro compact", size: "134 MB", voices: voices("kokoro-small", kokoro), fixed: 230, perSecond: 640, low: 8.3),
    ]
}
