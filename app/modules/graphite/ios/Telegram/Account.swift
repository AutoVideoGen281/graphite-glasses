import Foundation

// The person's own Telegram account. TDLib.swift is the real one; FakeTelegram is for tests and the simulator.
// The Android app has the same files in Kotlin.

/// A photo or video the person attached in the chat, kept in the app's own folder.
struct Attachment: Sendable, Equatable {
    enum Kind: String, Sendable { case photo, video }
    let path: String
    let kind: Kind
    var width = 0
    var height = 0
    /// Seconds, for videos.
    var duration = 0
}

struct TelegramChat: Sendable, Equatable {
    let id: Int64
    let name: String
    /// "person" or "group".
    let kind: String
    var username: String?
}

/// A message waiting for the person to tap Send. ChatGPT can make one but never send it.
struct Draft: Sendable {
    let id: String
    let chat: TelegramChat
    let text: String
    let files: [Attachment]
}

/// What the Telegram screen shows. `state` is one of: unavailable, off, starting, phone, code, password,
/// email, emailCode, noAccount, connected, leaving.
struct TelegramStatus: Sendable, Equatable {
    var state: String
    var name: String?
    var phone: String?
    /// The hint for their cloud password, or where a code was sent ("app", "sms", "call", "email").
    var hint: String?

    var dictionary: [String: Any?] { ["state": state, "name": name, "phone": phone, "hint": hint] }
}

/// Said to the person as it is.
struct TelegramProblem: Error { let message: String }

protocol TelegramAccount: AnyObject, Sendable {
    var status: TelegramStatus { get }
    var onChange: (@Sendable (TelegramStatus) -> Void)? { get set }
    /// Starts signing in, or picks up the account from last time.
    func connect()
    /// Answers the step the status asks for: phone, code, password, email or emailCode. Returns a problem to show.
    func enter(_ step: String, _ value: String) async -> String?
    /// Signs out and forgets everything Telegram kept on this phone.
    func disconnect() async
    /// People and groups that match a name, @username or phone number. Channels are left out.
    func find(_ query: String) async throws -> [TelegramChat]
    func chat(_ id: Int64) async throws -> TelegramChat
    /// True once Telegram's servers have the message. False when it is still on its way after a while,
    /// for example without a connection: Telegram keeps trying.
    func send(_ draft: Draft) async throws -> Bool
}

/// Pretends to be Telegram. The code is 12345. Numbers with 999 in them also ask for the password "secret".
final class FakeTelegram: TelegramAccount, @unchecked Sendable {
    private let lock = NSLock()
    private var now = TelegramStatus(state: "off")
    private var handler: (@Sendable (TelegramStatus) -> Void)?
    private(set) var sent: [Draft] = []
    private let chats = [
        TelegramChat(id: 101, name: "Sara Haddad", kind: "person", username: "sarah"),
        TelegramChat(id: 102, name: "Sara Khoury", kind: "person"),
        TelegramChat(id: -103, name: "Family", kind: "group"),
    ]

    var status: TelegramStatus { lock.withLock { now } }
    var onChange: (@Sendable (TelegramStatus) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    private func set(_ s: TelegramStatus) {
        let tell = lock.withLock { () -> (@Sendable (TelegramStatus) -> Void)? in now = s; return handler }
        tell?(s)
    }

    func connect() { if status.state == "off" { set(.init(state: "phone")) } }

    func enter(_ step: String, _ value: String) async -> String? {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let s = status
        guard step == s.state else { return "That step is over." }
        switch step {
        case "phone":
            guard value.filter(\.isNumber).count >= 8 else { return "That number doesn’t look right. Start with + and the country code." }
            set(.init(state: "code", phone: value, hint: "app"))
        case "code":
            guard value == "12345" else { return "That code isn’t right." }
            set(s.phone?.contains("999") == true ? .init(state: "password", phone: s.phone, hint: "pet’s name") : .init(state: "connected", name: "Test Person", phone: s.phone))
        case "password":
            guard value == "secret" else { return "That password isn’t right." }
            set(.init(state: "connected", name: "Test Person", phone: s.phone))
        default: return "That step is over."
        }
        return nil
    }

    func disconnect() async { set(.init(state: "off")) }

    func find(_ query: String) async throws -> [TelegramChat] {
        guard status.state == "connected" else { throw TelegramProblem(message: "Telegram isn’t connected.") }
        let q = query.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@ "))
        if q.hasPrefix("+") || q.filter(\.isNumber).count >= 8 { return [TelegramChat(id: 104, name: "New Number", kind: "person")] }
        return chats.filter { $0.name.lowercased().contains(q) || $0.username == q }
    }

    func chat(_ id: Int64) async throws -> TelegramChat {
        guard let c = (chats + [TelegramChat(id: 104, name: "New Number", kind: "person")]).first(where: { $0.id == id }) else {
            throw TelegramProblem(message: "There’s no chat with that ID.")
        }
        return c
    }

    func send(_ draft: Draft) async throws -> Bool {
        try await Task.sleep(nanoseconds: 600_000_000)
        if draft.text.contains("fail") { throw TelegramProblem(message: "Telegram didn’t accept it.") }
        lock.withLock { sent.append(draft) }
        return !draft.text.contains("slow")
    }
}
