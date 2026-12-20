import Foundation
import Security

/// Checks that OpenAI really signed an ID token, and reads what it says.
enum IDToken {
    /// Nil when the signature doesn't match one of the keys.
    static func claims(_ token: String, keys: [[String: Any]]) -> [String: Any]? {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let head = Data(base64URL: parts[0]), let body = Data(base64URL: parts[1]),
              let signature = Data(base64URL: parts[2]) else { return nil }
        let header = ChatGPT.object(head)
        guard header["alg"] as? String == "RS256",
              let jwk = keys.first(where: { $0["kid"] as? String == header["kid"] as? String && $0["kty"] as? String == "RSA" }),
              let n = (jwk["n"] as? String).flatMap({ Data(base64URL: $0) }),
              let e = (jwk["e"] as? String).flatMap({ Data(base64URL: $0) }),
              let key = SecKeyCreateWithData(der(0x30, der(0x02, positive(n)) + der(0x02, positive(e))) as CFData, [
                  kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic,
              ] as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil)
        else { return nil }
        return ChatGPT.object(body)
    }

    private static func positive(_ d: Data) -> Data { (d.first ?? 0) & 0x80 == 0 ? d : Data([0]) + d }

    private static func der(_ tag: UInt8, _ body: Data) -> Data {
        var length = Data()
        if body.count < 128 { length = Data([UInt8(body.count)]) } else {
            var n = body.count
            while n > 0 { length.insert(UInt8(n & 255), at: 0); n >>= 8 }
            length.insert(0x80 | UInt8(length.count), at: 0)
        }
        return Data([tag]) + length + body
    }
}
