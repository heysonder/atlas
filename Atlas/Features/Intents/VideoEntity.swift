import AppIntents
import CoreSpotlight
import Foundation
import PipedKit

/// A video exposed to Siri / App Intents. Carries just enough to play, download,
/// or describe a video without another network round-trip. Backs parameterized
/// intents and Shortcuts workflows that pass a video entity between actions.
struct VideoEntity: SpotlightPublished, Identifiable {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Video")
    static let defaultQuery = VideoEntityQuery()

    /// The YouTube video id, also used in Spotlight and entity resolution.
    let id: String
    @Property(title: "Title") var title: String
    /// The channel that uploaded the video.
    @Property(title: "Uploader") var uploader: String?
    /// When the person last watched it; set only for watch-history results.
    @Property(title: "Last Watched") var lastWatched: Date?
    /// Remote poster URL, when known (used for the display thumbnail).
    let thumbnail: String?
    /// Set when this id is a completed download, so intents can play it offline.
    let localFileName: String?
    /// Facts known when the video came from a listing; nil for a bare id.
    let details: Details?

    nonisolated struct Details: Sendable, Equatable {
        var durationSeconds: Int?
        var viewCount: Int?
        var uploadedAt: Date?
        var isShort = false
        var isLive = false
    }

    var displayRepresentation: DisplayRepresentation {
        // Siri and Spotlight don't load image URLs for entity cards, so give
        // them bytes: the prefetched poster for search results, or the poster
        // file saved alongside a download.
        let posterURL = thumbnail.flatMap(URL.init(string:))
        let image: DisplayRepresentation.Image? =
            if let data = VideoThumbnailCache.data(for: id) {
                .init(data: data)
            } else if let posterURL, posterURL.isFileURL, let data = try? Data(contentsOf: posterURL) {
                .init(data: data)
            } else {
                posterURL.map { .init(url: $0) }
            }
        return DisplayRepresentation(
            title: "\(title)", subtitle: uploader.map { "\($0)" },
            image: image ?? .init(systemName: "play.rectangle"))
    }

    static let spotlightDomain = "sh.cmf.atlas.videos"
    static func spotlightItemID(_ id: String) -> String { "video:\(id)" }

    func describe(in attributes: CSSearchableItemAttributeSet) {
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription =
            localFileName == nil
            ? uploader
            : [uploader, "Downloaded"].compactMap { $0 }.joined(separator: " · ")
        // Uploader is searchable via contentDescription but not a keyword, so
        // a creator-name search ranks their channel above their videos.
        attributes.keywords = localFileName == nil ? [] : ["download"]
        attributes.thumbnailURL = thumbnail.flatMap(URL.init(string:))
    }

    init(
        id: String, title: String, uploader: String?,
        thumbnail: String?, localFileName: String? = nil, details: Details? = nil,
        lastWatched: Date? = nil
    ) {
        self.id = id
        self.thumbnail = thumbnail
        self.localFileName = localFileName
        self.details = details
        // Wrapped properties can only be set once every stored `let` is.
        self.title = title
        self.uploader = uploader
        self.lastWatched = lastWatched
    }

    init(_ item: StreamItem) {
        self.init(
            id: item.videoID ?? item.url, title: item.displayTitle,
            uploader: item.uploaderName, thumbnail: item.thumbnail,
            details: Details(item))
    }

    init(_ entry: HistoryEntry) {
        self.init(
            id: entry.videoID, title: entry.title, uploader: entry.uploader,
            thumbnail: entry.thumbnailURL,
            details: Details(durationSeconds: entry.durationSeconds > 0 ? Int(entry.durationSeconds) : nil),
            lastWatched: entry.watchedAt)
    }

    init(_ download: DownloadedVideo) {
        self.init(
            id: download.videoID, title: download.title, uploader: download.uploader,
            thumbnail: download.thumbnailURL?.absoluteString, localFileName: download.fileName,
            details: Details(durationSeconds: download.durationSeconds > 0 ? download.durationSeconds : nil))
    }
}

extension VideoEntity {
    init(_ video: PlaylistVideo) {
        self.init(
            id: video.videoID, title: video.title, uploader: video.uploader,
            thumbnail: video.thumbnailURL,
            details: Details(durationSeconds: video.duration > 0 ? video.duration : nil))
    }
}

extension VideoEntity.Details {
    nonisolated init(_ item: StreamItem) {
        self.init(
            durationSeconds: item.duration.flatMap { $0 > 0 ? $0 : nil },
            viewCount: item.views.flatMap { $0 >= 0 ? $0 : nil },
            // Piped reports the upload time in milliseconds since 1970.
            uploadedAt: item.uploaded.flatMap { $0 > 0 ? Date(timeIntervalSince1970: Double($0) / 1_000) : nil },
            isShort: item.isShort == true,
            isLive: item.isLive)
    }
}

