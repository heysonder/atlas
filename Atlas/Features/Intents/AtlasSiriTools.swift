import AppIntents

// Intents Siri can call as tools while handling a request (iOS 27.3+). The
// `@AppIntent(.tool)` macro only adds this conformance and cannot be applied
// to types that must still load on iOS 26, so the conformances are declared
// here behind availability instead. `AtlasSystemSearchIntent` is left out:
// schema intents must not also be tools.

@available(iOS 27.3, *) extension FindVideosIntent: ToolIntent {}
@available(iOS 27.3, *) extension PlayVideoIntent: ToolIntent {}
@available(iOS 27.3, *) extension DownloadVideoIntent: ToolIntent {}
@available(iOS 27.3, *) extension AddToPlaylistIntent: ToolIntent {}
@available(iOS 27.3, *) extension PlayLatestFromChannelIntent: ToolIntent {}
@available(iOS 27.3, *) extension OpenChannelIntent: ToolIntent {}
@available(iOS 27.3, *) extension ResumeWatchingIntent: ToolIntent {}
@available(iOS 27.3, *) extension ShowSearchResultsIntent: ToolIntent {}
@available(iOS 27.3, *) extension OpenDownloadsIntent: ToolIntent {}
@available(iOS 27.3, *) extension OpenForYouIntent: ToolIntent {}

// Library questions (AtlasLibraryIntents.swift).
@available(iOS 27.3, *) extension GetWatchHistoryIntent: ToolIntent {}
@available(iOS 27.3, *) extension GetNewSubscriptionVideosIntent: ToolIntent {}
@available(iOS 27.3, *) extension GetPlaylistVideosIntent: ToolIntent {}
@available(iOS 27.3, *) extension GetSubscribedChannelsIntent: ToolIntent {}
@available(iOS 27.3, *) extension GetDownloadedVideosIntent: ToolIntent {}
