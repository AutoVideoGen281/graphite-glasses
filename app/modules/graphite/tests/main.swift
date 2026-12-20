// Runs the iPhone's ChatGPT code on the Mac against fake_openai.py. See run.sh.
import Foundation

final class MemoryStore: Store, @unchecked Sendable {
    private let lock = NSLock(); private var all: [String: Data] = [:]
    func read(_ n: String) -> Data? { lock.withLock { all[n] } }
    func write(_ n: String, _ d: Data?) { lock.withLock { all[n] = d } }
}
final class Text: @unchecked Sendable {
    private let lock = NSLock(); private var t = ""
    func add(_ s: String) { lock.withLock { t += s } }
    var all: String { lock.withLock { t } }
}

let base = CommandLine.arguments[1]
let places = ChatGPT.Places(auth: base + "/auth", issuer: base, keys: base + "/jwks", api: base + "/v1")
let store = MemoryStore()
var passed = 0
func check(_ ok: Bool, _ what: String) { if ok { passed += 1; print("ok  ", what) } else { print("FAIL", what); exit(1) } }
func get(_ path: String) async throws -> Data { try await URLSession.shared.data(from: URL(string: base + path)!).0 }
func mode(_ m: String = "") async throws { _ = try await get("/mode?" + m) }
/// Stands in for the browser: follows the redirect to the phone's own address.
let browse: @Sendable (URL) async throws -> Void = { url in
    let (_, r) = try await URLSession(configuration: .ephemeral).data(from: url)
    if (r as? HTTPURLResponse)?.statusCode != 200 { throw ChatGPT.Problem(.other, "browser got \((r as? HTTPURLResponse)?.statusCode ?? 0)") }
    try await Task.sleep(nanoseconds: 60_000_000_000)
}
func fails(_ kind: ChatGPT.Problem.Kind, _ what: String, _ work: () async throws -> Void) async {
    do { try await work(); check(false, what + ": nothing failed") } catch let p as ChatGPT.Problem { check(p.kind == kind, "\(what) -> \(p.kind)") } catch { check(false, "\(what): \(error)") }
}
func ask(_ g: ChatGPT, _ t: String = "Hi") async throws -> String { let x = Text(); try await g.ask([.init(role: "user", text: t)]) { x.add($0) }; return x.all }

try await mode()
var gpt = ChatGPT(store: store, places: places)
await fails(.signIn, "asking before signing in") { _ = try await ask(gpt) }
await fails(.canceled, "closing the page") { _ = try await gpt.signIn { _ in throw ChatGPT.Problem(.canceled) } }
try await mode("deny=1"); await fails(.declined, "saying no") { _ = try await gpt.signIn(open: browse) }
try await mode("state=old"); await fails(.other, "wrong state") { _ = try await gpt.signIn(open: browse) }
for (m, w) in [("badsig=1", "bad signature"), ("iss=x", "wrong issuer"), ("nonce=x", "wrong nonce"), ("exp=-500", "old ID token")] {
    try await mode(m); await fails(.other, w) { _ = try await gpt.signIn(open: browse) }
}
check(await gpt.current == nil, "none of those signed in")
try await mode("swap=no")
do { _ = try await gpt.signIn(open: browse); check(false, "a refused code") } catch let p as ChatGPT.Problem { check(p.kind == .other && p.message.contains("invalid_grant"), "a refused code is explained") }
check(store.read("client") == nil, "and the next sign-in starts fresh")
try await mode("swap=first")
do {
    let other = ChatGPT(store: MemoryStore(), places: places)
    check(try await other.signIn(open: browse).planOn, "a refused first sign-in starts again with the ID it was given")
}

try await mode("noplan=1")
var a = try await gpt.signIn(open: browse)
check(a.signedIn && !a.planOn && a.email == "test@example.com", "signed in, plan not turned on")
await fails(.planOff, "asking without the plan") { _ = try await ask(gpt) }
try await mode("prompt=consent")
a = try await gpt.signIn(open: browse)
check(a.planOn && a.clientID == "oaiapp_1", "turning the plan on asks again with the same client")

try await mode()
check(try await ask(gpt, "café & +1") == "You said: café & +1 ✓ (1) ", "question and streamed answer")
let x = Text()
try await gpt.ask([.init(role: "user", text: "a"), .init(role: "assistant", text: "b"), .init(role: "user", text: "c")]) { x.add($0) }
check(x.all.contains("(3)"), "the open chat is sent along")

gpt = ChatGPT(store: store, places: places)
check(await gpt.current?.planOn == true, "still signed in after a restart")
try await mode("expire=1"); check(try await ask(gpt).hasPrefix("You said"), "a rejected token is renewed once")
try await mode("expires=1"); _ = try await gpt.signIn(open: browse); try await mode()
async let q1 = ask(gpt, "1"), q2 = ask(gpt, "2"), q3 = ask(gpt, "3")
_ = try await (q1, q2, q3)
let log = try JSONDecoder().decode([String].self, from: try await get("/log"))
check(log.filter { $0 == "/auth/oauth/token" }.count == 1, "three questions at once renew the token once")

for (m, k) in [("status=429&code=subscription_sharing_usage_limit_exceeded", ChatGPT.Problem.Kind.limit), ("status=403", .notAllowed), ("status=503", .busy),
               ("failed=subscription_sharing_usage_limit_exceeded", .limit), ("cut=1", .offline)] {
    try await mode(m); await fails(k, m) { _ = try await ask(gpt) }
}
try await mode("slow=0.3")
let slow = Task { try await ask(gpt, "one two three four five six") }
try await Task.sleep(nanoseconds: 500_000_000); slow.cancel()
do { _ = try await slow.value; check(false, "stopping") } catch { check(!(error is ChatGPT.Problem), "stopping an answer") }

try await mode("expires=1"); _ = try await gpt.signIn(open: browse)
try await mode("refresh=down"); await fails(.busy, "renewing while OpenAI is down") { _ = try await ask(gpt) }
check(await gpt.current != nil, "that doesn't sign them out")
try await mode("refresh=over"); await fails(.signIn, "session ended at OpenAI") { _ = try await ask(gpt) }
check(await gpt.current == nil, "that does")

try await mode(); _ = try await gpt.signIn(open: browse)
check(await gpt.signOut(), "sign out is confirmed"); check(await gpt.current == nil, "signed out")
try await mode("sub=user-2&other=1"); a = try await gpt.signIn(open: browse); check(a.subject == "user-2", "after signing out, anyone can sign in")
_ = await gpt.signOut(); store.write("client", Data("oaiapp_1".utf8))
a = try await gpt.signIn(open: browse); check(a.subject == "user-2", "an ID left by an earlier version isn't used")
try await mode("sub=user-2&expires=1"); _ = try await gpt.signIn(open: browse)
try await mode("refresh=over"); await fails(.signIn, "the session ends") { _ = try await ask(gpt) }
try await mode("sub=user-3&other=1"); await fails(.other, "someone else with the old ID") { _ = try await gpt.signIn(open: browse) }
a = try await gpt.signIn(open: browse); check(a.subject == "user-3", "then it works as a new one")
print("All \(passed) checks passed")
exit(0)
