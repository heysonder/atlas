import PipedKit
import SwiftUI

/// The description pane's content: the title, the video's numbers, the
/// description itself, and the chapter list.
struct EmbeddedDescriptionPaneContent: View {
    let title: String
    let detail: VideoDetail
    let description: String
    let client: PipedClient
    let thumbnail: String?
    let onTimestampTap: (Int) -> Void
    let onPlayVideo: (PlayRequest) -> Void

    @State private var content: DescriptionContent?

    private var chapters: [VideoChapter] {
        (detail.chapters ?? []).filter { $0.start >= 0 }.sorted { $0.start < $1.start }
    }

    private var stats: [EmbeddedDescriptionStat] {
        var stats: [EmbeddedDescriptionStat] = []
        if let likes = detail.likes, likes >= 0, let value = Format.compact(likes) {
            stats.append(EmbeddedDescriptionStat(value: value, label: likes == 1 ? "Like" : "Likes"))
        }
        if let views = detail.views, views >= 0, let value = Format.compact(views) {
            let label = detail.isCurrentlyLive ? "Watching" : (views == 1 ? "View" : "Views")
            stats.append(EmbeddedDescriptionStat(value: value, label: label))
        }
        if let uploaded = detail.uploaded, uploaded > 0 {
            let date = Date(timeIntervalSince1970: Double(uploaded) / 1000)
            stats.append(
                EmbeddedDescriptionStat(
                    value: date.formatted(.dateTime.month(.abbreviated).day()),
                    label: date.formatted(.dateTime.year())))
        }
        return stats
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                if !stats.isEmpty {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(stats) { stat in
                            VStack(spacing: 2) {
                                Text(stat.value)
                                    .font(.headline)
                                Text(stat.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }

                descriptionCard

                if !chapters.isEmpty {
                    PlayerInfoChaptersSection(
                        chapters: chapters,
                        thumbnail: thumbnail,
                        onTimestampTap: onTimestampTap)
                }
            }
            .padding(.horizontal)
            .padding(.top, 4)
            .padding(.bottom, 32)
        }
        .task(id: detail.description) {
            let html = detail.description ?? ""
            content = await Task.detached { DescriptionContent(html: html) }.value
        }
    }

    @ViewBuilder private var descriptionCard: some View {
        Group {
            if description.isEmpty {
                Text("No description.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if let content {
                DescriptionRichText(
                    content: content,
                    client: client,
                    onTimestampTap: onTimestampTap,
                    onPlayVideo: onPlayVideo)
            } else {
                // Shown for the moment the links are being picked out.
                Text(description)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct EmbeddedDescriptionStat: Identifiable {
    let value: String
    let label: String
    var id: String { label }
}
