import Foundation
import PipedKit
import SwiftData

/// A deferred action requested by Siri or an App Shortcut. The intent sets one of
/// these on `AppModel`; `RootView` consumes it once the UI is alive and clears it.
/// Kept as a plain value type so it can be created off the main actor in an intent
/// and handed to the main-actor model.
enum AtlasIntentAction: Equatable, Sendable {
    case search(String)
    case resumeWatching
    case forYou
    case openDownloads
    case openChannel(String)
    case openPlaylists
}

/// A Library sub-screen to deep-link into. `ProfileView` owns its own navigation
/// stack, so it watches `AppModel.libraryTarget` and pushes the matching route.
enum LibraryTarget: Equatable, Sendable {
    case downloads
    case history
    case playlists
    /// A channel detail page, pushed on top of the Channels list.
    case channel(String)
    /// Settings → Instance, used by `MissingInstanceView`'s "Open settings".
    case instanceSettings
}

/// Main-actor access to the app's SwiftData store from App Intents / Spotlight,
/// which run outside the SwiftUI environment and so can't use `@Environment`.
/// Set once at launch in `AtlasApp.init`.
@MainActor
enum IntentDataStore {
    /// Set by the app at launch. When an intent runs *headless* (Siri/Shortcuts
    /// without opening the app), this is nil — so `container` and `client` below
    /// fall back to building their own against the same store / saved instance.
    static var injectedContainer: ModelContainer?
    static var app: AppModel?

    /// The app's container if it launched, else a private one over the same store
    /// so playlists/downloads/history are reachable from a background intent.
    static var container: ModelContainer? {
        if let injectedContainer { return injectedContainer }
        injectedContainer = try? AtlasContainerFactory.make()
        return injectedContainer
    }

    /// A Piped client for network search that works without the app process:
    /// reads the selected instance straight from defaults (mirrors `AppModel`).
    /// Nil means the user has not opted into online Piped calls.
    static var client: PipedClient? {
        if let app { return try? app.client }
        let instanceURL = InstanceStore.live.load()
        return PipedClient(instanceString: instanceURL)
    }

    private static var context: ModelContext? { container?.mainContext }

