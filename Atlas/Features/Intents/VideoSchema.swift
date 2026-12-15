import AppIntents
import Foundation
import MediaIntents

// Atlas's adoption of the system Video schema domain (iOS 27.3+), which lets
// Siri route "play …" requests to Atlas the way it does to the TV app. The
// playback use-case group has two halves that must ship together:
// `PlaySchemaVideoIntent` and `SchemaVideoSearchQuery`.
//
// These types mirror `VideoEntity` in the shape the schema dictates; they are
// separate because schema macros need iOS 27.3 and `VideoEntity` must keep
// loading on iOS 26.

@available(iOS 27.3, *)
@AppEnum(schema: .video.videoContentType)
enum SchemaVideoContentType: String {
    case shortForm
    case longForm
    case live

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .shortForm: "Short Form",
        .longForm: "Long Form",
        .live: "Live",
    ]
}

@available(iOS 27.3, *)
@AppEnum(schema: .video.imageType)
enum SchemaVideoImageType: String {
    case standardPoster
    case widePoster
    case hero
    case headshot
    case logo

    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .standardPoster: "Standard Poster",
        .widePoster: "Wide Poster",
        .hero: "Hero",
        .headshot: "Headshot",
        .logo: "Logo",
    ]
}

/// A video thumbnail. The id is the image URL, so the entity can be rebuilt
/// from its identifier alone.
@available(iOS 27.3, *)
@AppEntity(schema: .video.image)
struct SchemaVideoImage {
    static let defaultQuery = SchemaVideoImageQuery()

    let id: String

    var url: URL
    var type: SchemaVideoImageType
    var width: Int?
    var height: Int?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "Thumbnail", image: .init(url: url))
    }

    init?(thumbnail: String?) {
        guard let thumbnail, let url = URL(string: thumbnail), url.scheme?.hasPrefix("http") == true
        else { return nil }
        self.id = thumbnail
        self.url = url
        self.type = .widePoster
    }

    struct SchemaVideoImageQuery: EntityQuery {
        func entities(for identifiers: [SchemaVideoImage.ID]) async throws -> [SchemaVideoImage] {
            identifiers.compactMap { SchemaVideoImage(thumbnail: $0) }
        }
    }
}

/// The uploader of a video. Atlas only carries the uploader's name alongside a
/// video, so the name doubles as the identifier.
@available(iOS 27.3, *)
@AppEntity(schema: .video.contentCreator)
struct SchemaVideoCreator {
    static let defaultQuery = SchemaVideoCreatorQuery()

    let id: String

    var name: String
    var channelName: String?
    var images: [SchemaVideoImage]

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", image: .init(systemName: "person.crop.circle"))
    }

    init(name: String) {
        self.id = name
        self.name = name
        self.channelName = name
        self.images = []
    }

    struct SchemaVideoCreatorQuery: EntityQuery {
        func entities(for identifiers: [SchemaVideoCreator.ID]) async throws -> [SchemaVideoCreator] {
            identifiers.map(SchemaVideoCreator.init(name:))
        }
    }
}

/// A video in the schema's "freeform video" shape (creator-uploaded content,
/// as opposed to movies or TV episodes).
@available(iOS 27.3, *)
@AppEntity(schema: .video.freeformVideo)
struct SchemaVideo {
    static let defaultQuery = SchemaVideoQuery()

    /// The YouTube video id, shared with `VideoEntity`.
    let id: String

    var title: String
    var creator: SchemaVideoCreator?
    var images: [SchemaVideoImage]
    var url: URL?
    var collaborators: [SchemaVideoCreator]
    var tags: [String]
    var description: String?
    var contentType: SchemaVideoContentType
    var viewCount: Int?
    var releaseDate: Date?
    var duration: Duration?
    var isExplicitContent: Bool

    /// Kept so playback can use the offline file and the original poster.
    let source: VideoEntity

    var displayRepresentation: DisplayRepresentation { source.displayRepresentation }

    init(_ video: VideoEntity) {
        self.id = video.id
        self.source = video
        self.title = video.title
        self.creator = video.uploader.map(SchemaVideoCreator.init(name:))
        self.images = SchemaVideoImage(thumbnail: video.thumbnail).map { [$0] } ?? []
        self.url = URL(string: "https://www.youtube.com/watch?v=\(video.id)")
        self.collaborators = []
        self.tags = []
        let details = video.details
        self.contentType = details?.isLive == true ? .live : details?.isShort == true ? .shortForm : .longForm
        self.viewCount = details?.viewCount
        self.releaseDate = details?.uploadedAt
        self.duration = details?.durationSeconds.map { .seconds($0) }
        // Piped listings carry no age-restriction flag.
        self.isExplicitContent = false
    }

