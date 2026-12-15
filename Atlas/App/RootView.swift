import CoreSpotlight
import SwiftData
import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(DownloadManager.self) private var downloads
    @Environment(\.modelContext) private var modelContext
    @State private var keyboardVisible = false

    private var tabBarVisibility: Visibility {
        app.compactTabBarEnabled ? .hidden : .automatic
    }

    var body: some View {
        @Bindable var app = app
        TabView(selection: searchAwareSelection) {
            // With the compact bar on, the system bar is hidden on every tab
            // and `CompactTabBar` below draws the slim pill in its place.
            Tab(value: AppModel.TabSelection.feed) {
                FeedView()
                    .toolbarVisibility(tabBarVisibility, for: .tabBar)
            } label: {
                Label("Home", systemImage: "house.fill")
            }
            Tab(value: AppModel.TabSelection.profile) {
                ProfileView()
                    .toolbarVisibility(tabBarVisibility, for: .tabBar)
            } label: {
                Label("Library", systemImage: "square.stack.fill")
            }
            if app.compactTabBarEnabled {
                Tab(value: AppModel.TabSelection.search) {
                    SearchView()
                        .toolbarVisibility(.hidden, for: .tabBar)
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
            } else {
                Tab(value: AppModel.TabSelection.search, role: .search) {
                    SearchView()
                } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            // Gone while the keyboard is up, rather than riding above it.
            if app.compactTabBarEnabled, !keyboardVisible {
                CompactTabBar(selection: searchAwareSelection)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: keyboardVisible)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .background {
            // The default full-screen player handles playback unless the user
            // has switched to the embedded player in Settings.
            if app.playerStyle == .fullscreen {
                VideoPlayerPresenter(
                    request: $app.nowPlaying,
                    app: app,
                    downloads: downloads,
                    modelContext: modelContext
                )
                .frame(width: 0, height: 0)
            }
        }
        .fullScreenCover(item: embeddedRequest) { request in
            EmbeddedPlayerView(request: request, app: app, modelContext: modelContext)
                // A new video must get a fresh view and model: without the
                // id, SwiftUI keeps the cover's state across the item change,
                // so the old model was torn down and nothing started the new one.
                .id(request.videoID)
        }
        // Siri / App Intents routing. `.task` catches an action set during a cold
        // launch (before onChange is attached); onChange catches the warm case.
        .task { consumePendingIntent() }
        .onChange(of: app.pendingIntent) { _, _ in consumePendingIntent() }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            playFromSpotlight(activity)
        }
        // Handoff: advertise what's playing so another device can pick it up;
        // also accept activities handed to us (and the same ids from Spotlight).
        .userActivity(AtlasActivity.watch, isActive: app.nowPlaying != nil) { activity in
            guard let request = app.nowPlaying else { return }
            AtlasActivity.configureWatch(activity, request: request)
        }
        .onContinueUserActivity(AtlasActivity.watch) { activity in
            guard let videoID = activity.userInfo?[AtlasActivity.videoIDKey] as? String else { return }
            play(
                videoID: videoID,
                title: activity.userInfo?[AtlasActivity.titleKey] as? String ?? activity.title ?? "Video",
                uploader: activity.userInfo?[AtlasActivity.uploaderKey] as? String,
                thumbnail: activity.userInfo?[AtlasActivity.thumbnailKey] as? String)
        }
        .onContinueUserActivity(AtlasActivity.channel) { activity in
            guard let id = activity.userInfo?[AtlasActivity.channelIDKey] as? String else { return }
            app.pendingIntent = .openChannel(id)
        }
        // atlas:// links (Control Center widgets, and anything else external).
        .onOpenURL { url in
            if let action = AtlasURL.action(for: url) { app.pendingIntent = action }
        }
        .alert(
            "Local Library Temporarily Unavailable",
            isPresented: Binding {
                app.persistenceRecoveryMessage != nil
            } set: { isPresented in
                if !isPresented { app.persistenceRecoveryMessage = nil }
            }
        ) {
            Button("OK") { app.persistenceRecoveryMessage = nil }
        } message: {
            Text(app.persistenceRecoveryMessage ?? "")
        }
    }

    // MARK: Siri / Spotlight handling

    private func consumePendingIntent() {
        guard let action = app.pendingIntent else { return }
        app.pendingIntent = nil
        switch action {
        case .search(let query):
            app.selectedTab = .search
            app.pendingSearchQuery = query
        case .resumeWatching:
            playMostRecentWatch()
        case .forYou:
            app.selectedTab = .feed
        case .openDownloads:
            app.selectedTab = .profile
            app.libraryTarget = .downloads
        case .openChannel(let channelID):
            app.selectedTab = .profile
            app.libraryTarget = .channel(channelID)
        case .openPlaylists:
            app.selectedTab = .profile
            app.libraryTarget = .playlists
        }
    }

    /// Resume the most recent watch, preferring an offline copy when we have one.
    private func playMostRecentWatch() {
        var descriptor = FetchDescriptor<HistoryEntry>(
            sortBy: [SortDescriptor(\.watchedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        guard let entry = try? modelContext.fetch(descriptor).first else { return }
        play(
            videoID: entry.videoID, title: entry.title,
            uploader: entry.uploader, thumbnail: entry.thumbnailURL)
    }

    /// A tapped plain Spotlight row (devices without entity indexing) hands us
    /// the namespaced item id. Entity rows run their `OpenIntent` instead.
    private func playFromSpotlight(_ activity: NSUserActivity) {
        guard let itemID = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String
        else { return }
        let videoID: String
        switch SpotlightIndexer.target(fromItemID: itemID) {
        case .channel(let channelID):
            app.pendingIntent = .openChannel(channelID)
            return
        case .playlist:
            app.pendingIntent = .openPlaylists
            return
        case .video(let id):
            videoID = id
        }
        let entry = try? modelContext.fetch(
            FetchDescriptor<HistoryEntry>(
                predicate: #Predicate { $0.videoID == videoID })
        ).first
        play(
            videoID: videoID, title: entry?.title ?? "Video",
            uploader: entry?.uploader, thumbnail: entry?.thumbnailURL)
    }

    /// Plays a video by id, swapping in the downloaded file when present so the
    /// player skips stream resolution and works offline.
    private func play(videoID: String, title: String, uploader: String?, thumbnail: String?) {
        let download = try? modelContext.fetch(
            FetchDescriptor<DownloadedVideo>(
                predicate: #Predicate { $0.videoID == videoID })
        ).first
        if let download {
            app.playDownloaded(download)
        } else {
            app.nowPlaying = PlayRequest(
                videoID: videoID, title: title,
                uploader: uploader, thumbnail: thumbnail)
        }
    }

    /// Surfaces `nowPlaying` to the embedded player only when that style is
    /// selected, so exactly one player ever owns the current request.
    private var embeddedRequest: Binding<PlayRequest?> {
        Binding {
            app.playerStyle == .embedded ? app.nowPlaying : nil
        } set: { newValue in
            app.nowPlaying = newValue
        }
    }

    /// Wraps the tab selection so re-tapping the search tab while already on the
    /// search page bumps a token SearchView listens to (refocus the field).
    /// Note: on the iOS 26 search tab this fires for ordinary taps on the
    /// tab-bar search field too, so the handler must stay non-destructive.
    private var searchAwareSelection: Binding<AppModel.TabSelection> {
        Binding {
            app.selectedTab
        } set: { newValue in
            if newValue == .search && app.selectedTab == .search {
                app.searchRetapToken += 1
            }
            app.selectedTab = newValue
        }
    }
}
