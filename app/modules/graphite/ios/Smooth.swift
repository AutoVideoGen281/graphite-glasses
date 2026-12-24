import CoreML
import Foundation

/// The medium voice: Supertonic 3 on the iPhone's Neural Engine. In the background iOS slows an app down and ends one that
/// uses more than 48 s of processor time in a minute. The Neural Engine keeps its speed there, and hardly uses the processor.
/// Call it from one background queue at a time.
final class Smooth {
    static let rate = 44_100
    /// Samples in one step of the sound, and how many letters and steps the models have room for. That is about 8.9 s of sound.
    private static let step = 3072, letters = 128, steps = 128, channels = 144
    private let length, words, draw, sound: MLModel
    private let numbers: [Int64]
    private let folder: URL
    private var voices: [String: (words: MLMultiArray, length: MLMultiArray)] = [:]

    init(_ folder: URL) throws {
        let how = MLModelConfiguration()
        how.computeUnits = .cpuAndNeuralEngine
        func open(_ name: String) throws -> MLModel { try MLModel(contentsOf: folder.appendingPathComponent(name + ".mlmodelc"), configuration: how) }
        length = try open("DurationPredictor_v2")
        words = try open("TextEncoder_v2")
        draw = try open("VectorEstimatorVariants/VectorEstimator_v2_L128_int8")
        sound = try open("Vocoder")
        numbers = try JSONDecoder().decode([Int64].self, from: Data(contentsOf: folder.appendingPathComponent("unicode_indexer.json")))
        self.folder = folder
    }

    /// 44.1 kHz sound from -1 to 1. `voice` is F1 to F5 or M1 to M5, if its file is in the folder.
    func speak(_ text: String, voice: String, speed: Float = 1.05) throws -> [Float] {
        try Self.pieces(Self.clean(text)).flatMap { Self.trim(try say($0, voice, speed), pause: ".!?".contains($0.last!) ? 0.35 : 0.12) }
    }

    /// The model leaves about half a second of silence on both ends. In the middle of a sentence that sounds like a stumble.
    static func trim(_ sound: [Float], pause: Double) -> [Float] {
        guard let first = sound.firstIndex(where: { abs($0) > 0.005 }), let last = sound.lastIndex(where: { abs($0) > 0.005 }) else { return sound }
        let from = max(0, first - rate / 25), to = min(sound.count, last + Int(pause * Double(rate)))
        return Array(sound[from..<to])
    }

    private func say(_ text: String, _ voice: String, _ speed: Float) throws -> [Float] {
        let style = try style(voice)
        let marks = "<en>\(text)</en>".unicodeScalars.map { Int($0.value) < numbers.count ? Int32(clamping: numbers[Int($0.value)]) : -1 }
        let ids = try MLMultiArray(shape: [1, NSNumber(value: Self.letters)], dataType: .int32)
        for i in 0..<Self.letters { ids[i] = NSNumber(value: i < marks.count ? marks[i] : 0) }
        let used = try Self.mask(marks.count, of: Self.letters)
        let seconds = Self.floats(try ask(length, ["text_ids": ids, "text_mask": used, "style_dp": style.length], "duration"))[0] / speed
        let samples = Int(seconds * Float(Self.rate)), n = (samples + Self.step - 1) / Self.step
        // Something like a long number takes more time than its letters suggest.
        if n > Self.steps, let (a, b) = Self.halves(text) { return try say(a, voice, speed) + say(b, voice, speed) }
        let count = max(1, min(n, Self.steps))
        let meaning = try ask(words, ["text_ids": ids, "text_mask": used, "style_ttl": style.words], "text_emb")
        // The sound starts as noise and gets clearer with each round.
        var noise = [Float](repeating: 0, count: Self.channels * Self.steps)
        for c in 0..<Self.channels {
            for t in 0..<count { noise[c * Self.steps + t] = (-2 * Foundation.log(Float.random(in: 1e-4..<1))).squareRoot() * cos(2 * .pi * Float.random(in: 0..<1)) }
        }
        var x = try Self.array(noise, [1, Self.channels, Self.steps])
        let filled = try Self.mask(count, of: Self.steps), rounds = 8, all = try Self.array([Float(rounds)], [1])
        for round in 0..<rounds {
            x = try ask(draw, ["noisy_latent": x, "text_emb": meaning, "style_ttl": style.words, "latent_mask": filled, "text_mask": used,
                               "current_step": Self.array([Float(round)], [1]), "total_step": all], "denoised_latent")
        }
        let wide = Self.floats(x)
        let drawn = (0..<Self.channels).flatMap { wide[($0 * Self.steps)..<($0 * Self.steps + count)] }
        return Array(Self.floats(try ask(sound, ["latent": Self.array(drawn, [1, Self.channels, count])], "wav")).prefix(samples))
    }

