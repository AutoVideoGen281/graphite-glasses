import CryptoKit
import Foundation

/// Signing in with ChatGPT and asking questions on the person's own plan.
/// No server of ours, no API key. The rules come from developers.openai.com/siwc, "open-source apps".
/// The Android app has the same file in Kotlin.
actor ChatGPT {
    struct Places {
        var auth = "https://auth.openai.com/api/accounts"
        var issuer = "https://auth.openai.com"
        var keys = "https://auth.openai.com/.well-known/jwks.json"
        var api = "https://api.openai.com/v1"
    }

    /// The name and text say what the screen should do. They never carry a token.
    struct Problem: Error, Equatable {
        enum Kind: String { case canceled, declined, signIn, planOff, notAllowed, limit, offline, busy, other }
        let kind: Kind
        let message: String
        init(_ kind: Kind, _ message: String = "") { (self.kind, self.message) = (kind, message) }
    }

    struct Account: Codable {
        var email: String?
        var subject: String
        var clientID: String
        var scopes: [String] = []
        var idToken: String?
        var accessToken: String?
        var refreshToken: String?
        var expires = Date.distantPast
        var signedIn: Bool { refreshToken != nil }
        var planOn: Bool { signedIn && scopes.contains(ChatGPT.planScope) }
    }

    /// `images` are small JPEGs as data URLs, only on the newest question.
    struct Message {
        let role: String
        let text: String
        var images: [String] = []

        var item: [String: Any] {
            guard !images.isEmpty else { return ["role": role, "content": text] }
            return ["role": role, "content": [["type": "input_text", "text": text]] + images.map { ["type": "input_image", "image_url": $0] }]
        }
    }

    /// What ChatGPT may ask the phone to do. `definitions` is the JSON list of tools, `guide` is added to the instructions.
    protocol Tools: Sendable {
        var definitions: Data { get }
        var guide: String { get }
        /// Never throws: a problem is told to ChatGPT in the result, so it can tell the person.
        func run(_ name: String, _ arguments: String) async -> String
    }

    static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = "openid profile email offline_access resource.invoke \(planScope)"
    static let instructions = """
    You are the assistant in Graphite, the phone app for a pair of smart glasses. \
    Answer in plain text without Markdown. Keep answers short unless the person asks for more. \
    You can see photos the person attaches. You can't search the web, use other apps or remember earlier chats.
    """
    static let withTools = """
    You are the assistant in Graphite, the phone app for a pair of smart glasses. \
    Answer in plain text without Markdown. Keep answers short unless the person asks for more. \
    You can see photos the person attaches. You can't search the web or remember earlier chats. \
    You can only use other apps through the tools you are given.
    """

    private let places: Places
    private let store: Store
    private let session: URLSession
    private var account: Account?
    private var refreshing: Task<String, Error>?
    private var model: String?
    /// The model said no to less thinking.
    private var quickRefused = false

    init(store: Store, places: Places = Places(), session: URLSession = ChatGPT.session()) {
        self.store = store
        self.places = places
        self.session = session
        account = store.read("account").flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
    }

    /// Nothing is cached on disk.
    static func session() -> URLSession {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.timeoutIntervalForResource = 300
        return URLSession(configuration: c)
    }

    var current: Account? { account.flatMap { $0.signedIn ? $0 : nil } }

    // MARK: Signing in

    private struct Refused: Error { let code: String }

    /// `open` shows the page in the system browser and throws when the person closes it.
    /// OpenAI sometimes refuses a first sign-in (`invalid_grant`) and says to start again with the ID it just gave.
    func signIn(open: @escaping @Sendable (URL) async throws -> Void) async throws -> Account {
        // An ID belongs to one ChatGPT account, so it must never be used for the next person.
        issued = nil
        store.write("client", nil) // Earlier versions kept it here.
        do { return try await tryOnce(open: open) } catch is Refused {} catch { startFresh(after: error); throw error }
        // Let the first page close before showing the next one.
        try await Task.sleep(nanoseconds: 500_000_000)
        do { return try await tryOnce(open: open) } catch let e as Refused {
            if account?.planOn != true { forget() }
            throw Problem(.other, "ChatGPT didn't accept this account. Graphite needs ChatGPT Plus or Pro. If you have that, log out at chatgpt.com in your browser and try again. (\(e.code))")
        } catch { startFresh(after: error); throw error }
    }

    /// The ID OpenAI gave this sign-in, for its second try.
    private var issued: String?

    /// Maybe someone else is signing in. OpenAI shows them an error page for the old ID, so the next try starts fresh.
    private func startFresh(after error: Error) {
        if let p = error as? Problem, p.kind == .offline || p.kind == .busy { return }
        if account?.planOn != true { forget() }
    }

    private func tryOnce(open: @escaping @Sendable (URL) async throws -> Void) async throws -> Account {
        let server = CallbackServer()
        defer { server.stop() }
        let port = try await server.start()
        let redirect = "http://127.0.0.1:\(port)/auth/callback"
        let state = Self.random(), nonce = Self.random(), verifier = Self.random(48)
        let known = account
        let saved = known?.clientID ?? issued

        var query = [
            "client_id": saved ?? "dynamic_agent_client",
            "ext_agent_host_id": hostID(),
            "response_type": "code",
            "redirect_uri": redirect,
            "scope": Self.scopes,
            "resource": places.api,
            "state": state,
            "nonce": nonce,
            "code_challenge_method": "S256",
            "code_challenge": Data(SHA256.hash(data: Data(verifier.utf8))).base64URL,
        ]
        if let known {
            query["id_token_hint"] = known.idToken
            query["login_hint"] = known.email
            // Only when they are signed in but haven't let Graphite use the plan yet.
            if known.signedIn, !known.planOn { query["prompt"] = "consent" }
        }
        if saved == nil { query["agent_name_hint"] = "Graphite" }
        let url = URL(string: places.auth + "/authorize?" + Self.form(query))!

        let reply = try await withThrowingTaskGroup(of: [String: String].self) { group in
            group.addTask { try await server.reply() }
            group.addTask {
                try await open(url)
                // The page closed by itself. The answer is on its way, if there is one.
                try await Task.sleep(nanoseconds: 1_500_000_000)
                throw Problem(.canceled)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }

        guard reply["state"] == state else { throw Problem(.other, "That sign-in page was an old one. Try again.") }
        if let error = reply["error"] {
            throw error == "access_denied" ? Problem(.declined) : Problem(.other, "ChatGPT couldn't sign you in. Try again.")
        }
        guard let code = reply["code"], let client = saved ?? reply["client_id"], client != "dynamic_agent_client",
              reply["client_id"] == nil || reply["client_id"] == client else {
            throw Problem(.other, "ChatGPT didn't finish the sign-in. Try again.")
        }
        if known == nil { issued = client }
        let tokens = try await token([
            "grant_type": "authorization_code", "client_id": client, "code": code,
            "code_verifier": verifier, "redirect_uri": redirect, "resource": places.api,
        ])
        guard let idToken = tokens["id_token"] as? String else { throw Problem(.other, "ChatGPT didn't finish the sign-in. Try again.") }
        let claims = try await checked(idToken, client: client, nonce: nonce)
        guard let subject = claims["sub"] as? String else { throw Problem(.other, "ChatGPT didn't finish the sign-in. Try again.") }
        if let known, known.subject != subject {
            forget()
            throw Problem(.other, "That's a different ChatGPT account. Continue again to use it.")
        }
        var new = Account(email: claims["email"] as? String, subject: subject, clientID: client)
        new.idToken = idToken
        Self.fill(&new, from: tokens)
        guard new.accessToken != nil else { throw Problem(.other, "ChatGPT didn't finish the sign-in. Try again.") }
        save(new)
        model = nil
        return new
    }

    /// Ends the session at OpenAI, then removes the tokens from this phone. False when OpenAI didn't confirm.
    func signOut() async -> Bool {
        guard let a = account, let refresh = a.refreshToken else { return true }
        refreshing?.cancel()
        refreshing = nil
        forget()
        model = nil
        for wait in [0, 1, 3] as [UInt64] {
            try? await Task.sleep(nanoseconds: wait * 1_000_000_000)
            let (status, _) = (try? await post(places.auth + "/oauth/revoke", [
                "token": refresh, "token_type_hint": "refresh_token", "client_id": a.clientID,
            ])) ?? (0, [:])
            if status == 200 { return true }
            if status >= 400, status < 500 { return false }
        }
        return false
    }

    private func forget() {
        account = nil
        store.write("account", nil)
    }

    private func save(_ a: Account) {
        account = a
        store.write("account", try? JSONEncoder().encode(a))
    }

    /// Stays the same for this phone. It says nothing about the person.
    private func hostID() -> String {
        if let d = store.read("host"), let s = String(data: d, encoding: .utf8) { return s }
        let s = "urn:uuid:" + UUID().uuidString.lowercased()
        store.write("host", Data(s.utf8))
        return s
    }

    private static func fill(_ a: inout Account, from tokens: [String: Any]) {
        a.accessToken = tokens["access_token"] as? String
        a.refreshToken = tokens["refresh_token"] as? String ?? a.refreshToken
        a.expires = Date(timeIntervalSinceNow: (tokens["expires_in"] as? NSNumber)?.doubleValue ?? 3600)
        if let s = tokens["scope"] as? String { a.scopes = s.split(separator: " ").map(String.init) }
    }

    // MARK: Tokens

    /// A token that still works for a few minutes. Two questions at once share one refresh.
    private func accessToken(force: Bool = false) async throws -> String {
        if let refreshing { return try await refreshing.value }
        guard let a = account, let refresh = a.refreshToken else { throw Problem(.signIn) }
        guard a.planOn else { throw Problem(.planOff) }
        if !force, let t = a.accessToken, a.expires.timeIntervalSinceNow > 300 { return t }
        let task = Task { () throws -> String in
            do {
                let tokens = try await token([
                    "grant_type": "refresh_token", "client_id": a.clientID, "refresh_token": refresh, "resource": places.api,
                ])
                // They signed out or in again while this was on its way.
                guard account?.refreshToken == refresh else { throw Problem(.signIn) }
                var new = a
                Self.fill(&new, from: tokens)
                guard let t = new.accessToken else { throw Problem(.busy) }
                save(new)
                return t
            } catch let p as Problem where p.kind == .signIn {
                if var old = account, old.refreshToken == refresh {
                    (old.accessToken, old.refreshToken, old.expires) = (nil, nil, .distantPast)
                    save(old)
                }
                throw p
            }
        }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    private func token(_ fields: [String: String]) async throws -> [String: Any] {
        let (status, body) = try await post(places.auth + "/oauth/token", fields)
        if status == 200 { return body }
        let code = body["error"] as? String ?? (body["error"] as? [String: Any])?["code"] as? String ?? ""
        let over = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]
        // A refused refresh means the session ended. A refused code means this sign-in has to start again.
        if over.contains(code) {
            if fields["grant_type"] == "refresh_token" { throw Problem(.signIn) }
            throw Refused(code: code)
        }
        throw status >= 500 ? Problem(.busy) : Problem(.other, "ChatGPT couldn't sign you in. Try again. (\(code.count < 40 && !code.isEmpty ? code : "\(status)"))")
    }

    private func post(_ url: String, _ fields: [String: String]) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(Self.form(fields).utf8)
        let (data, response) = try await online { try await self.session.data(for: r) }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, Self.object(data))
    }

    private func checked(_ idToken: String, client: String, nonce: String) async throws -> [String: Any] {
        let (data, _) = try await online { try await self.session.data(from: URL(string: self.places.keys)!) }
        guard let claims = IDToken.claims(idToken, keys: Self.object(data)["keys"] as? [[String: Any]] ?? []),
              claims["iss"] as? String == places.issuer,
              claims["aud"] as? String == client || (claims["aud"] as? [String])?.contains(client) == true,
              (claims["exp"] as? NSNumber)?.doubleValue ?? 0 > Date().timeIntervalSince1970 - 60,
              claims["nonce"] as? String == nonce else {
            throw Problem(.other, "Graphite couldn't confirm that sign-in. Try again.")
        }
        return claims
    }

    // MARK: Asking

    private var warming = false
    private var warmed: Date?

    /// Opens the connection while the person is still talking, so the question goes straight out. After a quiet while with the
    /// phone locked, Wi-Fi can need several seconds to answer again. Asking for the models costs nothing and also renews the token
    /// in time. Problems are left for `ask` to report.
    func warm() async {
        guard account?.planOn == true, !warming, warmed.map({ Date().timeIntervalSince($0) > Self.warmFor }) ?? true else { return }
        warming = true
        defer { warming = false }
        do {
            try await again {
                let token = try await accessToken()
                if model == nil { _ = try await chosenModel(token) } else { _ = try await models(token, wait: 10) }
            }
            warmed = Date()
        } catch {}
    }

    /// Tries once more when the connection was lost before ChatGPT said anything. A long wait isn't repeated.
    private func again<T>(unless spoke: () -> Bool = { false }, _ work: () async throws -> T) async throws -> T {
        let start = Date()
        do { return try await work() } catch let p as Problem where p.kind == .offline && !spoke() && Date().timeIntervalSince(start) < 25 {}
        try await Task.sleep(nanoseconds: 1_000_000_000)
        return try await work()
    }

    private final class Flag: @unchecked Sendable { var on = false }

    /// Sends the chat and reports the answer piece by piece. Returns when ChatGPT says it is complete.
    /// With tools, ChatGPT may ask the phone to run some first. Their results go back to it until it answers.
    /// `quick`: less thinking first, so a spoken answer starts sooner.
    func ask(_ chat: [Message], tools: Tools? = nil, quick: Bool = false, piece: @escaping @Sendable (String) -> Void) async throws {
        var input: [Any] = chat.map(\.item)
        for _ in 0..<Self.steps {
            let said = Flag()
            let (calls, items, spoke) = try await again(unless: { said.on }) {
                try await respond(input, tools, quick: quick) { said.on = true; piece($0) }
            }
            guard let tools, !calls.isEmpty else { return }
            // Kept as they came, so ChatGPT can pick up where it stopped.
            input += items
            for c in calls {
                let output = await tools.run(c.name, c.arguments)
                input.append(["type": "function_call_output", "call_id": c.id, "output": output])
            }
            // Text from before a tool ran is kept apart from what comes after.
            if spoke { piece("\n\n") }
        }
        throw Problem(.other, "ChatGPT took too many steps for that. Try asking more simply.")
    }

    /// The most times one question may go back and forth with the tools.
    static let steps = 6
    /// How long an opened connection is counted on, in seconds.
    static let warmFor = 30.0

    struct Call { let id: String; let name: String; let arguments: String }

    /// One response. Returns the tools ChatGPT wants run and everything it produced.
    private func respond(_ input: [Any], _ tools: Tools?, quick: Bool, piece: @escaping @Sendable (String) -> Void) async throws -> ([Call], [Any], Bool) {
        var token = try await accessToken()
        var answer: URLSession.AsyncBytes, status: Int
        (answer, status) = try await send(input, tools, token, quick: quick)
        if status == 401 {
            token = try await accessToken(force: true)
            (answer, status) = try await send(input, tools, token, quick: quick)
        }
        if status == 400, quick, !quickRefused {
            // This model doesn't take less thinking. Ask normally from now on.
            quickRefused = true
            (answer, status) = try await send(input, tools, token, quick: false)
        }
        guard status == 200 else {
            model = nil
            var data = Data()
            for try await b in answer { data.append(b); if data.count > 65_536 { break } }
            let body = Self.object(data)
            throw Self.problem(status, (body["error"] as? [String: Any])?["code"] as? String)
        }
        var calls: [Call] = [], items: [Any] = [], spoke = false
        do {
            for try await line in answer.lines {
                guard line.hasPrefix("data:") else { continue }
                let e = Self.object(Data(line.dropFirst(5).utf8))
                switch e["type"] as? String {
                case "response.output_text.delta", "response.refusal.delta":
                    if let d = e["delta"] as? String, !d.isEmpty { spoke = true; piece(d) }
                case "response.output_item.done":
                    guard let item = e["item"] as? [String: Any] else { break }
                    items.append(item)
                    if item["type"] as? String == "function_call", let id = item["call_id"] as? String, let name = item["name"] as? String {
                        calls.append(Call(id: id, name: name, arguments: item["arguments"] as? String ?? "{}"))
                    }
                case "response.completed": return (calls, items, spoke)
                case "response.incomplete": throw Problem(.other, "ChatGPT stopped before the end.")
                case "response.failed":
                    throw Self.problem(0, ((e["response"] as? [String: Any])?["error"] as? [String: Any])?["code"] as? String)
                case "error": throw Self.problem(0, e["code"] as? String ?? (e["error"] as? [String: Any])?["code"] as? String)
                default: break
                }
            }
        } catch let e as URLError { throw e.code == .cancelled ? CancellationError() : Problem(.offline) }
        throw Problem(.offline)
    }

    private func send(_ input: [Any], _ tools: Tools?, _ token: String, quick: Bool) async throws -> (URLSession.AsyncBytes, Int) {
        var r = URLRequest(url: URL(string: places.api + "/responses")!)
        r.httpMethod = "POST"
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        var body: [String: Any] = [
            "model": try await chosenModel(token),
            "instructions": Self.instructions,
            "input": input,
            "store": false,
            "stream": true,
        ]
        if quick, !quickRefused { body["reasoning"] = ["effort": "low"] }
        if let tools {
            body["instructions"] = Self.withTools + "\n\n" + tools.guide
            body["tools"] = (try? JSONSerialization.jsonObject(with: tools.definitions)) ?? []
            // Nothing is stored at OpenAI, so ChatGPT's own notes travel with the chat between tool steps.
            body["include"] = ["reasoning.encrypted_content"]
        }
        r.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await online { try await self.session.bytes(for: r) }
        return (bytes, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func models(_ token: String, wait: TimeInterval = 60) async throws -> (Int, [String: Any]) {
        var r = URLRequest(url: URL(string: places.api + "/models")!, timeoutInterval: wait)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await online { try await self.session.data(for: r) }
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, Self.object(data))
    }

    /// OpenAI lists the models this account can use, best choice first.
    private func chosenModel(_ token: String) async throws -> String {
        if let model { return model }
        let (status, body) = try await models(token)
        guard status == 200 else {
            // ask() renews the token and tries again.
            if status == 401 { return "unknown" }
            throw Self.problem(status, (body["error"] as? [String: Any])?["code"] as? String)
        }
        let models = body["models"] as? [[String: Any]] ?? []
        guard let slug = models.first(where: { $0["visibility"] as? String == "list" })?["slug"] as? String else {
            throw Problem(.notAllowed, "Your ChatGPT plan has no model that Graphite can use.")
        }
        model = slug
        return slug
    }

    static func problem(_ status: Int, _ code: String?) -> Problem {
        switch code {
        case "subscription_sharing_usage_limit_exceeded": return Problem(.limit)
        case "subscription_sharing_user_not_eligible":
            return Problem(.notAllowed, "ChatGPT doesn't allow this account to be used in Graphite.")
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable": return Problem(.busy)
        case "subscription_sharing_invalid_user": return Problem(.signIn)
        default: break
        }
        switch status {
        case 401: return Problem(.signIn)
        case 403: return Problem(.notAllowed, "ChatGPT didn't allow this. It may not be available in your country or on your plan.")
        case 429: return Problem(.limit)
        case 500...: return Problem(.busy)
        default: return Problem(.other, "ChatGPT couldn't answer that. (\(code ?? String(status)))")
        }
    }

    private func online<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch let e as URLError { throw e.code == .cancelled ? CancellationError() : Problem(.offline) }
    }

    // MARK: Small parts

    static func random(_ bytes: Int = 32) -> String {
        var g = SystemRandomNumberGenerator()
        return Data((0..<bytes).map { _ in UInt8.random(in: 0...255, using: &g) }).base64URL
    }

    static func form(_ fields: [String: String]) -> String {
        let plain = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: plain)!)" }.joined(separator: "&")
    }

    static func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:] }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(base64URL s: String) {
        let t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        self.init(base64Encoded: t + String(repeating: "=", count: (4 - t.count % 4) % 4))
    }
}
