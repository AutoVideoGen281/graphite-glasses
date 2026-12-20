import Foundation
import Network

/// A tiny web server that only this phone can reach. The browser brings the sign-in answer here.
final class CallbackServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "graphite.callback")
    private var listener: NWListener?
    private var port: NWEndpoint.Port = .any
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var answer: [String: String]?
    private var stopped = false
    private var back: NSObjectProtocol?

    func start() async throws -> UInt16 {
        // Written out because this file also runs on the Mac, for the tests.
        back = NotificationCenter.default.addObserver(forName: .init("UIApplicationWillEnterForegroundNotification"), object: nil, queue: nil) { [weak self] _ in self?.restart() }
        return try await withCheckedThrowingContinuation { (c: CheckedContinuation<UInt16, Error>) in
            queue.async { self.listen(c) }
        }
    }

    /// iOS can close the server while the app is in the background, for example when the person gets a code
    /// from their email. This opens it again at the same address.
    private func restart() {
        queue.async {
            guard !self.stopped, self.listener != nil else { return }
            self.listener?.cancel()
            self.queue.asyncAfter(deadline: .now() + 0.1) { if !self.stopped { self.listen(nil) } }
        }
    }

    private func listen(_ started: CheckedContinuation<UInt16, Error>?) {
        var started = started
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        options.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: options) else {
            started?.resume(throwing: ChatGPT.Problem(.other, "Graphite couldn't start the sign-in. Try again."))
            return
        }
        listener = l
        l.newConnectionHandler = { [weak self] in self?.serve($0) }
        l.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.port = l.port ?? .any
                started?.resume(returning: l.port?.rawValue ?? 0)
                started = nil
            case .failed, .cancelled:
                started?.resume(throwing: ChatGPT.Problem(.other, "Graphite couldn't start the sign-in. Try again."))
                started = nil
            default: break
            }
        }
        l.start(queue: queue)
    }

    func reply() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                queue.async {
                    if let a = self.answer { c.resume(returning: a) }
                    else if self.stopped { c.resume(throwing: CancellationError()) }
                    else { self.waiting = c }
                }
            }
        } onCancel: { stop() }
    }

    func stop() {
        queue.async {
            self.stopped = true
            if let back = self.back { NotificationCenter.default.removeObserver(back); self.back = nil }
            self.waiting?.resume(throwing: CancellationError())
            self.waiting = nil
            // Let the last page finish loading.
            let l = self.listener
            self.queue.asyncAfter(deadline: .now() + 0.5) { l?.cancel() }
            self.listener = nil
        }
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ so: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, error in
            guard let self else { return c.cancel() }
            let all = so + (data ?? Data())
            if let end = all.range(of: Data("\r\n".utf8)) {
                self.handle(c, String(decoding: all[..<end.lowerBound], as: UTF8.self))
            } else if done || error != nil || all.count > 16_384 { c.cancel() } else { self.read(c, all) }
        }
    }

    private func handle(_ c: NWConnection, _ line: String) {
        let words = line.split(separator: " ")
        guard words.count >= 2, words[0] == "GET", let url = URLComponents(string: "http://127.0.0.1" + words[1]),
              url.path == "/auth/callback" else { return send(c, "404 Not Found", "") }
        var got: [String: String] = [:]
        for item in (url.percentEncodedQuery ?? "").split(separator: "&") {
            let kv = item.split(separator: "=", maxSplits: 1).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "" }
            if kv.count == 2 { got[kv[0]] = kv[1] }
        }
        send(c, "200 OK", Self.page)
        guard answer == nil else { return }
        answer = got
        waiting?.resume(returning: got)
        waiting = nil
    }

    private func send(_ c: NWConnection, _ status: String, _ body: String) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
        c.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in c.cancel() })
    }

    static let page = """
    <!doctype html><html lang="en"><meta name="viewport" content="width=device-width"><title>Graphite</title>\
    <style>:root{color-scheme:light dark}body{font:500 22px/1.3 -apple-system,sans-serif;margin:0;height:80vh;display:grid;place-items:center}</style>\
    <p>Going back to Graphite</p></html>
    """
}
