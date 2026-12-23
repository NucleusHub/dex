import Foundation
import UIKit

/// Binder covers and card photos picked on this device. Saved locally first (`local:<file>`), so a cover works offline;
/// sync uploads it to the server and keeps the local copy for display.
enum CoverFiles {
    static let prefix = "local:"
    private static var dir: URL { URL.applicationSupportDirectory.appending(path: "covers", directoryHint: .isDirectory) }

    /// Shrinks and saves a picked picture; returns the `local:` reference for `BinderCover.url`.
    static func save(_ data: Data) -> String? {
        guard let image = UIImage(data: data) else { return nil }
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let scale = min(1, 1200 / max(pixels.width, pixels.height))
        let size = CGSize(width: (pixels.width * scale).rounded(), height: (pixels.height * scale).rounded())
        // The default format draws at the screen's scale: three times the pixels.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        guard let jpeg = resized.jpegData(compressionQuality: 0.82) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "\(UUID().uuidString).jpg"
        do { try jpeg.write(to: dir.appending(path: name), options: .atomic) } catch { return nil }
        return prefix + name
    }

    static func isLocal(_ url: String) -> Bool { url.hasPrefix(prefix) }

    static func file(_ url: String) -> URL? {
        guard isLocal(url) else { return nil }
        return dir.appending(path: String(url.dropFirst(prefix.count)))
    }

    /// `POST /api/dex/upload`, answering `{ url: "/api/dex/uploads/…" }`.
    @MainActor
    static func upload(_ url: String, auth: NucleusID) async throws -> String {
        guard let file = file(url), let data = try? Data(contentsOf: file) else { throw URLError(.fileDoesNotExist) }
        let boundary = "dex-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"cover.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: NucleusID.origin.appending(path: "api/dex/upload"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (reply, response) = try await auth.authorized(request)
        guard response.statusCode == 200,
              let remote = (try? JSONDecoder().decode([String: String].self, from: reply))?["url"] else { throw URLError(.badServerResponse) }
        // Remember which upload a local file became, so the picture still shows from disk.
        UserDefaults.standard.set(url, forKey: "cover:\(remote)")
        return remote
    }

    /// Where to load a picked picture from: this device's file when it has one, else the server's upload.
    @MainActor
    static func displayURL(_ url: String) -> URL? {
        if let file = file(url) ?? localFor(remote: url) { return file }
        if url.hasPrefix("http") { return URL(string: url) }
        guard !url.isEmpty, ActiveServer.config != nil else { return nil }
        return URL(string: url, relativeTo: NucleusID.origin)
    }

    /// The local file behind an uploaded cover, if this device picked it.
    static func localFor(remote: String) -> URL? {
        UserDefaults.standard.string(forKey: "cover:\(remote)").flatMap(file)
    }
}
