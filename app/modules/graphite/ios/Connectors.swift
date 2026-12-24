import Foundation

/// Every connector ChatGPT can use, in the chat and from the glasses. A new connector adds its tools in `tools`.
///
/// A connector never acts on its own. What it prepares is an `Action` that happens only when the person says so:
/// a tap on Send in the chat, or a spoken "yes" on the glasses, checked on the phone (see `reply`).
final class Connectors: Sendable {
    private let telegram: TelegramAccount

    init(telegram: TelegramAccount) { self.telegram = telegram }

    /// The tools of every connected connector, or nil when none is connected.
    /// `aloud` is true on the glasses: tools then ask for a spoken yes instead of showing Send and Cancel.
    func tools(files: [Attachment], aloud: Bool, onDraft: @escaping @Sendable (Draft) -> Void) -> ChatGPT.Tools? {
        var parts: [ChatGPT.Tools] = []
        if telegram.status.state == "connected" { parts.append(TelegramTools(account: telegram, files: files, aloud: aloud, onDraft: onDraft)) }
        return parts.isEmpty ? nil : Joined(parts: parts)
    }

    /// A Telegram message as an `Action`.
    func message(_ draft: Draft) -> Action { Message(telegram: telegram, draft: draft) }

    /// How the person answered "Should I send it?".
    enum Reply { case yes, no, other }

    /// Only a short, plain yes or no counts. Anything else is a new question, and the action is dropped.
    static func reply(_ heard: String) -> Reply {
        let words = heard.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .split(whereSeparator: { !$0.isLetter }).map(String.init)
        guard let first = words.first, words.count <= 6 else { return .other }
        if startsNo.contains(first), words.allSatisfy(no.contains) { return .no }
        if startsYes.contains(first), words.allSatisfy(yes.contains) { return .yes }
        return .other
    }

    private static let yes: Set = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "send", "go", "do", "correct", "right", "please", "it", "now", "ahead", "that", "thats", "fine", "thing"]
    private static let no: Set = ["no", "nope", "nah", "cancel", "dont", "stop", "never", "mind", "not", "forget", "it", "send", "that", "please", "thanks"]
    private static let startsYes: Set = ["yes", "yeah", "yep", "yup", "sure", "ok", "okay", "send", "go", "do", "correct"]
    private static let startsNo: Set = ["no", "nope", "nah", "cancel", "dont", "stop", "never", "forget"]
}

/// Something a connector prepared, waiting for the person's OK.
protocol Action: Sendable {
    /// What it does, for the logs.
    var spoken: String { get }
    /// Does it, and says how it went. Called only after the person said yes.
    func perform() async -> String
}

private struct Message: Action {
    let telegram: TelegramAccount
    let draft: Draft
    var spoken: String { "a Telegram message to \(draft.chat.name)" }

    func perform() async -> String {
        do {
            return try await telegram.send(draft) ? "Sent to \(draft.chat.name)." : "It will send when the phone is back online."
        } catch let p as TelegramProblem {
            return p.message
        } catch {
            return "Telegram didn't send it. Try again."
        }
    }
}

/// Several connectors' tools as one: ChatGPT sees them all, and each call goes to the one that has the tool.
private struct Joined: ChatGPT.Tools {
    let parts: [ChatGPT.Tools]

    var definitions: Data {
        let all = parts.flatMap { (try? JSONSerialization.jsonObject(with: $0.definitions)) as? [Any] ?? [] }
        return (try? JSONSerialization.data(withJSONObject: all)) ?? Data("[]".utf8)
    }

    var guide: String { parts.map(\.guide).joined(separator: "\n\n") }

    func run(_ name: String, _ arguments: String) async -> String {
        for p in parts where Self.names(p).contains(name) { return await p.run(name, arguments) }
        return #"{"error":"There's no tool called \#(name)."}"#
    }

    private static func names(_ p: ChatGPT.Tools) -> [String] {
        ((try? JSONSerialization.jsonObject(with: p.definitions)) as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    }
}
