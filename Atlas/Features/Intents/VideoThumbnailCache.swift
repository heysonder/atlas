import Foundation
import os

/// Holds poster bytes for videos handed to Siri. Siri's result cards don't
/// load remote image URLs, so a video only shows its thumbnail there when the
/// entity's display representation carries the image data itself.
nonisolated enum VideoThumbnailCache {
    private static let log = Logger(subsystem: "sh.cmf.atlas", category: "siri-thumbnails")

    // A plain locked dictionary, not NSCache: NSCache drops its contents when
    // the app is in the background, which is where intents run.
    private static let store = OSAllocatedUnfairLock(initialState: (order: [String](), byID: [String: Data]()))
    private static let maximumEntries = 48
    private static let maximumBytes = 256 * 1_024

    static func data(for videoID: String) -> Data? {
        store.withLock { $0.byID[videoID] }
    }

    private static func insert(_ data: Data, for videoID: String) {
        store.withLock { state in
            if state.byID.updateValue(data, forKey: videoID) == nil { state.order.append(videoID) }
            while state.order.count > maximumEntries {
                state.byID.removeValue(forKey: state.order.removeFirst())
            }
        }
    }

    /// Fetches the posters of a handful of search results in parallel. Each
    /// request is short-lived so a slow image host can't hold up Siri's reply;
    /// a video whose poster doesn't arrive simply shows without one.
    static func prefetch(_ videos: [VideoEntity]) async {
        let client = await MainActor.run { (try? IntentDataStore.app?.httpClient) ?? AppModel.publicHTTPClient }
        await withTaskGroup(of: Void.self) { group in
            for video in videos where data(for: video.id) == nil {
                guard let thumbnail = video.thumbnail, let original = URL(string: thumbnail),
                    original.scheme?.hasPrefix("http") == true
                else { continue }
                let id = video.id
                let url = cardSized(original)
                group.addTask {
                    var request = URLRequest(url: url)
                    request.cachePolicy = .returnCacheDataElseLoad
                    request.timeoutInterval = 4
                    do {
                        let (body, response) = try await client.data(for: request)
                        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                        guard (200..<300).contains(status), !body.isEmpty, body.count <= maximumBytes else {
                            log.error("poster rejected for \(id): status \(status), \(body.count) bytes")
                            return
                        }
                        insert(body, for: id)
                    } catch {
                        log.error("poster fetch failed for \(id): \(error)")
                    }
                }
            }
        }
    }

    /// Listings point at the largest poster (`maxresdefault`, often 100 KB+).
    /// A Siri card is small, so ask for YouTube's 320×180 `mqdefault` instead:
    /// it always exists and is a fraction of the size. Only the standard
    /// `/vi/<id>/<name>.jpg` shape is rewritten; anything else is used as is.
    static func cardSized(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let parts = components.path.split(separator: "/")
        guard parts.count == 3, parts[0] == "vi", parts[2].hasSuffix(".jpg") else { return url }
        components.path = "/vi/\(parts[1])/mqdefault.jpg"
        // Signed sizing parameters belong to the original variant; keep only
        // the proxy's upstream host.
        components.queryItems = components.queryItems?.filter { $0.name == "host" }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.url ?? url
    }
}
