// Runs the iPhone's ChatGPT code on the Mac against fake_openai.py. See run.sh.
import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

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

// Photos and Telegram.
try await mode()
var photo = ChatGPT.Message(role: "user", text: "what is this"); photo.images = ["data:image/jpeg;base64,AAAA"]
let seen = Text(); try await gpt.ask([photo]) { seen.add($0) }
check(seen.all.contains("what is this +1 image"), "an attached photo is sent with the question")

final class Kept: @unchecked Sendable {
    private let lock = NSLock(); private var all: [Draft] = []
    func add(_ d: Draft) { lock.withLock { all.append(d) } }
    var drafts: [Draft] { lock.withLock { all } }
}
let telegram = FakeTelegram()
telegram.connect(); _ = await telegram.enter("phone", "+961 3 123456"); _ = await telegram.enter("code", "12345")
check(telegram.status.state == "connected", "the stand-in Telegram is connected")
let kept = Kept(), video = Attachment(path: "/tmp/v.mp4", kind: .video, width: 720, height: 1280, duration: 4)
let tools = TelegramTools(account: telegram, files: [video]) { kept.add($0) }
let told = Text()
try await gpt.ask([.init(role: "user", text: "tell Sara saying I'm running late")], tools: tools) { told.add($0) }
check(kept.drafts.count == 1 && kept.drafts[0].chat.name == "Sara Haddad" && kept.drafts[0].text == "I'm running late", "ChatGPT finds Sara and prepares the message")
check(kept.drafts[0].files.isEmpty, "nothing attached unless asked")
check(telegram.sent.isEmpty, "and nothing is sent by ChatGPT")
check(told.all.hasPrefix("Looking.\n\nDone:") && told.all.contains("waiting for the person to tap Send"), "it is told the message waits for the person")
var withVideo = ChatGPT.Message(role: "user", text: "send it to Family saying look"); withVideo.images = ["data:image/jpeg;base64,AAAA"]
try await gpt.ask([withVideo], tools: tools) { _ in }
check(kept.drafts.count == 2 && kept.drafts[1].chat.kind == "group" && kept.drafts[1].files == [video], "attachments go along when asked")
let nobody = Text()
try await gpt.ask([.init(role: "user", text: "send it to Zed saying hi")], tools: tools) { nobody.add($0) }
check(kept.drafts.count == 2 && nobody.all.contains("Nobody matched"), "nobody found, nothing prepared")
try await mode("loop=1"); await fails(.other, "a tool loop that never ends") { try await gpt.ask([.init(role: "user", text: "x")], tools: tools) { _ in } }
try await mode()
let drafts = Drafts(); drafts.add(kept.drafts[0])
check(drafts.take(kept.drafts[0].id) != nil && drafts.take(kept.drafts[0].id) == nil, "a draft can be sent or canceled only once")
check(try await telegram.send(kept.drafts[0]), "sent"); check(telegram.sent.count == 1, "sending is the person's step")
check(await telegram.enter("phone", "1") == "That step is over.", "steps can't be repeated")
await telegram.disconnect(); check(telegram.status.state == "off", "disconnecting")
check(await tools.run("find_telegram_chat", "{\"query\":\"Sara\"}").contains("isn’t connected"), "a disconnected Telegram is explained to ChatGPT")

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
// Photos and videos keep no trace of where they were taken.
let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("graphite-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: scratch) }
Attachments.testFolder = scratch.appendingPathComponent("attachments")
let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 33.89, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 35.5, kCGImagePropertyGPSLongitudeRef: "E"]
let tiny = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
for (ext, type) in [("jpg", UTType.jpeg), ("png", .png), ("heic", .heic)] {
    let original = scratch.appendingPathComponent("photo.\(ext)")
    let dest = CGImageDestinationCreateWithURL(original as CFURL, type.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, tiny, [kCGImagePropertyGPSDictionary: gps, kCGImagePropertyOrientation: 6] as CFDictionary)
    check(CGImageDestinationFinalize(dest) && Attachments.located(original), "a \(ext) photo that says where it was taken")
    let kept = await Attachments.keep(original.absoluteString)
    check(kept != nil && !Attachments.located(kept!), "a \(ext) is kept without the place")
    let props = kept.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
    check(props?[kCGImagePropertyOrientation] as? Int == 6 && props?[kCGImagePropertyPixelWidth] as? Int == 64, "and stays the same picture, the right way up")
}
let movie = scratch.appendingPathComponent("video.mov")
let writer = try AVAssetWriter(outputURL: movie, fileType: .mov)
let place = AVMutableMetadataItem(); place.identifier = .quickTimeMetadataLocationISO6709; place.value = "+33.8900+035.5000/" as NSString
writer.metadata = [place]
let track = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48])
let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: track, sourcePixelBufferAttributes: nil)
writer.add(track); writer.startWriting(); writer.startSession(atSourceTime: .zero)
for i in 0..<10 {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32ARGB, nil, &buffer)
    while !track.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
    frames.append(buffer!, withPresentationTime: CMTime(value: Int64(i), timescale: 10))
}
track.markAsFinished(); await writer.finishWriting()
let placed = { (url: URL) async in ((try? await AVURLAsset(url: url).load(.metadata)) ?? []).contains { $0.identifier == .quickTimeMetadataLocationISO6709 } }
check(await placed(movie), "a video that says where it was taken")
let keptMovie = await Attachments.keep(movie.absoluteString)
check(keptMovie != nil, "is kept")
if let keptMovie {
    check(!(await placed(keptMovie)), "without the place")
    check(((try? await AVURLAsset(url: keptMovie).load(.duration).seconds) ?? 0) > 0.8, "and with all of the video")
}

print("All \(passed) checks passed")
exit(0)
