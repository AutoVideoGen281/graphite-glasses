import CoreML
import Foundation

/// NVIDIA's Parakeet v2 (English) on the iPhone's Neural Engine: 16 kHz sound in, text out. Like `Smooth`, so it keeps its
/// speed while the phone is locked. Call it from one background queue at a time.
final class Parakeet {
    /// The models hear 15 s at a time.
    static let most = 15 * 16_000
    private static let blank = 1024, width = 1024
    private let sound, meaning, words, choice: MLModel
    private let vocabulary: [String]

    init(_ folder: URL) throws {
        func open(_ name: String, _ units: MLComputeUnits = .cpuAndNeuralEngine) throws -> MLModel {
            let how = MLModelConfiguration()
            how.computeUnits = units
            return try MLModel(contentsOf: folder.appendingPathComponent(name + ".mlmodelc"), configuration: how)
        }
        sound = try open("Preprocessor", .cpuOnly)
        meaning = try open("Encoder")
        words = try open("Decoder")
        choice = try open("JointDecision")
        let list = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appendingPathComponent("parakeet_vocab.json")))
        vocabulary = (0..<Self.blank).map { list[String($0)] ?? "" }
    }

    func hear(_ pcm: [Int16]) throws -> String {
        try Self.parts(pcm).map { try part($0) }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Longer sound is cut where it is quietest.
    static func parts(_ pcm: [Int16]) -> [ArraySlice<Int16>] {
        var rest = pcm[...], out: [ArraySlice<Int16>] = []
        let look = 4800
        while rest.count > most {
            let from = rest.startIndex + most / 2, to = rest.startIndex + most - look
            let quiet = stride(from: from, to: to, by: 800).min { loud(rest[$0..<$0 + look]) < loud(rest[$1..<$1 + look]) }! + look / 2
            out.append(rest[..<quiet])
            rest = rest[quiet...]
        }
        return out + [rest]
    }
    private static func loud(_ s: ArraySlice<Int16>) -> Double { s.reduce(0) { $0 + Double($1) * Double($1) } }

    private struct Bad: Error { let what: String }
    private func ask(_ model: MLModel, _ inputs: [String: MLMultiArray], _ outputs: String...) throws -> [MLMultiArray] {
        let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: inputs))
        return try outputs.map { name in
            guard let a = out.featureValue(for: name)?.multiArrayValue else { throw Bad(what: name) }
            return a
        }
    }
    private static func number(_ n: Int, _ shape: [NSNumber] = [1]) throws -> MLMultiArray {
        let a = try MLMultiArray(shape: shape, dataType: .int32)
        a[0] = NSNumber(value: n)
        return a
    }
    private static func empty(_ shape: [NSNumber]) throws -> MLMultiArray {
        let a = try MLMultiArray(shape: shape, dataType: .float32)
        a.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in p.update(repeating: 0) }
        return a
    }

    private func part(_ pcm: ArraySlice<Int16>) throws -> String {
        // Less than a tenth of a second has no words.
        guard pcm.count >= 1600 else { return "" }
        let wave = try Self.empty([1, NSNumber(value: Self.most)])
        wave.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in for (i, s) in pcm.enumerated() { p[i] = Float(s) / 32768 } }
        let mel = try ask(sound, ["audio_signal": wave, "audio_length": Self.number(pcm.count)], "mel", "mel_length")
        let heard = try ask(meaning, ["mel": mel[0], "mel_length": mel[1]], "encoder", "encoder_length")
        // One column of numbers for each 80 ms.
        let all = MLShapedArray<Float>(converting: heard[0]).scalars, columns = heard[0].shape[2].intValue
        let count = min(columns, heard[1][0].intValue)
        let column = try Self.empty([1, NSNumber(value: Self.width), 1])

        // For each moment the model says a piece of a word, or nothing, and how far to go on.
        var h = try Self.empty([2, 1, 640]), c = try Self.empty([2, 1, 640]), text = ""
        func next(_ token: Int) throws -> MLMultiArray {
            let out = try ask(words, ["targets": Self.number(token, [1, 1]), "target_length": Self.number(1), "h_in": h, "c_in": c], "decoder", "h_out", "c_out")
            h = out[1]
            c = out[2]
            return out[0]
        }
        var state = try next(Self.blank), at = 0, here = 0
        while at < count {
            column.withUnsafeMutableBufferPointer(ofType: Float.self) { p, _ in for i in 0..<Self.width { p[i] = all[i * columns + at] } }
            let said = try ask(choice, ["encoder_step": column, "decoder_step": state], "token_id", "duration")
            let token = said[0][0].intValue, go = said[1][0].intValue
            if token == Self.blank {
                at += max(1, go)
                here = 0
                continue
            }
            text += token < vocabulary.count ? vocabulary[token] : ""
            state = try next(token)
            here += 1
            // Never more than ten pieces in one moment.
            if go > 0 || here >= 10 { at += max(1, go); here = 0 }
        }
        return text.replacingOccurrences(of: "\u{2581}", with: " ").trimmingCharacters(in: .whitespaces)
    }
}
