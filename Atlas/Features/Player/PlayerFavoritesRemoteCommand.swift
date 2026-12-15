import Foundation
import MediaPlayer
import SwiftData

/// The two "save this" buttons Atlas offers on the system Now Playing
/// surfaces: bookmark saves to Favorites, like saves to Watch Later. The
/// system decides where they appear (CarPlay and Apple Watch show them; the
/// iPhone lock screen may not).
@MainActor
final class PlayerFavoritesRemoteCommand {
    static let shared = PlayerFavoritesRemoteCommand()

    private var target: Any?
    private var watchLaterTarget: Any?
    private var request: PlayRequest?
    private var modelContext: ModelContext?

    private init() {}

    func update(request: PlayRequest?, modelContext: ModelContext?) {
        installIfNeeded()
        self.request = request
        self.modelContext = modelContext
        syncCommandState()
    }

    private func installIfNeeded() {
        guard target == nil else { return }

        let command = MPRemoteCommandCenter.shared().bookmarkCommand
        command.isEnabled = true
        command.localizedTitle = "Save to Favorites"
        command.localizedShortTitle = "Favorite"
        target = command.addTarget { [weak self] event in
            guard let self else { return .commandFailed }
            return self.handle(event)
        }

        let watchLater = MPRemoteCommandCenter.shared().likeCommand
        watchLater.isEnabled = true
        watchLater.localizedTitle = "Add to Watch Later"
        watchLater.localizedShortTitle = "Watch Later"
        watchLaterTarget = watchLater.addTarget { [weak self] event in
            guard let self else { return .commandFailed }
            return self.handleWatchLater(event)
        }
    }

    private func handleWatchLater(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let request, let modelContext else {
            syncCommandState()
            return .noActionableNowPlayingItem
        }

        let isNegative = (event as? MPFeedbackCommandEvent)?.isNegative ?? false
        if isNegative {
            if let playlist = Self.watchLaterPlaylist(in: modelContext) {
                PlaylistStore.removeVideoID(request.videoID, from: playlist, in: modelContext, save: true)
            }
        } else {
            PlaylistStore.add(
                PlaylistVideoSnapshot(request: request),
                toPlaylistNamed: IntentDataStore.watchLaterName,
                in: modelContext,
                save: true)
        }
        syncCommandState()
        return .success
    }

    /// The existing "Watch Later" playlist (any capitalization), if there is one.
    private static func watchLaterPlaylist(in context: ModelContext) -> Playlist? {
        let playlists = (try? context.fetch(FetchDescriptor<Playlist>())) ?? []
        return playlists.first {
            $0.name.compare(IntentDataStore.watchLaterName, options: .caseInsensitive) == .orderedSame
        }
    }

    private func handle(_ event: MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
        guard let request, let modelContext else {
            syncCommandState()
            return .noActionableNowPlayingItem
        }

        let isNegative = (event as? MPFeedbackCommandEvent)?.isNegative ?? false
        if isNegative {
            PlaylistStore.removeFromFavorites(
                videoID: request.videoID,
                in: modelContext,
                save: true)
        } else {
            PlaylistStore.addToFavorites(
                PlaylistVideoSnapshot(request: request),
                in: modelContext,
                save: true)
        }
        syncCommandState()
        return .success
    }

    private func syncCommandState() {
        let command = MPRemoteCommandCenter.shared().bookmarkCommand
        let watchLater = MPRemoteCommandCenter.shared().likeCommand
        guard let request, let modelContext else {
            command.isEnabled = false
            command.isActive = false
            watchLater.isEnabled = false
            watchLater.isActive = false
            return
        }

        command.isEnabled = true
        command.isActive = PlaylistStore.isFavorite(videoID: request.videoID, in: modelContext)
        watchLater.isEnabled = true
        watchLater.isActive =
            Self.watchLaterPlaylist(in: modelContext)
            .map { PlaylistStore.containsVideoID(request.videoID, in: $0) } ?? false
    }
}