    /// A string query, so Siri can also resolve a described video by search.
    struct SchemaVideoQuery: EntityStringQuery {
        func entities(for identifiers: [SchemaVideo.ID]) async throws -> [SchemaVideo] {
            try await VideoEntityQuery().entities(for: identifiers).map(SchemaVideo.init)
        }

        func entities(matching string: String) async throws -> [SchemaVideo] {
            await IntentDataStore.searchVideos(string, limit: 8).map(SchemaVideo.init)
        }
    }
}

/// What the play intent accepts. Atlas only has freeform videos; the schema's
/// movie and TV cases are left out.
@available(iOS 27.3, *)
@UnionValue
enum SchemaVideoContent {
    case freeformVideo(SchemaVideo)
}

/// Finds videos for a Siri playback request: a spoken description becomes an
/// Atlas search, and shared links resolve to the videos they point at.
@available(iOS 27.3, *)
struct SchemaVideoSearchQuery: IntentValueQuery {
    func values(for input: VideoSearch) async throws -> [SchemaVideoContent] {
        let videos: [VideoEntity]
        switch input.criteria {
        case .searchQuery(let query):
            videos = await IntentDataStore.searchVideos(query, limit: 8)
        case .urls(let urls):
            let ids = urls.compactMap(Self.videoID(from:))
            let known = try await VideoEntityQuery().entities(for: ids)
            let knownIDs = Set(known.map(\.id))
            // A link Atlas has never seen is still playable by id alone.
            videos =
                known
                + ids.filter { !knownIDs.contains($0) }
                .map { VideoEntity(id: $0, title: "Video", uploader: nil, thumbnail: nil) }
        case .unspecified:
            videos = []
        @unknown default:
            videos = []
        }
        return videos.map { .freeformVideo(SchemaVideo($0)) }
    }

    /// Extracts the id from `youtube.com/watch?v=`, `youtu.be/`, `/shorts/`,
    /// `/embed/`, and `/live/` links.
    static func videoID(from url: URL) -> String? {
        guard let host = url.host()?.lowercased() else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }
        if host == "youtu.be" || host.hasSuffix(".youtu.be") { return path.first }
        guard host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        if let v = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty
        {
            return v
        }
        if path.count >= 2, ["shorts", "embed", "live"].contains(path[0]) { return path[1] }
        return nil
    }
}

/// "Play …" routed through the system Video schema. Prefers the offline file,
/// like `PlayVideoIntent`.
@available(iOS 27.3, *)
@AppIntent(schema: .video.playContent)
struct PlaySchemaVideoIntent {
    static let openAppWhenRun = true

    var content: SchemaVideoContent

    @Dependency var app: AppModel

    func perform() async throws -> some IntentResult {
        guard case .freeformVideo(let video) = content else { return .result() }
        let target = video.source
        let localURL = target.localFileName
            .flatMap { DownloadStore.fileURL($0, expected: [.media]) }
            .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
        let request = PlayRequest(
            videoID: target.id, title: target.title, uploader: target.uploader,
            thumbnail: target.thumbnail, localURL: localURL)
        await MainActor.run { app.nowPlaying = request }
        return .result()
    }
}

// MARK: - Watchlist

/// What the watchlist intents accept (freeform videos only, as above).
@available(iOS 27.3, *)
@UnionValue
enum SchemaWatchListContent {
    case freeformVideo(SchemaVideo)
}

/// "Add this to my watchlist." Atlas has no separate watchlist, so the system
/// one maps to the "Watch Later" playlist, created on first use.
@available(iOS 27.3, *)
@AppIntent(schema: .video.addToWatchList)
struct AddToSchemaWatchListIntent {
    var content: SchemaWatchListContent

    func perform() async throws -> some IntentResult {
        guard case .freeformVideo(let video) = content else { return .result() }
        let source = video.source
        await MainActor.run {
            _ = IntentDataStore.addVideo(source, to: IntentDataStore.watchLaterEntity())
        }
        return .result()
    }
}

/// "Remove this from my watchlist."
@available(iOS 27.3, *)
@AppIntent(schema: .video.removeFromWatchList)
struct RemoveFromSchemaWatchListIntent {
    var content: SchemaWatchListContent

    func perform() async throws -> some IntentResult {
        guard case .freeformVideo(let video) = content else { return .result() }
        let videoID = video.id
        await MainActor.run {
            let watchLater = IntentDataStore.watchLaterEntity()
            guard !watchLater.isNew else { return }
            _ = IntentDataStore.removeVideo(id: videoID, from: watchLater)
        }
        return .result()
    }
}
