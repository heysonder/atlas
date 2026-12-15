import AppIntents
import Foundation

// Read-only questions about the person's library. These exist for Siri: they
// return entities it can describe or pass to another action ("what was I
// watching yesterday?" → "play the second one").

/// "What have I watched recently?" / "What was I watching yesterday?"
struct GetWatchHistoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Watch History"
    static let description = IntentDescription(
        "Returns videos the person has watched in Atlas, most recent first. Use it to answer what they watched recently or in a given period, or to find a video they want to rewatch."
    )

    @Parameter(
        title: "Since",
        description: "Only include videos watched at or after this date and time. Leave empty for no lower bound.")
    var since: Date?

    @Parameter(
        title: "Until",
        description: "Only include videos watched at or before this date and time. Leave empty for no upper bound.")
    var until: Date?

    @Parameter(
        title: "Limit",
        description: "The most videos to return, from 1 to 50.",
        default: 10, inclusiveRange: (1, 50))
    var limit: Int

    func perform() async throws -> some IntentResult & ReturnsValue<[VideoEntity]> {
        let since = self.since
        let until = self.until
        let limit = self.limit
        let videos = await MainActor.run {
            IntentDataStore.watchHistory(since: since, until: until, limit: limit).map(VideoEntity.init)
        }
        return .result(value: videos)
    }
}

/// "What's new from my subscriptions?"
struct GetNewSubscriptionVideosIntent: AppIntent {
    static let title: LocalizedStringResource = "Get New Subscription Videos"
    static let description = IntentDescription(
        "Returns the newest uploads from the channels the person is subscribed to in Atlas, newest first. Use it to answer what's new or to pick something recent to watch."
    )

    @Parameter(
        title: "Limit",
        description: "The most videos to return, from 1 to 30.",
        default: 10, inclusiveRange: (1, 30))
    var limit: Int

    func perform() async throws -> some IntentResult & ReturnsValue<[VideoEntity]> {
        .result(value: await IntentDataStore.newSubscriptionVideos(limit: limit))
    }
}

/// "What's in my Watch Later?"
struct GetPlaylistVideosIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Playlist Videos"
    static let description = IntentDescription(
        "Returns the videos saved in one of the person's Atlas playlists, in playlist order. Use it to answer what a playlist contains or to pick a video from it."
    )

    @Parameter(
        title: "Playlist",
        description: "The playlist to list, matched by name, such as \"Watch Later\".")
    var playlist: PlaylistEntity

    func perform() async throws -> some IntentResult & ReturnsValue<[VideoEntity]> {
        let playlist = self.playlist
        return .result(value: await MainActor.run { IntentDataStore.videos(in: playlist) })
    }
}

/// "Which channels do I follow?"
struct GetSubscribedChannelsIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Subscribed Channels"
    static let description = IntentDescription(
        "Returns every channel the person is subscribed to in Atlas, in alphabetical order. Use it to answer which creators they follow."
    )

    func perform() async throws -> some IntentResult & ReturnsValue<[ChannelEntity]> {
        .result(value: await MainActor.run { IntentDataStore.subscribedChannels().map(ChannelEntity.init) })
    }
}

/// "What do I have downloaded?"
struct GetDownloadedVideosIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Downloaded Videos"
    static let description = IntentDescription(
        "Returns the videos saved for offline viewing in Atlas, most recently downloaded first. Use it to answer what is available without a connection."
    )

    func perform() async throws -> some IntentResult & ReturnsValue<[VideoEntity]> {
        .result(value: await MainActor.run { IntentDataStore.downloads().map(VideoEntity.init) })
    }
}
