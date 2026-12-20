import ExpoModulesCore
import UIKit

/// Lives as long as the app, not the screen. The glasses must keep working while the phone is locked.
private enum Phone {
    static let gpt = ChatGPT(store: KeychainStore(), places: places)
    static let glasses = Glasses()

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

public final class GraphiteModule: Module {
    private var answers: [String: Task<Void, Never>] = [:]
    private var signingIn: Task<Void, Never>?
    private let lock = NSLock()

    private func glasses() -> [String: Any?] { ["state": Phone.glasses.state.rawValue, "problem": Phone.glasses.problem] }
    private func account(_ a: ChatGPT.Account?) -> [String: Any?] {
        ["signedIn": a != nil, "planOn": a?.planOn == true, "email": a?.email]
    }

    public func definition() -> ModuleDefinition {
        Name("Graphite")
        Events("glasses", "answer")

        OnCreate { [weak self] in
            DispatchQueue.main.async {
                Phone.glasses.onChange = { [weak self] in if let self { self.sendEvent("glasses", self.glasses()) } }
            }
        }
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

        Function("ask") { (id: String, chat: [[String: String]]) in
            let tell: @Sendable ([String: Any]) -> Void = { self.sendEvent("answer", $0.merging(["id": id]) { a, _ in a }) }
            let task = Task {
                // iOS gives a question that is on its way some time to finish after the person leaves the app.
                let time = await UIApplication.shared.beginBackgroundTask(withName: "answer")
                do {
                    try await Phone.gpt.ask(chat.map { .init(role: $0["role"] ?? "user", text: $0["text"] ?? "") }) { tell(["text": $0]) }
                    tell(["done": true])
                } catch let p as ChatGPT.Problem { tell(["problem": p.kind.rawValue, "message": p.message]) } catch { tell(["done": true]) }
                self.lock.withLock { _ = self.answers.removeValue(forKey: id) }
                await UIApplication.shared.endBackgroundTask(time)
            }
            self.lock.withLock { self.answers[id] = task }
        }
        Function("stopAnswer") { (id: String) in self.lock.withLock { self.answers[id] }?.cancel() }
    }
}