/// In-memory cache of videos recently surfaced in the UI, so an entity query can
/// resolve a known identifier back to a full `VideoEntity` without hitting the
/// network. Lists record their items here as they appear.
@MainActor
final class VisibleVideoRegistry {
    static let shared = VisibleVideoRegistry()

    private var byID: [String: VideoEntity] = [:]
    private var order: [String] = []
    private var byteCostByID: [String: Int] = [:]
    private var totalByteCost = 0
    private let cap: Int
    private let byteCap: Int

    static let maximumIDBytes = 256
    static let maximumTitleBytes = 4 * 1_024
    static let maximumUploaderBytes = 1 * 1_024
    static let maximumURLBytes = 4 * 1_024

    init(cap: Int = 250, byteCap: Int = 512 * 1_024) {
        self.cap = max(1, cap)
        self.byteCap = max(1, byteCap)
    }

    func record(_ items: [StreamItem]) {
        for item in items {
            guard let id = item.videoID else { continue }
            record(
                VideoEntity(
                    id: id, title: item.displayTitle,
                    uploader: item.uploaderName, thumbnail: item.thumbnail,
                    details: .init(item)))
        }
    }

    func record(_ entity: VideoEntity) {
        guard let bounded = Self.bounded(entity) else { return }
        let cost = Self.byteCost(of: bounded)
        guard cost <= byteCap else { return }

        if let previousCost = byteCostByID[bounded.id] {
            totalByteCost -= previousCost
        } else {
            order.append(bounded.id)
        }
        byID[bounded.id] = bounded
        byteCostByID[bounded.id] = cost
        totalByteCost += cost

        while order.count > cap || totalByteCost > byteCap {
            removeOldest()
        }
    }

    func entity(for id: String) -> VideoEntity? { byID[id] }

    private func removeOldest() {
        guard !order.isEmpty else { return }
        let id = order.removeFirst()
        byID.removeValue(forKey: id)
        totalByteCost -= byteCostByID.removeValue(forKey: id) ?? 0
    }

    private static func bounded(_ entity: VideoEntity) -> VideoEntity? {
        guard !entity.id.isEmpty,
            entity.id.utf8.count <= maximumIDBytes
        else { return nil }
        return VideoEntity(
            id: entity.id,
            title: entity.title.utf8Prefix(maximumTitleBytes),
            uploader: entity.uploader?.utf8Prefix(maximumUploaderBytes),
            thumbnail: boundedURL(entity.thumbnail),
            localFileName: boundedURL(entity.localFileName),
            details: entity.details, lastWatched: entity.lastWatched)
    }

    private static func boundedURL(_ value: String?) -> String? {
        guard let value, value.utf8.count <= maximumURLBytes else { return nil }
        return value
    }

    private static func byteCost(of entity: VideoEntity) -> Int {
        entity.id.utf8.count + entity.title.utf8.count
            + (entity.uploader?.utf8.count ?? 0)
            + (entity.thumbnail?.utf8.count ?? 0)
            + (entity.localFileName?.utf8.count ?? 0)
    }
}

extension String {
    fileprivate func utf8Prefix(_ maximumBytes: Int) -> String {
        guard utf8.count > maximumBytes else { return self }
        var end = startIndex
        var bytes = 0
        while end < endIndex {
            let next = index(after: end)
            let width = self[end..<next].utf8.count
            guard bytes + width <= maximumBytes else { break }
            bytes += width
            end = next
        }
        return String(self[..<end])
    }
}

/// Resolves `VideoEntity` ids from what's on screen and from downloads, and —
/// because it's an `EntityStringQuery` — lets Siri resolve a *described* video by
/// running a search. That's what makes "add a SwiftUI tutorial to Watch Later"
/// work: Siri fills the video parameter by searching, then hands it to the
/// add-to-playlist intent.
struct VideoEntityQuery: EntityStringQuery {
    @MainActor
    func entities(for identifiers: [VideoEntity.ID]) async throws -> [VideoEntity] {
        identifiers.compactMap { id in
            // Downloads win over listing rows so an offline copy is never lost.
            if let download = IntentDataStore.downloads(ids: [id]).first { return VideoEntity(download) }
            if let visible = VisibleVideoRegistry.shared.entity(for: id) { return visible }
            // Spotlight history rows resolve here after the app was relaunched.
            return IntentDataStore.history(ids: [id]).first.map(VideoEntity.init)
        }
    }

    @MainActor
    func entities(matching string: String) async throws -> [VideoEntity] {
        await IntentDataStore.searchVideos(string, limit: 10)
    }

    @MainActor
    func suggestedEntities() async throws -> [VideoEntity] {
        IntentDataStore.downloads(limit: 12).map(VideoEntity.init)
    }
}