    private struct Bad: Error { let what: String }

    private func ask(_ model: MLModel, _ inputs: [String: MLMultiArray], _ output: String) throws -> MLMultiArray {
        guard let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs)).featureValue(for: output)?.multiArrayValue, out.count > 0
        else { throw Bad(what: output) }
        return out
    }

    private func style(_ voice: String) throws -> (words: MLMultiArray, length: MLMultiArray) {
        if let v = voices[voice] { return v }
        struct Part: Decodable { let data: [[[Float]]], dims: [Int] }
        struct File: Decodable { let style_ttl: Part, style_dp: Part }
        let f = try JSONDecoder().decode(File.self, from: Data(contentsOf: folder.appendingPathComponent("voice_styles/\(voice).json")))
        func array(_ p: Part) throws -> MLMultiArray { try Self.array(p.data.flatMap { $0.flatMap { $0 } }, p.dims) }
        let v = (words: try array(f.style_ttl), length: try array(f.style_dp))
        voices[voice] = v
        return v
    }

    private static func array(_ v: [Float], _ shape: [Int]) throws -> MLMultiArray {
        guard v.count == shape.reduce(1, *) else { throw Bad(what: "shape \(shape)") }
        let a = try MLMultiArray(shape: shape.map { NSNumber(value: $0) }, dataType: .float32)
        a.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in _ = p.update(fromContentsOf: v) }
        return a
    }
    private static func mask(_ n: Int, of size: Int) throws -> MLMultiArray { try array((0..<size).map { $0 < n ? 1 : 0 }, [1, 1, size]) }
    private static func floats(_ a: MLMultiArray) -> [Float] { MLShapedArray<Float>(converting: a).scalars }

    // MARK: Text

    /// Only what the model has learned to say.
    static func clean(_ text: String) -> String {
        var s = String(String.UnicodeScalarView(text.unicodeScalars.filter { !($0.properties.isEmojiPresentation || (0x2600...0x27BF).contains($0.value) || $0.value > 0xFFFF) }))
        for (old, new) in [("\u{2026}", "..."), ("\u{2013}", "-"), ("\u{2011}", "-"), ("\u{2014}", " - "), ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"), ("\u{2019}", "'"),
                           ("`", "'"), ("_", " "), ("[", " "), ("]", " "), ("|", " "), ("/", " "), ("#", " "), ("\\", " "), ("@", " at "), ("e.g.,", "for example,"), ("i.e.,", "that is,")] {
            s = s.replacingOccurrences(of: old, with: new)
        }
        return s.decomposedStringWithCompatibilityMapping.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #" ([,.!?;:])"#, with: "$1", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// Pieces the models have room for, cut after a sentence, else after a comma, else between words.
    static func pieces(_ text: String) -> [String] {
        // The language marks take 9.
        let most = letters - 10
        var rest = Substring(text), out: [String] = []
        while rest.unicodeScalars.count > most {
            let room = rest.prefix { _ in true }.unicodeScalars.prefix(most)
            let window = Substring(room)
            func last(_ ends: String) -> Substring.Index? {
                window.indices.dropLast().last { ends.contains(window[$0]) && window[window.index(after: $0)] == " " }.map { window.index(after: $0) }
            }
            let cut = last(".!?") ?? last(",;:") ?? window.lastIndex(of: " ") ?? window.endIndex
            add(rest[..<cut])
            rest = rest[cut...]
        }
        add(rest)
        return out
        func add(_ s: Substring) {
            let t = s.trimmingCharacters(in: .whitespaces)
            guard t.contains(where: { $0.isLetter || $0.isNumber }) else { return }
            out.append(t.last!.isLetter || t.last!.isNumber ? t + (s.endIndex == text.endIndex ? "." : ",") : t)
        }
    }

    private static func halves(_ text: String) -> (String, String)? {
        let middle = text.index(text.startIndex, offsetBy: text.count / 2)
        guard let cut = text[..<middle].lastIndex(of: " ") ?? text[middle...].firstIndex(of: " ") else { return nil }
        let a = String(text[..<cut]), b = text[cut...].trimmingCharacters(in: .whitespaces)
        return a.isEmpty || b.isEmpty ? nil : (a, b)
    }
}
