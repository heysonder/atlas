import SwiftUI

/// Title, meta line, and a one-line taste of the description beneath the
/// embedded player. Tapping it opens the description pane.
struct EmbeddedTitleBlock: View {
    let title: String
    let views: Int?
    let uploadedMillis: Int64?
    let isLive: Bool
    let description: String
    let onOpen: () -> Void

    private var metaText: String {
        if isLive {
            return Format.liveMetaLine(watching: views, startedMillis: uploadedMillis)
        }
        return Format.metaLine(Format.views(views), Format.relativeTime(uploadedMillis))
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 2) {
                    if !metaText.isEmpty {
                        Text(metaText)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !description.isEmpty {
                            Text(description.collapsedLine)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Text("more")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the full description")
    }
}

extension String {
    /// Newlines flattened so a two-line preview isn't spent on a blank line.
    fileprivate var collapsedLine: String {
        split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}
