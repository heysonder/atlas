import PipedKit
import SwiftUI

/// A YouTube video linked from a description: thumbnail, title, and channel,
/// fetched from the selected Piped instance. Tapping it plays the video in
/// Atlas.
struct DescriptionVideoCard: View {
    let videoID: String
    /// The link's text in the description, usually the video's title; shown
    /// until (or instead of) the fetched one.
    let linkTitle: String?
    let client: PipedClient
    let onPlay: (PlayRequest) -> Void

    @State private var metadata: DescriptionVideoMetadata?
    @State private var didLoad = false

    private static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        Button {
            onPlay(
                PlayRequest(
                    videoID: videoID,
                    title: metadata?.title ?? linkTitle ?? "YouTube video",
                    uploader: metadata?.uploader,
                    thumbnail: metadata?.thumbnail))
        } label: {
            HStack(spacing: 12) {
                LibraryVideoThumbnail(
                    url: metadata?.thumbnail,
                    durationSeconds: metadata?.duration,
                    networkScope: .selectedInstance
                )
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    // The longest line that fits; the channel name is what
                    // gives way, never the whole line.
                    ViewThatFits(in: .horizontal) {
                        ForEach(subtitles, id: \.self) { subtitle in
                            Text(subtitle).lineLimit(1)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.tertiary, in: Self.shape)
            .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(subtitles.first ?? "YouTube")")
        .accessibilityHint("Plays in Atlas")
        .task(id: videoID) {
            metadata = await DescriptionVideoMetadata.load(videoID: videoID, client: client)
            didLoad = true
        }
    }

    private var title: String {
        metadata?.title ?? linkTitle ?? "YouTube video"
    }

    /// Fullest first: "YouTube · Channel · 6 years ago", then without the
    /// age, then the channel alone.
    private var subtitles: [String] {
        guard let uploader = metadata?.uploader, !uploader.isEmpty else { return ["YouTube"] }
        let age = Format.relativeTime(metadata?.uploadedMillis)
        var lines = [Format.metaLine("YouTube", uploader, age), Format.metaLine("YouTube", uploader), uploader]
        if age == nil { lines.removeFirst() }
        return lines
    }
}

/// What a card shows about its video.
nonisolated struct DescriptionVideoMetadata: Sendable {
    let title: String?
    let uploader: String?
    let uploadedMillis: Int64?
    let thumbnail: String?
    let duration: Int?

    static func load(videoID: String, client: PipedClient) async -> DescriptionVideoMetadata? {
        await store.metadata(videoID: videoID, client: client)
    }

    private static let store = Store()

    /// `/streams` is slow on self-hosted instances, so lookups run one at a
    /// time and their results are kept for the session.
    private actor Store {
        private var cache: [String: DescriptionVideoMetadata] = [:]
        private var order: [String] = []
        private var inFlight: [String: Task<DescriptionVideoMetadata?, Never>] = [:]
        private var queueTail: Task<Void, Never>?
        private let cacheLimit = 100

        func metadata(videoID: String, client: PipedClient) async -> DescriptionVideoMetadata? {
            let key = "\(client.baseURL.absoluteString)|\(videoID)"
            if let cached = cache[key] { return cached }
            if let task = inFlight[key] { return await task.value }

            let previous = queueTail
            let task = Task<DescriptionVideoMetadata?, Never> {
                await previous?.value
                guard let detail = try? await client.streams(videoID: videoID) else { return nil }
                return DescriptionVideoMetadata(
                    title: detail.title,
                    uploader: detail.uploader,
                    uploadedMillis: detail.uploaded,
                    thumbnail: detail.thumbnailURL,
                    duration: detail.duration)
            }
            inFlight[key] = task
            queueTail = Task { _ = await task.value }
            let value = await task.value
            inFlight[key] = nil
            if let value {
                cache[key] = value
                order.append(key)
                if order.count > cacheLimit { cache[order.removeFirst()] = nil }
            }
            return value
        }
    }
}
