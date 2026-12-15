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
        VStack(alignment: .leading, spacing: 12) {
            // No avatar column: the comment text runs the full width, with
            // the author, time and like count on one line above it.
            VStack(alignment: .leading, spacing: 6) {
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
            }

            if showReplies {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(replies) { reply in
                        CommentRow(
                            comment: reply,
                            client: client,
                            videoID: videoID,
                            isReply: true,
                            onTimestampTap: onTimestampTap)
                    }
                }
                .padding(.leading, 14)
                // A thread line down the left edge ties replies to the parent.
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(.quaternary)
                        .frame(width: 2)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var avatarSize: CGFloat { isReply ? 18 : 22 }

    private var metaLine: some View {
        HStack(spacing: 6) {
            Avatar(
                url: comment.thumbnail,
                size: avatarSize,
                networkScope: .selectedInstance)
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
                Text(time)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
            if comment.pinned == true {
                Image(systemName: "pin.fill")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Pinned comment")
            }
            Spacer(minLength: 8)
            if (comment.likeCount ?? 0) > 0, let likes = Format.compact(comment.likeCount) {
                HStack(spacing: 4) {
                    Image(systemName: "hand.thumbsup")
                    Text(likes).monospacedDigit()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .layoutPriority(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(likes) likes")
            }
        }
    }

    @ViewBuilder private var footer: some View {
        let showsReplies = !isReply && comment.hasReplies
        if comment.hearted == true || showsReplies || replyError != nil {
            HStack(spacing: 12) {
                if showsReplies {
                    Button {
                        Task { await toggleReplies() }
                    } label: {
                        HStack(spacing: 4) {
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
                if comment.hearted == true {
                    Image(systemName: "heart.fill")
                        .font(.footnote)
                        .foregroundStyle(.pink)
                        .accessibilityLabel("Hearted by creator")
                }
                if replyError != nil {
                    Button("Retry replies") { Task { await toggleReplies() } }
                        .font(.footnote.weight(.semibold))
                        .inlineTapTarget()
                }
            }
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
