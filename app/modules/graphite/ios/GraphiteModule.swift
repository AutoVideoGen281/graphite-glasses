import ExpoModulesCore
import UIKit

/// Lives as long as the app, not the screen. The glasses must keep working while the phone is locked.
private enum Phone {
    static let gpt = ChatGPT(store: KeychainStore(), places: places)
    static let connectors = Connectors(telegram: telegram)
    static let voice = Voice(gpt: gpt, connectors: connectors)
    static let glasses = Glasses(voice: voice)
    static let telegram: TelegramAccount = {
        #if targetEnvironment(simulator)
        // A stand-in for testing the screens: the code is 12345. This isn't in the app for phones.
        if ProcessInfo.processInfo.environment["GRAPHITE_FAKE_TELEGRAM"] != nil { return FakeTelegram() }
        #endif
        return TDLibTelegram(store: KeychainStore())
    }()
    static let drafts = Drafts()

    private static var places: ChatGPT.Places {
        #if targetEnvironment(simulator)
        // For testing the screens with tests/fake_openai.py. This isn't in the app for phones.
        if let base = ProcessInfo.processInfo.environment["GRAPHITE_FAKE_OPENAI"] {
            return .init(auth: base + "/auth", issuer: base, keys: base + "/jwks", api: base + "/v1")
        }
        #endif
        return .init()
    }
}

/// A line of the open chat, as the screens send it.
struct Line: Record {
    @Field var role = "user"
    @Field var text = ""
    @Field var files: [ChatFile] = []
}
struct ChatFile: Record {
    @Field var uri = ""
    @Field var kind = "photo"
    @Field var width = 0
    @Field var height = 0
    @Field var duration = 0.0

    /// Only files in the app's attachments folder, found by name: the folder's full path changes when the app is updated.
    var attachment: Attachment? {
        guard let path = Attachments.here(uri)?.path else { return nil }
        return Attachment(path: path, kind: kind == "video" ? .video : .photo, width: width, height: height, duration: Int(duration.rounded()))
    }
}

public final class GraphiteModule: Module {
    private var answers: [String: Task<Void, Never>] = [:]
    private var signingIn: Task<Void, Never>?
    private let lock = NSLock()

    private func glasses() -> [String: Any?] { ["state": Phone.glasses.state.rawValue, "problem": Phone.glasses.problem] }
    private func account(_ a: ChatGPT.Account?) -> [String: Any?] {
        ["signedIn": a != nil, "planOn": a?.planOn == true, "email": a?.email]
    }

    private static func speech() -> [String: Any] {
        let v = Phone.voice
        var all: [String: Any] = ["level": v.speaker.level]
        for (id, pack) in v.models.packs {
            var one: [String: Any] = ["state": v.models.state(id).rawValue, "done": Double(v.models.done(id)) / Double(pack.bytes), "mb": Int((Double(pack.bytes) / 1e6).rounded()), "slow": v.speaker.slow(id)]
            one["problem"] = v.models.problem(id)
            all[id] = one
        }
        return all
    }

