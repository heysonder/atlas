import PipedKit
import SwiftUI

/// A description drawn the way YouTube draws it: links and timestamps are
/// tappable, linked videos are cards that play in Atlas, and social profiles
/// are icon chips.
struct DescriptionRichText: View {
    let content: DescriptionContent
    let client: PipedClient
    let onTimestampTap: (Int) -> Void
    let onPlayVideo: (PlayRequest) -> Void

    private static let scheme = "atlas-description"

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(content.blocks) { block in
                switch block {
                case .text(_, let inlines):
                    Text(Self.attributedText(inlines))
                        .font(.callout)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .video(_, let videoID, let title):
                    DescriptionVideoCard(videoID: videoID, linkTitle: title, client: client, onPlay: onPlayVideo)
                case .socials(_, let entries):
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(entries) { entry in
                            DescriptionSocialRow(entry: entry)
                        }
                    }
                }
            }
        }
        .environment(\.openURL, OpenURLAction(handler: open))
    }

    private func open(_ url: URL) -> OpenURLAction.Result {
        guard url.scheme == Self.scheme, let host = url.host else { return .systemAction }
        let value = url.lastPathComponent
        switch host {
        case "timestamp":
            if let seconds = Int(value) { onTimestampTap(seconds) }
        case "video":
            onPlayVideo(PlayRequest(videoID: value, title: "YouTube video"))
        default:
            break
        }
        return .handled
    }

    private static func attributedText(_ inlines: [DescriptionContent.Inline]) -> AttributedString {
        var output = AttributedString()
        for inline in inlines {
            switch inline {
            case .text(let text):
                output += AttributedString(text)
            case .link(let label, let url):
                output += linked(label, to: url)
            case .timestamp(let label, let seconds):
                output += linked(label, to: URL(string: "\(scheme)://timestamp/\(seconds)"))
            case .video(let label, let videoID):
                output += linked(label, to: URL(string: "\(scheme)://video/\(videoID)"))
            }
        }
        return output
    }

    private static func linked(_ label: String, to url: URL?) -> AttributedString {
        var text = AttributedString(label)
        text.link = url
        text.foregroundColor = .accentColor
        return text
    }
}

/// One social profile on its own line: any label that preceded the link, then
/// the chip.
private struct DescriptionSocialRow: View {
    let entry: DescriptionContent.SocialEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if !entry.prefix.isEmpty {
                Text(entry.prefix)
                    .font(.callout)
                    .lineLimit(1)
            }
            Link(destination: entry.link.url) {
                HStack(spacing: 6) {
                    DescriptionSocialBadge(platform: entry.link.platform)
                    Text(entry.link.handle.isEmpty ? entry.link.platform.name : "/ \(entry.link.handle)")
                        .font(.callout)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.leading, 5)
                .padding(.trailing, 9)
                .padding(.vertical, 4)
                .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                entry.link.handle.isEmpty
                    ? entry.link.platform.name : "\(entry.link.handle) on \(entry.link.platform.name)")
        }
    }
}

/// The platform's logo in white on its brand color. The glyphs are vector
/// assets (Simple Icons, CC0) in `Assets.xcassets/Social`, so they stay sharp
/// at any size; nothing is fetched.
private struct DescriptionSocialBadge: View {
    let platform: DescriptionSocialLink.Platform

    @ScaledMetric(relativeTo: .callout) private var size: CGFloat = 20

    var body: some View {
        ZStack {
            Circle().fill(fill)
            Circle().strokeBorder(.white.opacity(0.2), lineWidth: 0.5)
            Image("Social/\(platform.rawValue)")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.56, height: size * 0.56)
        }
        .foregroundStyle(glyphColor)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Instagram's mark is a gradient; every other brand is one color.
    private var fill: AnyShapeStyle {
        guard platform != .instagram else {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [Self.color(0xFEDA75), Self.color(0xFA7E1E), Self.color(0xD62976), Self.color(0x962FBF)],
                    startPoint: .bottomLeading, endPoint: .topTrailing))
        }
        return AnyShapeStyle(Self.color(platform.brandHex))
    }

    /// Black on the few light brand colors (Snapchat, Kick), white otherwise.
    private var glyphColor: Color {
        guard platform != .instagram else { return .white }
        let hex = platform.brandHex
        let luminance =
            0.299 * Double((hex >> 16) & 0xFF) + 0.587 * Double((hex >> 8) & 0xFF) + 0.114 * Double(hex & 0xFF)
        return luminance > 170 ? .black : .white
    }

    private static func color(_ hex: UInt32) -> Color {
        Color(
            .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}