    /// Completed downloads, newest first. Pass `ids` to fetch a specific subset.
    static func downloads(ids: [String]? = nil, limit: Int? = nil) -> [DownloadedVideo] {
        guard let context else { return [] }
        var descriptor = FetchDescriptor<DownloadedVideo>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        if let ids {
            let set = Set(ids)
            descriptor.predicate = #Predicate { set.contains($0.videoID) }
        }
        if let limit { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The watch-history rows we surface to Spotlight — most recent first.
    static func recentHistory(limit: Int = 150) -> [HistoryEntry] {
        guard let context else { return [] }
        var descriptor = FetchDescriptor<HistoryEntry>(
            sortBy: [SortDescriptor(\.watchedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Specific history rows by video id (Spotlight tap → entity resolution).
    static func history(ids: [String]) -> [HistoryEntry] {
        guard let context else { return [] }
        let set = Set(ids)
        let descriptor = FetchDescriptor<HistoryEntry>(
            predicate: #Predicate { set.contains($0.videoID) })
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The single most recent watch — what "Resume watching" plays.
    static func mostRecentWatch() -> HistoryEntry? {
        recentHistory(limit: 1).first
    }

    // MARK: Network search (for Siri entity resolution + the Find Videos intent)

    /// Runs a YouTube search through the selected instance and returns matching
    /// videos as entities. Results are also recorded in the on-screen registry so
    /// a later `entities(for:)` can resolve them by id (e.g. when chained into
    /// "add to playlist").
    static func searchVideos(_ query: String, limit: Int = 10) async -> [VideoEntity] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let client else { return [] }
        let videos = ((try? await client.search(trimmed, filter: "videos")) ?? [])
            .filter(\.isVideo)
            .prefix(limit)
        let items = Array(videos)
        VisibleVideoRegistry.shared.record(items)
        let entities = items.map(VideoEntity.init)
        // Siri shows these as cards; fetch the posters so the cards have them.
        await VideoThumbnailCache.prefetch(entities)
        return entities
    }

    // MARK: Library lookups (Siri "what did I watch / what's new" questions)

    /// Watch history, newest first, optionally limited to a time window.
    static func watchHistory(since: Date?, until: Date?, limit: Int) -> [HistoryEntry] {
        guard let context else { return [] }
        let lower = since ?? .distantPast
        let upper = until ?? .distantFuture
        var descriptor = FetchDescriptor<HistoryEntry>(
            predicate: #Predicate { $0.watchedAt >= lower && $0.watchedAt <= upper },
            sortBy: [SortDescriptor(\.watchedAt, order: .reverse)])
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The videos in a playlist, in the playlist's own order.
    static func videos(in entity: PlaylistEntity) -> [VideoEntity] {
        guard let id = UUID(uuidString: entity.id), let playlist = playlist(id: id) else { return [] }
        let entities = playlist.orderedVideos.map(VideoEntity.init)
        // Record them so a chained action can resolve these ids later.
        for entity in entities { VisibleVideoRegistry.shared.record(entity) }
        return entities
    }

    private static var subscriptionFeedCache: (loadedAt: Date, videos: [VideoEntity])?

    /// The newest uploads across subscribed channels, newest first. This is the
    /// same per-channel merge the Home feed runs (one request per channel), so
    /// the result is reused for a few minutes instead of refetched per question.
    static func newSubscriptionVideos(limit: Int) async -> [VideoEntity] {
        if let cache = subscriptionFeedCache, cache.loadedAt.timeIntervalSinceNow > -300 {
            return Array(cache.videos.prefix(limit))
        }
        guard let client else { return [] }
        let channelIDs = subscribedChannels().map(\.channelID)
        guard !channelIDs.isEmpty else { return [] }
        let loader = SubscriptionFeedLoader(client: client, channelIDs: channelIDs)
        await loader.loadInitial()
        let items = loader.items.filter(\.isVideo)
        VisibleVideoRegistry.shared.record(items)
        let videos = items.map(VideoEntity.init)
        if !videos.isEmpty { subscriptionFeedCache = (Date(), videos) }
        return Array(videos.prefix(limit))
    }

    // MARK: Channels

    /// Subscribed channels, alphabetical (matches the Channels list).
    static func subscribedChannels() -> [SubscribedChannel] {
        guard let context else { return [] }
        let descriptor = FetchDescriptor<SubscribedChannel>(sortBy: [SortDescriptor(\.name)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Newest regular upload from a channel (skips shorts/live), for
    /// "play the latest from <channel>".
    static func latestVideo(fromChannel channelID: String) async -> VideoEntity? {
        guard let client else { return nil }
        guard let channel = try? await client.channel(id: channelID) else { return nil }
        let items = (channel.relatedStreams ?? []).filter(\.isVideo)
        VisibleVideoRegistry.shared.record(items)
        return items.first.map(VideoEntity.init)
    }

    // MARK: Playlists

    /// All playlists, oldest first (matches the Library ordering).
    static func playlists() -> [Playlist] {
        guard let context else { return [] }
        let descriptor = FetchDescriptor<Playlist>(sortBy: [SortDescriptor(\.createdAt)])
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The playlist the system watchlist maps to: an existing "Watch Later"
    /// (any capitalization), or a placeholder that creates it on first add.
    static let watchLaterName = "Watch Later"

    static func watchLaterEntity() -> PlaylistEntity {
        playlists()
            .first { $0.name.compare(watchLaterName, options: .caseInsensitive) == .orderedSame }
            .map(PlaylistEntity.init) ?? .toCreate(named: watchLaterName)
    }

    /// Removes a video from a playlist. False when either doesn't exist.
    static func removeVideo(id videoID: String, from entity: PlaylistEntity) -> Bool {
        guard let context, let id = UUID(uuidString: entity.id), let playlist = playlist(id: id)
        else { return false }
        return PlaylistStore.removeVideoID(videoID, from: playlist, in: context, save: true) == .removed
    }

    private static func playlist(id: UUID) -> Playlist? {
        guard let context else { return nil }
        return PlaylistStore.playlist(id: id, in: context)
    }

    /// Adds a video to a playlist, de-duped by video id (mirrors the context
    /// menu's add). Returns `.added`, `.duplicate`, or `.missing` so the intent
    /// can speak the right reply.
    enum AddResult { case added, duplicate, missing }

    /// Adds to an existing playlist, or creates one first when the entity is a
    /// "to-create" placeholder (so "add this to Watch Later" works even if no
    /// such playlist exists yet).
    static func addVideo(_ video: VideoEntity, to entity: PlaylistEntity) -> AddResult {
        guard let context else { return .missing }
        let snapshot = PlaylistVideoSnapshot(video: video)
        let result: PlaylistStore.AddResult
        if entity.isNew {
            result = PlaylistStore.add(
                snapshot,
                toPlaylistNamed: entity.name,
                in: context,
                save: true)
        } else if let id = UUID(uuidString: entity.id), let existing = self.playlist(id: id) {
            result = PlaylistStore.add(snapshot, to: existing, in: context, save: true)
        } else {
            return .missing
        }

        switch result {
        case .added:
            return .added
        case .duplicate:
            return .duplicate
        case .missing:
            return .missing
        }
    }
}
