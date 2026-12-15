import PipedKit
import SwiftUI

/// A single comment: avatar, author + metadata, body, like count, and an
/// expandable replies thread (top-level comments only).
struct CommentRow: View {
    let comment: CommentDisplay
    let client: PipedClient
    let videoID: String
    var isReply = false
    var onTimestampTap: (Int) -> Void = { _ in }

    @State private var replies: [CommentDisplay] = []
    @State private var showReplies = false
    @State private var loadingReplies = false
    @State private var replyError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Avatar(
                    url: comment.thumbnail,
                    size: avatarSize,
                    networkScope: .selectedInstance)

                VStack(alignment: .leading, spacing: 5) {
                    if comment.pinned == true {
                        Label("Pinned", systemImage: "pin.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Pinned comment")
                    }
                    metaLine

                    TimestampedText(
                        text: comment.plainText,
                        timestamps: comment.timestamps,
                        onTimestampTap: onTimestampTap
                    )
                    .font(isReply ? .subheadline : .callout)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                    footer
                    if replyError != nil {
                        Button("Retry replies") { Task { await toggleReplies() } }
                            .font(.footnote.weight(.semibold))
                            .inlineTapTarget()
                    }
                }
                Spacer(minLength: 0)
            }

            if showReplies {
                ForEach(replies) { reply in
                    CommentRow(
                        comment: reply,
                        client: client,
                        videoID: videoID,
                        isReply: true,
                        onTimestampTap: onTimestampTap
                    )
                    // Replies line up under the parent's text.
                    .padding(.leading, avatarSize + 12)
                }
            }
        }
    }

    private var avatarSize: CGFloat { isReply ? 26 : 36 }

    private var metaLine: some View {
        HStack(spacing: 4) {
            Text(comment.author ?? "Unknown")
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            if comment.verified == true {
                Image(systemName: "checkmark.seal.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Verified creator")
            }
            if let time = comment.commentedTime, !time.isEmpty {
                Text("· \(time)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
    }

    @ViewBuilder private var footer: some View {
        let likes = (comment.likeCount ?? 0) > 0 ? Format.compact(comment.likeCount) : nil
        let showsReplies = !isReply && comment.hasReplies
        if likes != nil || comment.hearted == true || showsReplies {
            HStack(spacing: 14) {
                if let likes {
                    Label(likes, systemImage: "hand.thumbsup")
                        .labelStyle(.titleAndIcon)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("\(likes) likes")
                }
                if comment.hearted == true {
                    Image(systemName: "heart.fill")
                        .font(.footnote)
                        .foregroundStyle(.pink)
                        .accessibilityLabel("Hearted by creator")
                }

                if showsReplies {
                    Button {
                        Task { await toggleReplies() }
                    } label: {
                        HStack(spacing: 5) {
                            Text(repliesLabel)
                            if loadingReplies {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "chevron.down")
                                    .font(.caption2.weight(.bold))
                                    .rotationEffect(.degrees(showReplies ? 180 : 0))
                            }
                        }
                        .font(.footnote.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .disabled(loadingReplies)
                    .inlineTapTarget()
                }
            }
            .padding(.top, 3)
        }
    }

    private var repliesLabel: String {
        if showReplies { return "Hide replies" }
        let replyCount = comment.replyCount ?? 0
        return "\(replyCount) repl\(replyCount == 1 ? "y" : "ies")"
    }

    private func toggleReplies() async {
        guard !loadingReplies else { return }
        if showReplies {
            showReplies = false
            return
        }
        if replies.isEmpty, let token = comment.repliesPage {
            loadingReplies = true
            defer { loadingReplies = false }
            do {
                let page = try await client.commentsNextPage(videoID: videoID, nextPage: token)
                replies =
                    CommentWorkBudget.displays(
                        from: page.comments ?? [],
                        identityScope: "replies:\(comment.id)",
                        remainingCount: CommentWorkBudget.maximumCommentsPerPage,
                        remainingBytes: CommentWorkBudget.maximumAggregateBytes
                    ).items
                replyError = nil
            } catch {
                replyError = error.localizedDescription
                return
            }
        }
        showReplies = true
    }
}
