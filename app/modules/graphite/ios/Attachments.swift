import AVFoundation
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Photos and videos attached in the chat.
enum Attachments {
    /// Tests on the Mac use a folder of their own.
    nonisolated(unsafe) static var testFolder: URL?
    static var folder: URL {
        testFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("attachments")
    }

    /// The chat for ChatGPT. Only the newest question carries its photos, made small; earlier ones are mentioned in words.
    /// Videos are only mentioned: ChatGPT can't watch them here.
    static func messages(_ lines: [(role: String, text: String, files: [Attachment])]) -> [ChatGPT.Message] {
        let newest = lines.lastIndex { $0.role == "user" }
        return lines.enumerated().map { i, l in
            guard !l.files.isEmpty else { return .init(role: l.role, text: l.text) }
            let photos = i == newest ? l.files.filter { $0.kind == .photo }.compactMap { small($0.path) } : []
            let note = "[Attached \(TelegramTools.count(l.files))\(i == newest ? "" : " earlier in the chat")]"
            var m = ChatGPT.Message(role: l.role, text: l.text.isEmpty ? note : l.text + "\n" + note)
            m.images = photos
            return m
        }
    }

    /// A JPEG at most 1024 pixels wide or high, as a data URL. The picture is turned the right way up.
    static func small(_ path: String, side: Int = 1024) -> String? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: side,
              ] as CFDictionary) else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return "data:image/jpeg;base64," + (data as Data).base64EncodedString()
    }

    /// Copies a picked file into the app's folder, without where it was taken: photos and videos from a phone carry the place
    /// in their metadata, and they may be sent on to other people. HEIC photos become JPEG, which Telegram and ChatGPT both take.
    /// Nil when the place can't be taken out: then the file isn't kept.
    static func keep(_ uri: String) async -> URL? {
        guard let from = URL(string: uri), from.isFileURL else { return nil }
        let dir = folder
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var hidden = URLResourceValues(); hidden.isExcludedFromBackup = true
        var d = dir; try? d.setResourceValues(hidden)
        let ext = from.pathExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        if type?.conforms(to: .movie) == true { return await video(from, in: dir, ext: ext) }
        guard let source = CGImageSourceCreateWithURL(from as CFURL, nil), let kind = CGImageSourceGetType(source) else { return nil }
        if ext == "heic" || ext == "heif" {
            let to = dir.appendingPathComponent(UUID().uuidString + ".jpg")
            guard let dest = CGImageDestinationCreateWithURL(to as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImageFromSource(dest, source, 0, [
                kCGImageDestinationLossyCompressionQuality: 0.9, kCGImagePropertyGPSDictionary: kCFNull!,
            ] as CFDictionary)
            return CGImageDestinationFinalize(dest) && !located(to) ? to : remove(to)
        }
        // The picture itself is copied as it is; only the place goes.
        let to = dir.appendingPathComponent(UUID().uuidString + (ext.isEmpty ? "" : "." + ext))
        if copy(source, kind, to), !located(to) { return to }
        _ = remove(to)
        // Not every kind of picture can be copied like that: then it is saved again, without its metadata.
        return resave(source, kind, to) && !located(to) ? to : remove(to)
    }

    /// Copies the picture untouched with its own metadata, less every tag that says where. Which way up it goes stays.
    private static func copy(_ source: CGImageSource, _ kind: CFString, _ to: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(to as CFURL, kind, CGImageSourceGetCount(source), nil) else { return false }
        let meta = CGImageSourceCopyMetadataAtIndex(source, 0, nil).flatMap(CGImageMetadataCreateMutableCopy) ?? CGImageMetadataCreateMutable()
        for path in places(meta) { CGImageMetadataRemoveTagWithPath(meta, nil, path as CFString) }
        return CGImageDestinationCopyImageSource(dest, source, [
            kCGImageDestinationMetadata: meta, kCGImageDestinationMergeMetadata: false, kCGImageMetadataShouldExcludeGPS: true,
        ] as CFDictionary, nil)
    }

    /// Saves every frame again with no metadata but which way up it goes.
    private static func resave(_ source: CGImageSource, _ kind: CFString, _ to: URL) -> Bool {
        let count = CGImageSourceGetCount(source)
        guard let dest = CGImageDestinationCreateWithURL(to as CFURL, kind, count, nil) else { return false }
        for i in 0..<count {
            guard let image = CGImageSourceCreateImageAtIndex(source, i, nil) else { return false }
            let p = CGImageSourceCopyPropertiesAtIndex(source, i, nil) as? [CFString: Any]
            var keep: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.95]
            if let turn = p?[kCGImagePropertyOrientation] { keep[kCGImagePropertyOrientation] = turn }
            CGImageDestinationAddImage(dest, image, keep as CFDictionary)
        }
        return CGImageDestinationFinalize(dest)
    }

    /// Whether a photo still says where it was taken.
    static func located(_ url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return true }
        let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return p?[kCGImagePropertyGPSDictionary] != nil || !(CGImageSourceCopyMetadataAtIndex(source, 0, nil).map(places) ?? []).isEmpty
    }

    /// The metadata tags that say where: GPS, and the place names photo apps write.
    static func places(_ meta: CGImageMetadata) -> [String] {
        var found: [String] = []
        let words = ["GPS", "Location", "City", "State", "Country", "Sublocation", "Province"]
        CGImageMetadataEnumerateTagsUsingBlock(meta, nil, nil) { path, _ in
            let name = path as String
            if words.contains(where: { name.range(of: $0, options: .caseInsensitive) != nil }) { found.append(name) }
            return true
        }
        return found
    }

    private static func remove(_ url: URL) -> URL? { try? FileManager.default.removeItem(at: url); return nil }

    /// Copies a video without re-encoding it, leaving out the place and other personal details in its metadata.
    private static func video(_ from: URL, in dir: URL, ext: String) async -> URL? {
        let asset = AVURLAsset(url: from)
        let type: AVFileType = ext == "mp4" ? .mp4 : ext == "m4v" ? .m4v : .mov
        let to = dir.appendingPathComponent(UUID().uuidString + "." + (type == .mp4 ? "mp4" : type == .m4v ? "m4v" : "mov"))
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { return nil }
        session.metadataItemFilter = .forSharing()
        if #available(iOS 18, *) {
            do { try await session.export(to: to, as: type) } catch { return remove(to) }
        } else {
            session.outputURL = to
            session.outputFileType = type
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in session.exportAsynchronously { done.resume() } }
            guard session.status == .completed else { return remove(to) }
        }
        let left = (try? await AVURLAsset(url: to).load(.metadata)) ?? []
        return left.contains { $0.identifier == .quickTimeMetadataLocationISO6709 || $0.identifier == .commonIdentifierLocation } ? remove(to) : to
    }

    /// A kept file, by its name in the attachments folder. Nil for anything else.
    static func here(_ uri: String) -> URL? {
        guard let name = URL(string: uri)?.lastPathComponent, !name.isEmpty, name != "..", name != "." else { return nil }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Deletes kept files that no saved chat uses any more. Files are matched by name, since the folder moves when the app is updated.
    static func forget(keeping keep: [String]) {
        let used = Set(keep.compactMap { URL(string: $0)?.lastPathComponent })
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for f in all where !used.contains(f.lastPathComponent) { try? FileManager.default.removeItem(at: f) }
    }
}
