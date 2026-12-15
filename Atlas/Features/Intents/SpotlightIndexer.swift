import AppIntents
import CoreSpotlight
import Foundation
import os

/// An entity Atlas publishes to Spotlight. Conformers describe their row once;
/// that description feeds both the entity donation (`attributeSet`) and the
/// plain row used where entity donation is unavailable (`classicItem`).
nonisolated protocol SpotlightPublished: IndexedEntity where ID == String {
    /// Domain of this type's plain rows, so they can be purged as a group.
    static var spotlightDomain: String { get }
    /// Namespaced id of a plain row; decoded by `SpotlightIndexer.target`.
    static func spotlightItemID(_ id: String) -> String
    func describe(in attributes: CSSearchableItemAttributeSet)
}

nonisolated extension SpotlightPublished {
    var attributeSet: CSSearchableItemAttributeSet {
        // Must start from `defaultAttributeSet`, which carries the entity link.
        let attributes = defaultAttributeSet
        describe(in: attributes)
        return attributes
    }

    var classicItem: CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .content)
        describe(in: attributes)
        return CSSearchableItem(
            uniqueIdentifier: Self.spotlightItemID(id),
            domainIdentifier: Self.spotlightDomain,
            attributeSet: attributes)
    }
}

/// Publishes subscribed channels, downloads, watch history, and playlists to
/// Spotlight as indexed App Entities, which puts them in the semantic index
/// Siri draws on. Tapping a result runs the entity's `OpenIntent`.
///
/// Entity donation throws where the semantic store is unavailable; those
/// devices get plain `CSSearchableItem` rows instead, whose taps reach
/// `RootView` as an `NSUserActivity` decoded by `target(fromItemID:)`.
@MainActor
enum SpotlightIndexer {
    nonisolated private static let log = Logger(subsystem: "sh.cmf.atlas", category: "spotlight")

    nonisolated private static var index: CSSearchableIndex { CSSearchableIndex(name: "Atlas") }

    /// Domains written to the default index by builds that predate entity
    /// indexing; purged once per launch by `reindexAll`.
    private static let legacyDomains = [
        "com.chasemarshall.atlas.downloads",
        "com.chasemarshall.atlas.history",
        "sh.cmf.atlas.downloads",
        "sh.cmf.atlas.history",
        "sh.cmf.atlas.channels",
        "sh.cmf.atlas.playlists",
    ]

    enum Target: Equatable {
        case video(String)
        case channel(String)
        case playlist(String)
    }

    /// Decodes a tapped plain-row id. Un-namespaced ids are treated as video
    /// ids (older indexes).
    static func target(fromItemID id: String) -> Target {
        if id.hasPrefix("channel:") { return .channel(String(id.dropFirst("channel:".count))) }
        if id.hasPrefix("playlist:") { return .playlist(String(id.dropFirst("playlist:".count))) }
        if id.hasPrefix("video:") { return .video(String(id.dropFirst("video:".count))) }
        return .video(id)
    }

    // MARK: Publishing

    nonisolated private static func publish<Entity: SpotlightPublished>(_ entities: [Entity]) async {
        guard !entities.isEmpty else { return }
        do {
            try await index.indexAppEntities(entities)
            log.info("indexed \(entities.count) \(Entity.self) entities")
        } catch {
            log.error("entity indexing unavailable for \(Entity.self), using plain rows: \(error)")
            do {
                try await index.indexSearchableItems(entities.map(\.classicItem))
            } catch {
                log.error("plain indexing failed for \(Entity.self): \(error)")
            }
        }
    }

    /// Removes both forms of the given rows; either may be absent.
    nonisolated private static func unpublish<Entity: SpotlightPublished>(_ ids: [String], ofType type: Entity.Type)
        async
    {
        try? await index.deleteAppEntities(identifiedBy: ids, ofType: type)
        try? await index.deleteSearchableItems(withIdentifiers: ids.map(type.spotlightItemID))
    }

    /// Makes `entities` the complete set of rows for their type, so entries
    /// removed while Atlas was not running cannot linger in Spotlight.
    nonisolated private static func replaceAll<Entity: SpotlightPublished>(with entities: [Entity]) async {
        try? await index.deleteAppEntities(ofType: Entity.self)
        try? await index.deleteSearchableItems(withDomainIdentifiers: [Entity.spotlightDomain])
        await publish(entities)
    }

    // MARK: Incremental updates

    static func index(download: DownloadedVideo) {
        let entity = VideoEntity(download)
        Task { await publish([entity]) }
    }

    static func remove(videoID: String) {
        Task { await unpublish([videoID], ofType: VideoEntity.self) }
    }

    // MARK: Channels

    /// Publishes one subscription, fetching its avatar to disk first so the
    /// result row shows the creator's picture.
    static func index(channelID: String, name: String, avatarURL: String?) {
        Task {
            await ChannelAvatarFileCache.store(channelID: channelID, avatarURL: avatarURL)
            await publish([ChannelEntity(id: channelID, name: name, avatarURL: avatarURL)])
        }
    }

    static func remove(channelID: String) {
        ChannelAvatarFileCache.remove(channelID: channelID)
        Task { await unpublish([channelID], ofType: ChannelEntity.self) }
    }

    /// Re-publishes every subscription. Rows are indexed right away (searchable
    /// by name even before avatars arrive), then avatars are fetched a few at a
    /// time and those rows re-indexed with images.
    private static func reindexChannels() async {
        let snapshot = IntentDataStore.subscribedChannels()
            .map { ChannelEntity(id: $0.channelID, name: $0.name, avatarURL: $0.avatarURL) }
        log.info("reindexChannels: \(snapshot.count) subscriptions")
        await replaceAll(with: snapshot)
        ChannelAvatarFileCache.prune(keeping: Set(snapshot.map(\.id)))
        let missing = snapshot.filter { ChannelAvatarFileCache.existingFile(for: $0.id) == nil }
        guard !missing.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            var pending = missing.makeIterator()
            for _ in 0..<3 {
                if let e = pending.next() {
                    group.addTask { await ChannelAvatarFileCache.store(channelID: e.id, avatarURL: e.avatarURL) }
                }
            }
            while await group.next() != nil {
                if let e = pending.next() {
                    group.addTask { await ChannelAvatarFileCache.store(channelID: e.id, avatarURL: e.avatarURL) }
                }
            }
        }
        guard !Task.isCancelled else { return }
        let fetched = missing.filter { ChannelAvatarFileCache.existingFile(for: $0.id) != nil }
        log.info("fetched \(fetched.count)/\(missing.count) avatars")
        await publish(fetched)
    }

    // MARK: Full reindex (launch)

    /// Rebuilds every row from the current store.
    static func reindexAll() {
        let downloads = IntentDataStore.downloads()
        let downloadedIDs = Set(downloads.map(\.videoID))
        // History rows for videos we've also downloaded are already covered by
        // the download entity (which plays offline) — don't index them twice.
        let videos =
            downloads.map(VideoEntity.init)
            + IntentDataStore.recentHistory()
            .filter { !downloadedIDs.contains($0.videoID) }
            .map(VideoEntity.init)
        let playlists = IntentDataStore.playlists().map(PlaylistEntity.init)
        Task {
            try? await CSSearchableIndex.default()
                .deleteSearchableItems(withDomainIdentifiers: legacyDomains)
            await replaceAll(with: videos)
            await replaceAll(with: playlists)
            // Last: avatar downloads can take a while.
            await reindexChannels()
        }
    }
}
