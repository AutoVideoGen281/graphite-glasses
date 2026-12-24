import CryptoKit
import Foundation
import Network
import os

/// The speech models that are too big to ship inside the app: what hears the wearer, and the medium and high voices.
/// Assets/speech/models.json lists their files, with a fixed version and checksum for each, for both phones.
/// iphone.json next to it replaces the models that run on the iPhone's Neural Engine.
/// iOS downloads them by itself, also while the app is closed. A model is ready only once every file has been checked.
final class Models: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    struct Part: Decodable { let name: String, bytes: Int64, sha256: String }
    struct Pack: Decodable {
        let from: String, files: [Part]
        var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
    }
    enum State: String { case none, wifi, loading, failed, ready }
    static let hearing = "hearing"

    /// A model's state changed, or its download moved on. Called from any thread.
    var onChange: () -> Void = {}
    /// A model was just downloaded. Called from the download queue.
    var onReady: (_ id: String) -> Void = { _ in }

    let packs: [String: Pack]
    private let root: URL
    private let log = Logger(subsystem: "com.graphiteglasses.graphite", category: "voice")
    private let lock = NSLock()
    /// Bytes so far of each file on its way, by "model/file".
    private var moving: [String: Int64] = [:]
    private var problems: [String: String] = [:]
    private var tries: [String: Int] = [:]
    private var told = Date.distantPast
    private let network = NWPathMonitor()
    private var freeNetwork = false
    private let configuration: URLSessionConfiguration
    private lazy var session: URLSession = {
        let q = OperationQueue()
        q.maxConcurrentOperationCount = 1
        q.qualityOfService = .utility
        return URLSession(configuration: configuration, delegate: self, delegateQueue: q)
    }()

    init(list: URL?, own: URL? = nil, root: URL, configuration: URLSessionConfiguration) {
        func read(_ list: URL?) -> [String: Pack] { list.flatMap { try? JSONDecoder().decode([String: Pack].self, from: Data(contentsOf: $0)) } ?? [:] }
        packs = read(list).merging(read(own)) { $1 }
        self.root = root
        self.configuration = configuration
        super.init()
        network.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock { self.freeNetwork = path.status == .satisfied && !path.isExpensive && !path.isConstrained }
            self.resume()
        }
    }

    convenience override init() {
        let c = URLSessionConfiguration.background(withIdentifier: "com.graphiteglasses.speech")
        c.sessionSendsLaunchEvents = false
        self.init(list: Bundle.main.url(forResource: "models", withExtension: "json", subdirectory: "speech"),
                  own: Bundle.main.url(forResource: "iphone", withExtension: "json", subdirectory: "speech"),
                  root: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("speech"), configuration: c)
    }

    /// The folder with the model's files, or nil when it isn't all there.
    func folder(_ id: String) -> URL? {
        let at = root.appendingPathComponent(id)
        guard let version = version(id), (try? String(contentsOf: at.appendingPathComponent(".ready"), encoding: .utf8)) == version else { return nil }
        return at
    }
    private func version(_ id: String) -> String? { packs[id]?.files.map { String($0.sha256.prefix(8)) }.joined() }

    func state(_ id: String) -> State {
        if folder(id) != nil { return .ready }
        return lock.withLock {
            if moving.keys.contains(where: { $0.hasPrefix(id + "/") }) { return .loading }
            if problems[id] != nil { return .failed }
            return id == Self.hearing && wanted(id) != false && !freeNetwork ? .wifi : .none
        }
    }
    func problem(_ id: String) -> String? { lock.withLock { problems[id] } }
    func done(_ id: String) -> Int64 {
        guard let pack = packs[id] else { return 0 }
        return lock.withLock { pack.files.reduce(0) { $0 + (here(id, $1) ? $1.bytes : moving["\(id)/\($1.name)"] ?? 0) } }
    }
    private func here(_ id: String, _ part: Part) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent("\(id)/\(part.name)").path) }

    // What the person asked for is remembered, so a download goes on after the app was closed. Nil: never asked.
    private func wanted(_ id: String) -> Bool? { UserDefaults.standard.object(forKey: "get.\(id)") as? Bool }

    /// Starts watching the network, and goes on with what was asked for.
    func begin() { network.start(queue: DispatchQueue(label: "speech-network", qos: .utility)) }

    /// Goes on with what was asked for. Hearing starts by itself, but only on Wi-Fi.
    func resume() {
        let free = lock.withLock { freeNetwork }
        for id in packs.keys where wanted(id) == true || (id == Self.hearing && wanted(id) == nil && free) { start(id, anyNetwork: wanted(id) == true) }
        onChange()
    }

    /// The person asked for it, so it may use mobile data.
    func get(_ id: String) {
        UserDefaults.standard.set(true, forKey: "get.\(id)")
        lock.withLock { tries[id] = 0 }
        start(id, anyNetwork: true)
    }

    /// Stops the download. What is already here stays, so asking again goes on from there.
    func stop(_ id: String) {
        UserDefaults.standard.set(false, forKey: "get.\(id)")
        lock.withLock {
            problems[id] = nil
            moving = moving.filter { !$0.key.hasPrefix(id + "/") }
        }
        session.getAllTasks { for case let t as URLSessionDownloadTask in $0 where t.taskDescription?.hasPrefix(id + "/") == true { t.cancel { self.keep($0, t.taskDescription) } } }
        onChange()
    }

    private func start(_ id: String, anyNetwork: Bool) {
        guard let pack = packs[id], folder(id) == nil else { return }
        let missing = pack.files.filter { !here(id, $0) }
        if missing.isEmpty { return finish(id) }
        let folder = root.appendingPathComponent(id)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Models can be downloaded again, so they don't belong in a backup.
        var top = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? top.setResourceValues(values)
        let space = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        guard space > pack.bytes + 300_000_000 else { return fail(id, "There isn’t enough free space. It needs \(pack.bytes / 1_000_000) MB.") }
        session.getAllTasks { tasks in
            // iOS may still be working on it from the last time the app was open.
            let going = Set(tasks.filter { $0.state == .running || $0.state == .suspended }.compactMap(\.taskDescription))
            for part in missing {
                // Some files are in folders of their own.
                try? FileManager.default.createDirectory(at: folder.appendingPathComponent(part.name).deletingLastPathComponent(), withIntermediateDirectories: true)
                let key = "\(id)/\(part.name)"
                let fresh = self.lock.withLock { () -> Bool in
                    self.problems[id] = nil
                    if self.moving[key] != nil { return false }
                    self.moving[key] = 0
                    return !going.contains(key)
                }
                guard fresh, let url = URL(string: pack.from + part.name) else { continue }
                let task: URLSessionDownloadTask
                if let half = try? Data(contentsOf: self.half(key)) {
                    try? FileManager.default.removeItem(at: self.half(key))
                    task = self.session.downloadTask(withResumeData: half)
                } else {
                    var ask = URLRequest(url: url)
                    ask.allowsExpensiveNetworkAccess = anyNetwork
                    ask.allowsConstrainedNetworkAccess = anyNetwork
                    task = self.session.downloadTask(with: ask)
                }
                task.taskDescription = key
                task.resume()
            }
            self.onChange()
        }
    }

    /// What iOS needs to go on with a file that was stopped.
    private func half(_ key: String) -> URL { root.appendingPathComponent(key + ".half") }
    private func keep(_ data: Data?, _ key: String?) { if let data, let key { try? data.write(to: half(key)) } }

    private func fail(_ id: String, _ why: String) {
        lock.withLock {
            problems[id] = why
            moving = moving.filter { !$0.key.hasPrefix(id + "/") }
        }
        onChange()
    }

    private func finish(_ id: String) {
        guard let version = version(id), folder(id) == nil else { return }
        tidy(id)
        try? version.write(to: root.appendingPathComponent("\(id)/.ready"), atomically: true, encoding: .utf8)
        onReady(id)
        onChange()
    }

    /// Removes what an older version of the app downloaded for this model.
    private func tidy(_ id: String) {
        let at = root.appendingPathComponent(id), keep = Set(packs[id]!.files.map { $0.name.split(separator: "/")[0] })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: at.path)) ?? [] where !keep.contains(Substring(name)) {
            try? FileManager.default.removeItem(at: at.appendingPathComponent(name))
        }
    }

    private func part(_ task: URLSessionTask) -> (id: String, key: String, part: Part)? {
        guard let key = task.taskDescription, let slash = key.firstIndex(of: "/") else { return nil }
        let id = String(key[..<slash]), name = String(key[key.index(after: slash)...])
        return packs[id]?.files.first { $0.name == name }.map { (id, key, $0) }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite: Int64) {
        guard let (_, key, _) = part(t) else { return }
        let tell = lock.withLock { () -> Bool in
            guard moving[key] != nil else { return false }
            moving[key] = n
            guard Date().timeIntervalSince(told) > 0.25 else { return false }
            told = Date()
            return true
        }
        if tell { onChange() }
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        guard let (id, key, part) = part(t) else { return }
        guard (t.response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? false else { return retry(id, key, nil) }
        guard Self.sha256(file) == part.sha256 else { return fail(id, "The download was damaged. Try again.") }
        let to = root.appendingPathComponent(key)
        try? FileManager.default.removeItem(at: to)
        do { try FileManager.default.moveItem(at: file, to: to) } catch { return fail(id, "The phone couldn’t save the download. Try again.") }
        lock.withLock { moving[key] = nil }
        if packs[id]!.files.allSatisfy({ here(id, $0) }) { finish(id) } else { onChange() }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error as NSError?, let (id, key, _) = part(t) else { return }
        log.info("\(key, privacy: .public) stopped: \(error.localizedDescription, privacy: .public)")
        let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        // Stopped by the person: `stop` keeps what is here.
        if lock.withLock({ moving[key] }) == nil { return }
        retry(id, key, data)
    }

    /// A short break in the connection isn't worth telling the person about.
    private func retry(_ id: String, _ key: String, _ data: Data?) {
        keep(data, key)
        let again = lock.withLock { () -> Bool in
            moving[key] = nil
            tries[id, default: 0] += 1
            return tries[id]! <= 4
        }
        guard again else { return fail(id, "The download stopped. Check your connection and try again.") }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.5) { self.start(id, anyNetwork: self.wanted(id) == true) }
    }

    static func sha256(_ file: URL) -> String? {
        guard let f = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? f.close() }
        var sum = SHA256()
        while let part = autoreleasepool(invoking: { try? f.read(upToCount: 1 << 20) }), !part.isEmpty { sum.update(data: part) }
        return sum.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
