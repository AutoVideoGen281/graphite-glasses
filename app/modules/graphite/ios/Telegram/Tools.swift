import Foundation

/// What ChatGPT may do with Telegram: find a chat and prepare a message.
/// Preparing only shows the message to the person. Sending is up to them, so ChatGPT can't send anything on its own.
struct TelegramTools: ChatGPT.Tools {
    let account: TelegramAccount
    /// The photos and videos of the newest question that had any.
    let files: [Attachment]
    let onDraft: @Sendable (Draft) -> Void

    static let definitionsJSON = """
    [
      {"type": "function", "name": "find_telegram_chat", "strict": true,
       "description": "Finds people and groups in the person's Telegram by name, @username or phone number with country code. Returns their chat_id.",
       "parameters": {"type": "object", "additionalProperties": false, "required": ["query"],
         "properties": {"query": {"type": "string", "description": "A name, @username or phone number"}}}},
      {"type": "function", "name": "prepare_telegram_message", "strict": true,
       "description": "Shows a Telegram message on the person's screen with Send and Cancel. It is not sent unless they tap Send.",
       "parameters": {"type": "object", "additionalProperties": false, "required": ["chat_id", "text", "attach"],
         "properties": {
           "chat_id": {"type": "integer", "description": "From find_telegram_chat"},
           "text": {"type": "string", "description": "The message, written the way the person asked. Can be empty when only sending attachments."},
           "attach": {"type": "boolean", "description": "True to include the photos and videos the person attached in this chat"}}}}
    ]
    """

    var definitions: Data { Data(Self.definitionsJSON.utf8) }

    var guide: String {
        """
        The person's Telegram is connected. To message someone, call find_telegram_chat, then prepare_telegram_message with the chat_id. \
        If several chats match and it isn't clear which one they mean, ask them first. \
        Write the message the way they asked, in their words, adding nothing. \
        prepare_telegram_message only shows the message to the person: it is sent when they tap Send. \
        After preparing it, say in one short sentence that it's ready for them to check. Never say a message was sent. \
        \(files.isEmpty ? "They haven't attached any photos or videos." : "They attached \(Self.count(files)) in this chat.")
        """
    }

    static func count(_ files: [Attachment]) -> String {
        let photos = files.filter { $0.kind == .photo }.count, videos = files.count - photos
        return [photos > 0 ? "\(photos) photo\(photos == 1 ? "" : "s")" : nil, videos > 0 ? "\(videos) video\(videos == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: " and ")
    }

    func run(_ name: String, _ arguments: String) async -> String {
        let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
        do {
            switch name {
            case "find_telegram_chat":
                let query = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                guard !query.isEmpty else { return Self.json(["error": "Say who to look for."]) }
                let found = try await account.find(query)
                return Self.json([
                    "chats": found.prefix(8).map { c -> [String: Any] in
                        var d: [String: Any] = ["chat_id": c.id, "name": c.name, "kind": c.kind]
                        if let u = c.username { d["username"] = "@" + u }
                        return d
                    },
                    "note": found.isEmpty ? "Nobody matched. Ask the person for another name, @username or phone number." : "",
                ])
            case "prepare_telegram_message":
                guard let id = (args["chat_id"] as? NSNumber)?.int64Value else { return Self.json(["error": "chat_id is missing."]) }
                let text = (args["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let attach = args["attach"] as? Bool == true ? files : []
                guard !text.isEmpty || !attach.isEmpty else { return Self.json(["error": "The message is empty."]) }
                let chat = try await account.chat(id)
                let draft = Draft(id: UUID().uuidString, chat: chat, text: text, files: attach)
                onDraft(draft)
                return Self.json([
                    "status": "waiting for the person to tap Send", "to": chat.name,
                    "attached": attach.isEmpty ? "nothing" : Self.count(attach),
                ])
            default:
                return Self.json(["error": "There's no tool called \(name)."])
            }
        } catch let p as TelegramProblem {
            return Self.json(["error": p.message])
        } catch {
            return Self.json(["error": "Telegram didn't answer. The phone may be offline."])
        }
    }

    static func json(_ o: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data("{}".utf8), as: UTF8.self)
    }
}

/// Messages waiting for the person. They live only while the app runs.
final class Drafts: @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String: Draft] = [:]

    func add(_ d: Draft) { lock.withLock { all[d.id] = d } }
    /// Each draft can be sent or canceled once.
    func take(_ id: String) -> Draft? { lock.withLock { all.removeValue(forKey: id) } }
}
