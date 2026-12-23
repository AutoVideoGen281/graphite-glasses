import Foundation
import Security
import TDLibFramework

/// The person's Telegram account through TDLib, Telegram's official library. It runs on the phone and talks to
/// Telegram directly: no server of ours. Its files are encrypted with a key kept in the Keychain.
/// The app ID and key for Telegram come from the build (see app/.env.example); without them it says "unavailable".
final class TDLibTelegram: TelegramAccount, @unchecked Sendable {
    private let lock = NSLock()
    private let store: Store
    private var now: TelegramStatus
    private var handler: (@Sendable (TelegramStatus) -> Void)?
    private var client: Int32?
    /// True while the person wants Telegram on: signing in, or signed in.
    private var wanted: Bool
    private var waiting: [String: CheckedContinuation<[String: Any], Never>] = [:]
    private var sending: [Int64: CheckedContinuation<Sent, Never>] = [:]
    /// Answers that came before anyone waited for them.
    private var early: [Int64: Sent] = [:]
    /// Sign-in steps run one after the other, in the order TDLib gives them.
    private var steps: Task<Void, Never>?
    private var next = 0

    private enum Sent { case done, failed(String), late }
    private let app: (id: Int, hash: String)?

    private static let on = "telegram.on"
    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("telegram")
    }

    init(store: Store) {
        self.store = store
        let info = Bundle.main.infoDictionary ?? [:]
        if let id = Int(info["GraphiteTelegramAPIID"] as? String ?? ""), let hash = info["GraphiteTelegramAPIHash"] as? String, id > 0, !hash.isEmpty {
            app = (id, hash)
        } else {
            app = nil
        }
        wanted = UserDefaults.standard.bool(forKey: Self.on)
        now = TelegramStatus(state: app == nil ? "unavailable" : wanted ? "starting" : "off")
        // Connected last time: pick it up again, so it works while the phone is locked.
        if app != nil, wanted { start() }
    }

    var status: TelegramStatus { lock.withLock { now } }
    var onChange: (@Sendable (TelegramStatus) -> Void)? {
        get { lock.withLock { handler } }
        set { lock.withLock { handler = newValue } }
    }

    private func set(_ s: TelegramStatus) {
        let tell = lock.withLock { () -> (@Sendable (TelegramStatus) -> Void)? in
            guard now != s else { return nil }
            now = s
            return handler
        }
        tell?(s)
    }

    func connect() {
        guard app != nil else { return }
        let fresh = lock.withLock { () -> Bool in
            defer { wanted = true }
            return client == nil
        }
        if fresh { set(.init(state: "starting")); start(); return }
        // Already running, for example after a sign-in was canceled: ask where it stands.
        Task {
            let s = await call(["@type": "getAuthorizationState"])
            later(s)
        }
    }

    private func later(_ s: [String: Any]) {
        lock.withLock {
            let before = steps
            steps = Task { await before?.value; await self.step(s) }
        }
    }

    // MARK: TDLib

    private func start() {
        // Only errors. By default TDLib writes everything it does, chats included, to the app's output.
        _ = td_execute(Self.text(["@type": "setLogVerbosityLevel", "new_verbosity_level": 1]))
        let id = td_create_client_id()
        lock.withLock { client = id }
        Self.receiver.add(id, self)
        // Any request wakes the client up. Its first update asks for the settings below.
        td_send(id, Self.text(["@type": "getOption", "name": "version"]))
    }

    /// One thread reads everything TDLib says, for every client.
    private static let receiver = Receiver()

    private final class Receiver: @unchecked Sendable {
        private let lock = NSLock()
        private var clients: [Int32: TDLibTelegram] = [:]
        private var thread: Thread?

        func add(_ id: Int32, _ t: TDLibTelegram) {
            lock.withLock {
                clients[id] = t
                guard thread == nil else { return }
                let th = Thread { [weak self] in self?.loop() }
                th.name = "Telegram"
                th.qualityOfService = .userInitiated
                thread = th
                th.start()
            }
        }

        private func loop() {
            while true {
                guard let raw = td_receive(10) else { continue }
                let o = TDLibTelegram.object(String(cString: raw))
                guard let id = (o["@client_id"] as? NSNumber)?.int32Value else { continue }
                let t = lock.withLock { clients[id] }
                t?.heard(o)
                if o["@type"] as? String == "updateAuthorizationState",
                   (o["authorization_state"] as? [String: Any])?["@type"] as? String == "authorizationStateClosed" {
                    lock.withLock { _ = clients.removeValue(forKey: id) }
                }
            }
        }
    }

    /// Sends a request and waits for its answer. TDLib answers every request, with an error if it must.
    private func call(_ request: [String: Any]) async -> [String: Any] {
        guard let id = lock.withLock({ client }) else { return ["@type": "error", "message": "Telegram isn't running"] }
        return await withCheckedContinuation { c in
            let extra: String = lock.withLock {
                next += 1
                let e = "r\(next)"
                waiting[e] = c
                return e
            }
            var r = request
            r["@extra"] = extra
            td_send(id, Self.text(r))
        }
    }

    private func heard(_ o: [String: Any]) {
        if let extra = o["@extra"] as? String, let c = lock.withLock({ waiting.removeValue(forKey: extra) }) {
            c.resume(returning: o)
            return
        }
        switch o["@type"] as? String {
        case "updateAuthorizationState":
            if let s = o["authorization_state"] as? [String: Any] { later(s) }
        case "updateMessageSendSucceeded":
            if let old = (o["old_message_id"] as? NSNumber)?.int64Value { finish(old, .done) }
        case "updateMessageSendFailed":
            if let old = (o["old_message_id"] as? NSNumber)?.int64Value {
                finish(old, .failed(Self.why((o["error"] as? [String: Any])?["message"] as? String ?? "")))
            }
        default: break
        }
    }

    private func step(_ s: [String: Any]) async {
        let phone = status.phone
        switch s["@type"] as? String {
        case "authorizationStateWaitTdlibParameters":
            guard let app else { return }
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            var keep = URLResourceValues(); keep.isExcludedFromBackup = true
            var folder = Self.folder; try? folder.setResourceValues(keep)
            let r = await call([
                "@type": "setTdlibParameters",
                "use_test_dc": false,
                "database_directory": Self.folder.path,
                "files_directory": Self.folder.appendingPathComponent("files").path,
                "database_encryption_key": databaseKey().base64EncodedString(),
                "use_file_database": true,
                "use_chat_info_database": true,
                "use_message_database": false,
                "use_secret_chats": false,
                "api_id": app.id,
                "api_hash": app.hash,
                "system_language_code": Locale.preferredLanguages.first ?? "en",
                "device_model": "Graphite glasses",
                "system_version": "iOS",
                "application_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1",
            ])
            if r["@type"] as? String == "error" { set(.init(state: "off")) }
        case "authorizationStateWaitPhoneNumber":
            if lock.withLock({ wanted }) { set(.init(state: "phone")) } else { set(.init(state: "off")) }
        case "authorizationStateWaitCode":
            let info = s["code_info"] as? [String: Any]
            let kind = (info?["type"] as? [String: Any])?["@type"] as? String ?? ""
            let by = kind.contains("TelegramMessage") ? "app" : kind.contains("Sms") || kind.contains("Firebase") ? "sms"
                : kind.contains("Call") ? "call" : kind.contains("Fragment") ? "fragment" : "app"
            set(.init(state: "code", phone: info?["phone_number"] as? String ?? phone, hint: by))
        case "authorizationStateWaitEmailAddress": set(.init(state: "email", phone: phone))
        case "authorizationStateWaitEmailCode": set(.init(state: "emailCode", phone: phone, hint: "email"))
        case "authorizationStateWaitPassword":
            set(.init(state: "password", phone: phone, hint: (s["password_hint"] as? String).flatMap { $0.isEmpty ? nil : $0 }))
        case "authorizationStateWaitRegistration": set(.init(state: "noAccount", phone: phone))
        case "authorizationStateReady":
            UserDefaults.standard.set(true, forKey: Self.on)
            let me = await call(["@type": "getMe"])
            let name = [me["first_name"] as? String, me["last_name"] as? String].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
            let number = (me["phone_number"] as? String).map { "+" + $0 }
            set(.init(state: "connected", name: name.isEmpty ? nil : name, phone: number))
            // So people and groups can be found by name.
            _ = await call(["@type": "loadChats", "chat_list": ["@type": "chatListMain"], "limit": 200])
        case "authorizationStateLoggingOut", "authorizationStateClosing": set(.init(state: "leaving"))
        case "authorizationStateClosed":
            let again = lock.withLock { () -> Bool in client = nil; return wanted }
            for (_, c) in lock.withLock({ () -> [String: CheckedContinuation<[String: Any], Never>] in defer { waiting = [:] }; return waiting }) {
                c.resume(returning: ["@type": "error", "message": "Telegram closed"])
            }
            for (_, c) in lock.withLock({ () -> [Int64: CheckedContinuation<Sent, Never>] in defer { sending = [:]; early = [:] }; return sending }) {
                c.resume(returning: .failed("Telegram closed before it was sent."))
            }
            if again { set(.init(state: "starting")); start() } else { set(.init(state: "off")) }
        default: break
        }
    }

    /// 32 random bytes, made once and kept in the Keychain. TDLib encrypts its files with it.
    private func databaseKey() -> Data {
        if let k = store.read("telegram-key"), k.count == 32 { return k }
        var k = Data(count: 32)
        _ = k.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        store.write("telegram-key", k)
        return k
    }

    // MARK: Signing in

    func enter(_ step: String, _ value: String) async -> String? {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard status.state == step else { return "That step is over." }
        let r: [String: Any]
        switch step {
        case "phone":
            set(.init(state: "phone", phone: v))
            r = await call(["@type": "setAuthenticationPhoneNumber", "phone_number": v])
        case "code": r = await call(["@type": "checkAuthenticationCode", "code": v])
        case "password": r = await call(["@type": "checkAuthenticationPassword", "password": value])
        case "email": r = await call(["@type": "setAuthenticationEmailAddress", "email_address": v])
        case "emailCode":
            r = await call(["@type": "checkAuthenticationEmailCode", "code": ["@type": "emailAddressAuthenticationCode", "code": v]])
        default: return "That step is over."
        }
        guard r["@type"] as? String == "error" else { return nil }
        return Self.why(r["message"] as? String ?? "")
    }

    func disconnect() async {
        let running = lock.withLock { () -> Bool in wanted = false; return client != nil }
        UserDefaults.standard.set(false, forKey: Self.on)
        guard running else { set(.init(state: app == nil ? "unavailable" : "off")); return }
        set(.init(state: "leaving"))
        // Signs out at Telegram and deletes what TDLib kept here. It then closes, which sets "off".
        let r = await call(["@type": "logOut"])
        if r["@type"] as? String == "error" { _ = await call(["@type": "destroy"]) }
    }

    // MARK: Finding and sending

    func find(_ query: String) async throws -> [TelegramChat] {
        guard status.state == "connected" else { throw TelegramProblem(message: "Telegram isn’t connected.") }
        var ids: [Int64] = []
        func add(_ r: [String: Any], _ key: String = "chat_ids") {
            for n in r[key] as? [NSNumber] ?? [] where !ids.contains(n.int64Value) { ids.append(n.int64Value) }
        }
        let q = query.trimmingCharacters(in: .whitespaces)
        let digits = q.filter(\.isNumber)
        if q.hasPrefix("+") || digits.count >= 7 && digits.count == q.filter({ !$0.isWhitespace && $0 != "-" && $0 != "(" && $0 != ")" }).count {
            let u = await call(["@type": "searchUserByPhoneNumber", "phone_number": digits, "only_local": false])
            if let user = (u["id"] as? NSNumber)?.int64Value {
                let c = await call(["@type": "createPrivateChat", "user_id": user, "force": false])
                if let id = (c["id"] as? NSNumber)?.int64Value { ids.append(id) }
            }
        } else if q.hasPrefix("@") {
            let c = await call(["@type": "searchPublicChat", "username": String(q.dropFirst())])
            if let id = (c["id"] as? NSNumber)?.int64Value { ids.append(id) }
        } else {
            let contacts = await call(["@type": "searchContacts", "query": q, "limit": 5])
            for user in contacts["user_ids"] as? [NSNumber] ?? [] {
                let c = await call(["@type": "createPrivateChat", "user_id": user.int64Value, "force": false])
                if let id = (c["id"] as? NSNumber)?.int64Value, !ids.contains(id) { ids.append(id) }
            }
            add(await call(["@type": "searchChats", "query": q, "limit": 5]))
            if ids.isEmpty { add(await call(["@type": "searchChatsOnServer", "query": q, "limit": 5])) }
        }
        var chats: [TelegramChat] = []
        for id in ids.prefix(8) { if let c = try? await chat(id) { chats.append(c) } }
        return chats
    }

    func chat(_ id: Int64) async throws -> TelegramChat {
        let c = await call(["@type": "getChat", "chat_id": id])
        guard c["@type"] as? String == "chat" else { throw TelegramProblem(message: "There’s no Telegram chat with that ID.") }
        let type = c["type"] as? [String: Any] ?? [:]
        switch type["@type"] as? String {
        case "chatTypePrivate", "chatTypeSecret":
            var username: String?
            if let user = (type["user_id"] as? NSNumber)?.int64Value {
                let u = await call(["@type": "getUser", "user_id": user])
                username = ((u["usernames"] as? [String: Any])?["active_usernames"] as? [String])?.first
            }
            return TelegramChat(id: id, name: c["title"] as? String ?? "", kind: "person", username: username)
        case "chatTypeSupergroup" where type["is_channel"] as? Bool == true:
            throw TelegramProblem(message: "That’s a channel. Graphite only sends to people and groups.")
        default:
            return TelegramChat(id: id, name: c["title"] as? String ?? "", kind: "group")
        }
    }

    func send(_ draft: Draft) async throws -> Bool {
        guard status.state == "connected" else { throw TelegramProblem(message: "Telegram isn’t connected.") }
        let caption: [String: Any] = ["@type": "formattedText", "text": draft.text]
        let contents: [[String: Any]] = draft.files.enumerated().map { i, f in
            let file: [String: Any] = ["@type": "inputFileLocal", "path": f.path]
            let words = i == 0 ? caption : ["@type": "formattedText", "text": ""]
            return f.kind == .photo
                ? ["@type": "inputMessagePhoto", "photo": file, "width": f.width, "height": f.height, "caption": words]
                : ["@type": "inputMessageVideo", "video": file, "duration": f.duration, "width": f.width, "height": f.height,
                   "supports_streaming": true, "caption": words]
        }
        let r: [String: Any]
        if contents.isEmpty {
            r = await call(["@type": "sendMessage", "chat_id": draft.chat.id,
                            "input_message_content": ["@type": "inputMessageText", "text": caption]])
        } else if contents.count == 1 {
            r = await call(["@type": "sendMessage", "chat_id": draft.chat.id, "input_message_content": contents[0]])
        } else {
            r = await call(["@type": "sendMessageAlbum", "chat_id": draft.chat.id, "input_message_contents": contents])
        }
        if r["@type"] as? String == "error" { throw TelegramProblem(message: Self.why(r["message"] as? String ?? "")) }
        let ids = r["@type"] as? String == "messages"
            ? (r["messages"] as? [[String: Any]] ?? []).compactMap { ($0["id"] as? NSNumber)?.int64Value }
            : [(r["id"] as? NSNumber)?.int64Value].compactMap { $0 }
        // Each message is on its way. It counts as sent once Telegram's servers have it.
        // Without a connection TDLib keeps trying, so after a while the person is told it is still on its way.
        let wait = draft.files.contains { $0.kind == .video } ? 600 : draft.files.isEmpty ? 30 : 180
        var all = true
        for id in ids {
            Task { try? await Task.sleep(nanoseconds: UInt64(wait) * 1_000_000_000); self.finish(id, .late) }
            let sent = await withCheckedContinuation { (c: CheckedContinuation<Sent, Never>) in
                let ready = lock.withLock { () -> Sent? in
                    if let s = early.removeValue(forKey: id) { return s }
                    sending[id] = c
                    return nil
                }
                if let ready { c.resume(returning: ready) }
            }
            switch sent {
            case .done: break
            case .late: all = false
            case .failed(let why): throw TelegramProblem(message: why)
            }
        }
        return all
    }

    private func finish(_ id: Int64, _ s: Sent) {
        let c = lock.withLock { () -> CheckedContinuation<Sent, Never>? in
            if let c = sending.removeValue(forKey: id) { return c }
            // A late timer for a message that already went needs no note.
            if case .late = s { return nil }
            early[id] = s
            return nil
        }
        c?.resume(returning: s)
    }

    // MARK: Small parts

    /// Telegram's error names, in words for the person.
    static func why(_ m: String) -> String {
        if m.contains("PHONE_NUMBER_INVALID") { return "That number doesn’t look right. Start with + and the country code." }
        if m.contains("PHONE_NUMBER_BANNED") { return "Telegram has blocked this number." }
        if m.contains("PHONE_CODE_INVALID") || m.contains("EMAIL_CODE_INVALID") || m.contains("CODE_INVALID") { return "That code isn’t right." }
        if m.contains("CODE_EXPIRED") { return "That code has expired. Start again with your number." }
        if m.contains("PASSWORD_HASH_INVALID") { return "That password isn’t right." }
        if m.contains("EMAIL_INVALID") { return "That email address doesn’t look right." }
        if m.contains("Too Many Requests") || m.contains("FLOOD_WAIT") {
            let seconds = Int(m.split(separator: " ").last.map(String.init) ?? "") ?? 0
            return seconds > 0 ? "Telegram asks you to wait \(max(1, seconds / 60)) min before trying again." : "Telegram asks you to wait a bit before trying again."
        }
        if m.contains("CHAT_WRITE_FORBIDDEN") || m.contains("Have no write access") { return "You can’t send messages in that chat." }
        if m.contains("USER_IS_BLOCKED") || m.contains("YOU_BLOCKED_USER") { return "One of you has blocked the other." }
        if m.contains("PEER_FLOOD") { return "Telegram limits how many new people you can message right now." }
        if m.contains("PREMIUM") { return "That person only takes messages from Telegram Premium users or contacts." }
        if m.contains("Network") || m.contains("Connection") { return "Telegram couldn’t be reached. Check your connection." }
        return m.isEmpty ? "Telegram didn’t accept that." : "Telegram said: \(m)"
    }

    static func text(_ o: [String: Any]) -> String {
        String(decoding: (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), as: UTF8.self)
    }

    static func object(_ s: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any] ?? [:]
    }
}