    private static var chatsFile: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("chats.json")
    }

    public func definition() -> ModuleDefinition {
        Name("Graphite")
        Events("glasses", "answer", "telegram", "draft", "voice", "speech")

        OnCreate { [weak self] in
            DispatchQueue.main.async {
                Phone.glasses.onChange = { [weak self] in if let self { self.sendEvent("glasses", self.glasses()) } }
                Phone.voice.onPreview = { [weak self] which, ms, levels in self?.sendEvent("voice", ["voice": which, "ms": ms, "levels": levels]) }
            }
            Phone.voice.models.onChange = { [weak self] in if let self { self.sendEvent("speech", Self.speech()) } }
            Phone.voice.models.begin()
            Phone.telegram.onChange = { [weak self] s in self?.sendEvent("telegram", s.dictionary as [String: Any]) }
        }
        OnAppBecomesActive { Phone.voice.models.resume() }
        OnDestroy {
            self.lock.withLock { self.answers.values.forEach { $0.cancel() } }
            self.signingIn?.cancel()
        }

        Function("glasses") { () -> [String: Any?] in self.glasses() }
        Function("startGlasses") { DispatchQueue.main.async { Phone.glasses.start() } }
        Function("stopGlasses") { DispatchQueue.main.async { Phone.glasses.stop() } }

        AsyncFunction("account") { () async -> [String: Any?] in self.account(await Phone.gpt.current) }
        Function("isSetUp") { UserDefaults.standard.bool(forKey: "setUp") }
        Function("setSetUp") { (done: Bool) in UserDefaults.standard.set(done, forKey: "setUp") }

        Function("look") { UserDefaults.standard.string(forKey: "look") ?? "system" }
        Function("setLook") { (look: String) in UserDefaults.standard.set(look, forKey: "look") }
        // The glasses' voice: female or male.
        Function("voice") { Phone.voice.speaker.choice }
        Function("setVoice") { (which: String) in Phone.voice.speaker.choice = which }
        Function("previewVoice") { (which: String, level: String) in Phone.voice.preview(which, level: level) }
        // How good the voice is: low, medium or high. The last two, and what hears the wearer, are downloads.
        Function("speech") { () -> [String: Any] in Self.speech() }
        Function("setLevel") { (level: String) in Phone.voice.use(level) }
        Function("getSpeech") { (id: String) in Phone.voice.models.get(id) }
        Function("stopSpeech") { (id: String) in Phone.voice.models.stop(id) }
        Function("stopPreview") { Phone.voice.stopPreview() }
        // Saved chats stay on this phone. They aren't put in iCloud backups.
        Function("chats") { () -> String in (try? String(contentsOf: Self.chatsFile, encoding: .utf8)) ?? "[]" }
        Function("saveChats") { (json: String) in
            var url = Self.chatsFile
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? json.write(to: url, atomically: true, encoding: .utf8)
            var keep = URLResourceValues(); keep.isExcludedFromBackup = true
            try? url.setResourceValues(keep)
        }
        // System uses the main icon, which follows the phone. Light and Dark pick one. iOS tells the person it changed.
        Function("setIcon") { (look: String) in
            let name: String? = look == "light" ? "AppIconLight" : look == "dark" ? "AppIconDark" : nil
            DispatchQueue.main.async {
                guard UIApplication.shared.supportsAlternateIcons, UIApplication.shared.alternateIconName != name else { return }
                UIApplication.shared.setAlternateIconName(name)
            }
        }

        AsyncFunction("signIn") { (promise: Promise) in
            self.signingIn?.cancel()
            self.signingIn = Task {
                do {
                    let a = try await Phone.gpt.signIn { url in try await SignInPage().show(url) }
                    promise.resolve(self.account(a))
                } catch let p as ChatGPT.Problem { promise.reject(p.kind.rawValue, p.message) } catch {
                    promise.reject("canceled", "")
                }
            }
        }
        Function("cancelSignIn") { self.signingIn?.cancel() }
        AsyncFunction("signOut") { () async -> Bool in await Phone.gpt.signOut() }

        Function("ask") { (id: String, chat: [Line]) in
            let tell: @Sendable ([String: Any]) -> Void = { self.sendEvent("answer", $0.merging(["id": id]) { a, _ in a }) }
            let lines = chat.map { (role: $0.role, text: $0.text, files: $0.files.compactMap(\.attachment)) }
            let task = Task {
                // iOS gives a question that is on its way some time to finish after the person leaves the app.
                let time = await UIApplication.shared.beginBackgroundTask(withName: "answer")
                do {
                    let messages = Attachments.messages(lines)
                    // The attachments ChatGPT may send: those of the newest question that has any.
                    let files = lines.last(where: { !$0.files.isEmpty })?.files ?? []
                    let tools = Phone.connectors.tools(files: files, aloud: false) { d in
                        Phone.drafts.add(d)
                        self.sendEvent("draft", Self.draft(d, turn: id, state: "waiting"))
                    }
                    try await Phone.gpt.ask(messages, tools: tools) { tell(["text": $0]) }
                    tell(["done": true])
                } catch let p as ChatGPT.Problem { tell(["problem": p.kind.rawValue, "message": p.message]) } catch { tell(["done": true]) }
                self.lock.withLock { _ = self.answers.removeValue(forKey: id) }
                await UIApplication.shared.endBackgroundTask(time)
            }
            self.lock.withLock { self.answers[id] = task }
        }
        Function("stopAnswer") { (id: String) in self.lock.withLock { self.answers[id] }?.cancel() }

        // Telegram
        Function("telegram") { () -> [String: Any?] in Phone.telegram.status.dictionary }
        Function("connectTelegram") { Phone.telegram.connect() }
        AsyncFunction("telegramEnter") { (step: String, value: String) async -> String? in await Phone.telegram.enter(step, value) }
        AsyncFunction("disconnectTelegram") { () async in await Phone.telegram.disconnect() }
        // Only the person sends: this is what the Send button calls.
        Function("sendDraft") { (id: String) in
            Task {
                guard let d = Phone.drafts.take(id) else {
                    return self.sendEvent("draft", ["id": id, "state": "failed", "message": "This message expired. Ask again to send it."])
                }
                let time = await UIApplication.shared.beginBackgroundTask(withName: "telegram")
                self.sendEvent("draft", ["id": id, "state": "sending"])
                do {
                    let done = try await Phone.telegram.send(d)
                    self.sendEvent("draft", ["id": id, "state": done ? "sent" : "queued"])
                } catch {
                    // It can be tried again.
                    Phone.drafts.add(d)
                    let why = (error as? TelegramProblem)?.message ?? "Telegram didn’t send it. Try again."
                    self.sendEvent("draft", ["id": id, "state": "failed", "message": why])
                }
                await UIApplication.shared.endBackgroundTask(time)
            }
        }
        Function("cancelDraft") { (id: String) in
            _ = Phone.drafts.take(id)
            self.sendEvent("draft", ["id": id, "state": "canceled"])
        }

        // Photos and videos attached in the chat are copied into the app's own folder, so they stay with the chat.
        AsyncFunction("keepFile") { (uri: String) async -> String? in await Attachments.keep(uri)?.absoluteString }
        Function("forgetFiles") { (keep: [String]) in Attachments.forget(keeping: keep) }
        Function("attachmentsFolder") { Attachments.folder.absoluteString }
    }

    private static func draft(_ d: Draft, turn: String, state: String) -> [String: Any] {
        ["id": d.id, "turn": turn, "state": state, "to": d.chat.name, "kind": d.chat.kind, "text": d.text,
         "files": d.files.map { ["uri": URL(fileURLWithPath: $0.path).absoluteString, "kind": $0.kind.rawValue] }]
    }
}
