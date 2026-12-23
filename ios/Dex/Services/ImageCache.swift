import CryptoKit
import SwiftUI
import UIKit

/// Card art and set logos on disk, so anything seen once still shows offline.
actor ImageCache {
    static let shared = ImageCache()

    private let dir: URL
    private let memory = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    init(dir: URL = URL.cachesDirectory.appending(path: "images", directoryHint: .isDirectory)) {
        self.dir = dir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        memory.countLimit = 300
    }

    nonisolated func cached(_ url: URL) -> UIImage? { memory.object(forKey: url as NSURL) }

    func image(_ url: URL) async -> UIImage? {
        if let hit = memory.object(forKey: url as NSURL) { return hit }
        if let task = inFlight[url] { return await task.value }
        let file = dir.appending(path: Self.key(url))
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            if url.isFileURL {
                let image = (try? Data(contentsOf: url)).flatMap(UIImage.init(data:))
                return image?.preparingForDisplay() ?? image
            }
            if let data = try? Data(contentsOf: file), let image = UIImage(data: data) { return image.preparingForDisplay() ?? image }
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else { return nil }
            try? data.write(to: file, options: .atomic)
            return image.preparingForDisplay() ?? image
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { memory.setObject(image, forKey: url as NSURL) }
        return image
    }

    /// Fetches images ahead (e.g. a whole set) without holding them in memory.
    func prefetch(_ urls: [URL], progress: (@Sendable (Int) -> Void)? = nil) async {
        var done = 0
        await withTaskGroup(of: Void.self) { group in
            var queue = urls.makeIterator()
            func next() {
                guard let url = queue.next() else { return }
                let file = dir.appending(path: Self.key(url))
                group.addTask {
                    guard !FileManager.default.fileExists(atPath: file.path()) else { return }
                    if let (data, response) = try? await URLSession.shared.data(from: url), (response as? HTTPURLResponse)?.statusCode == 200 {
                        try? data.write(to: file, options: .atomic)
                    }
                }
            }
            for _ in 0..<6 { next() }
            while await group.next() != nil {
                done += 1
                progress?(done)
                next()
            }
        }
    }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func diskSize() -> Int64 {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e { total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total
    }

    private static func key(_ url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined() + "." + (url.pathExtension.isEmpty ? "img" : url.pathExtension)
    }
}

/// An image from `ImageCache`, with a placeholder while it loads or when it can't.
struct CachedImage<Placeholder: View>: View {
    let url: URL?
    var contentMode: ContentMode = .fit
    @ViewBuilder var placeholder: () -> Placeholder
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            if let hit = ImageCache.shared.cached(url) { image = hit; return }
            image = nil
            image = await ImageCache.shared.image(url)
        }
    }
}
