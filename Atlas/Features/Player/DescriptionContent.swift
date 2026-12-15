import Foundation
import PipedKit

/// A video description split into what the watch page draws: runs of text
/// with tappable links and timestamps, cards for linked YouTube videos, and
/// chips for social profiles. Parsed once per description, off the render path.
nonisolated struct DescriptionContent: Equatable, Sendable {
    enum Inline: Equatable, Sendable {
        case text(String)
        case link(label: String, url: URL)
        case timestamp(label: String, seconds: Int)
        /// A YouTube video link that didn't get a card; it still plays in Atlas.
        case video(label: String, videoID: String)
    }

    struct SocialEntry: Equatable, Sendable, Identifiable {
        let id: Int
        /// Text before the link on its line, such as "Twitter:".
        let prefix: String
        let link: DescriptionSocialLink
    }

    enum Block: Equatable, Sendable, Identifiable {
        case text(id: Int, inlines: [Inline])
        /// `title` is the link's own text when it wasn't just the URL.
        case video(id: Int, videoID: String, title: String?)
        case socials(id: Int, entries: [SocialEntry])

        var id: Int {
            switch self {
            case .text(let id, _), .video(let id, _, _), .socials(let id, _): id
            }
        }
    }

    let blocks: [Block]

    /// Each card costs a `/streams` request for its title and thumbnail, so
    /// only the first few video links become cards.
    static let maximumVideoCards = 4
    /// A social link only becomes a chip when little else is on its line.
    static let maximumSocialPrefixLength = 32
    private static let maximumLinks = 200

    /// Plain text: only URLs written out in the text become links.
    init(_ description: String) {
        self.init(text: description, anchors: [])
    }

    /// Piped's description HTML. Its links are anchors whose text is often not
    /// the URL ("Twitter: MKBHD", or a linked video's title), so each anchor is
    /// swapped for a marker before the tags are stripped and resolved again
    /// when its line is read.
    init(html: String) {
        var anchors: [Anchor] = []
        var marked = ""
        var cursor = html.startIndex
        let matches = Self.anchorPattern?.matches(in: html, range: NSRange(html.startIndex..., in: html)) ?? []
        for match in matches {
            guard let range = Range(match.range, in: html) else { continue }
            let hrefRange = [1, 2].lazy.compactMap { Range(match.range(at: $0), in: html) }.first
            let label = Range(match.range(at: 3), in: html).map { HTMLText.plain(String(html[$0])) } ?? ""
            marked += html[cursor..<range.lowerBound]
            cursor = range.upperBound
            if let hrefRange, anchors.count < Self.maximumLinks,
                let anchor = Anchor(href: String(html[hrefRange]), label: label)
            {
                marked += "\(Self.markerStart)\(anchors.count)\(Self.markerEnd)"
                anchors.append(anchor)
            } else {
                marked += label
            }
        }
        marked += html[cursor...]
        self.init(text: HTMLText.plain(marked), anchors: anchors)
    }

    private init(text: String, anchors: [Anchor]) {
        var builder = Builder(anchors: anchors)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            builder.add(line: String(line), detector: detector)
        }
        blocks = builder.finish()
    }

    // Private-use characters: they pass through tag stripping untouched and
    // never occur in a real description.
    private static let markerStart: Character = "\u{E000}"
    private static let markerEnd: Character = "\u{E001}"
    private static let markerPattern = try? NSRegularExpression(pattern: "\u{E000}([0-9]+)\u{E001}")
    private static let anchorPattern = try? NSRegularExpression(
        pattern: #"<a\b[^>]*?\bhref\s*=\s*(?:"([^"]*)"|'([^']*)')[^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    private struct Anchor {
        let url: URL
        let label: String

        init?(href: String, label: String) {
            let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
            // A timestamp anchor links back to this video; the text alone
            // already becomes a seek link.
            if let timestamp = CommentTimestamp.extract(from: trimmed).first, timestamp.label == trimmed {
                return nil
            }
            let decoded = HTMLText.plain(href)
            guard !trimmed.isEmpty, !decoded.hasPrefix("/hashtag/"),
                var url = URL(string: decoded, relativeTo: URL(string: "https://www.youtube.com"))?.absoluteURL,
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https"
            else { return nil }
            // YouTube wraps outbound links in a redirect page.
            if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                components.host?.hasSuffix("youtube.com") == true, components.path == "/redirect",
                let target = components.queryItems?.first(where: { $0.name == "q" })?.value,
                let unwrapped = URL(string: target), unwrapped.scheme?.hasPrefix("http") == true
            {
                url = unwrapped
            }
            self.url = url
            self.label = trimmed
        }
    }

    private struct Builder {
        let anchors: [Anchor]
        private var blocks: [Block] = []
        private var inlines: [Inline] = []
        private var socials: [SocialEntry] = []
        private var cardedVideoIDs: [String] = []
        private var linkCount = 0
        private var nextID = 0

        mutating func add(line: String, detector: NSDataDetector?) {
            let links = links(in: line, detector: detector, budget: DescriptionContent.maximumLinks - linkCount)
            linkCount += links.count

            if links.count == 1, let entry = socialEntry(line: line, link: links[0]) {
                flushText()
                socials.append(entry)
                return
            }
            flushSocials()

            var cursor = line.startIndex
            for link in links {
                appendText(String(line[cursor..<link.range.lowerBound]))
                cursor = link.range.upperBound
                let label = link.label
                guard let videoID = YouTubeLink.videoID(from: link.url) else {
                    inlines.append(.link(label: label, url: link.url))
                    continue
                }
                if cardedVideoIDs.count < DescriptionContent.maximumVideoCards, !cardedVideoIDs.contains(videoID) {
                    cardedVideoIDs.append(videoID)
                    flushText()
                    let isURL = label.contains("://") || label.lowercased().hasPrefix("www.")
                    blocks.append(.video(id: makeID(), videoID: videoID, title: isURL ? nil : label))
                } else {
                    inlines.append(.video(label: label, videoID: videoID))
                }
            }
            appendText(String(line[cursor...]))
            inlines.append(.text("\n"))
        }

        mutating func finish() -> [Block] {
            flushText()
            flushSocials()
            return blocks
        }

        private mutating func makeID() -> Int {
            nextID += 1
            return nextID
        }

        private mutating func socialEntry(line: String, link: DetectedLink) -> SocialEntry? {
            guard let social = DescriptionSocialLink(url: link.url) else { return nil }
            let prefix = line[..<link.range.lowerBound].trimmingCharacters(in: .whitespaces)
            let suffix = line[link.range.upperBound...].trimmingCharacters(in: .whitespaces)
            guard suffix.isEmpty, prefix.count <= DescriptionContent.maximumSocialPrefixLength else { return nil }
            return SocialEntry(id: makeID(), prefix: prefix, link: social)
        }

        /// Plain text between links, with its timestamps made tappable.
        private mutating func appendText(_ text: String) {
            guard !text.isEmpty else { return }
            var cursor = text.startIndex
            for timestamp in CommentTimestamp.extract(from: text) {
                guard let range = text.range(of: timestamp.label, range: cursor..<text.endIndex) else { continue }
                if cursor < range.lowerBound {
                    inlines.append(.text(String(text[cursor..<range.lowerBound])))
                }
                inlines.append(.timestamp(label: timestamp.label, seconds: timestamp.seconds))
                cursor = range.upperBound
            }
            if cursor < text.endIndex {
                inlines.append(.text(String(text[cursor...])))
            }
        }

        /// Ends the current run of text, dropping the blank lines at its edges
        /// so a card or chip row sits at the block spacing, not a line further.
        private mutating func flushText() {
            var merged: [Inline] = []
            for inline in inlines {
                if case .text(let next) = inline, case .text(let previous)? = merged.last {
                    merged[merged.count - 1] = .text(previous + next)
                } else {
                    merged.append(inline)
                }
            }
            inlines = []
            if case .text(let first)? = merged.first {
                let trimmed = String(first.drop(while: { $0.isWhitespace }))
                if trimmed.isEmpty { merged.removeFirst() } else { merged[0] = .text(trimmed) }
            }
            if case .text(let last)? = merged.last {
                let trimmed = Self.droppingTrailingWhitespace(last)
                if trimmed.isEmpty { merged.removeLast() } else { merged[merged.count - 1] = .text(trimmed) }
            }
            guard !merged.isEmpty else { return }
            blocks.append(.text(id: makeID(), inlines: merged))
        }

        private mutating func flushSocials() {
            guard !socials.isEmpty else { return }
            blocks.append(.socials(id: makeID(), entries: socials))
            socials = []
        }

        private static func droppingTrailingWhitespace(_ text: String) -> String {
            var end = text.endIndex
            while end > text.startIndex, text[text.index(before: end)].isWhitespace {
                end = text.index(before: end)
            }
            return String(text[..<end])
        }

        private struct DetectedLink {
            let range: Range<String.Index>
            let url: URL
            let label: String
        }

        /// The line's anchors (as markers) and any URLs written out in its
        /// text, in reading order.
        private func links(in line: String, detector: NSDataDetector?, budget: Int) -> [DetectedLink] {
            guard budget > 0 else { return [] }
            let whole = NSRange(line.startIndex..., in: line)
            var found: [DetectedLink] = []
            if !anchors.isEmpty {
                for match in DescriptionContent.markerPattern?.matches(in: line, range: whole) ?? [] {
                    guard let range = Range(match.range, in: line),
                        let indexRange = Range(match.range(at: 1), in: line),
                        let index = Int(line[indexRange]), anchors.indices.contains(index)
                    else { continue }
                    found.append(DetectedLink(range: range, url: anchors[index].url, label: anchors[index].label))
                }
            }
            if let detector, line.contains(".") {
                for match in detector.matches(in: line, range: whole) {
                    guard let url = match.url, let range = Range(match.range, in: line),
                        let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                        !found.contains(where: { $0.range.overlaps(range) })
                    else { continue }
                    found.append(DetectedLink(range: range, url: url, label: String(line[range])))
                }
            }
            return Array(found.sorted { $0.range.lowerBound < $1.range.lowerBound }.prefix(budget))
        }
    }
}

/// Recognizes links to a single YouTube video.
nonisolated enum YouTubeLink {
    static func videoID(from url: URL) -> String? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            var host = components.host?.lowercased()
        else { return nil }
        for prefix in ["www.", "m.", "music."] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
        }
        let path = components.path.split(separator: "/").map(String.init)
        let candidate: String?
        switch host {
        case "youtu.be":
            candidate = path.count == 1 ? path[0] : nil
        case "youtube.com", "youtube-nocookie.com":
            if path == ["watch"] {
                candidate = components.queryItems?.first { $0.name == "v" }?.value
            } else if path.count == 2, ["shorts", "live", "embed", "v"].contains(path[0]) {
                candidate = path[1]
            } else {
                candidate = nil
            }
        default:
            candidate = nil
        }
        guard let candidate, isVideoID(candidate) else { return nil }
        return candidate
    }

    private static func isVideoID(_ value: String) -> Bool {
        value.utf8.count == 11
            && value.utf8.allSatisfy { byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                    || byte == 45 || byte == 95
            }
    }
}

/// A link to a profile on a known platform, shown as an icon chip.
nonisolated struct DescriptionSocialLink: Equatable, Sendable {
    /// Raw values match the logo assets in `Assets.xcassets/Social`.
    enum Platform: String, Sendable, CaseIterable {
        case x, instagram, facebook, tiktok, twitch, discord, patreon, github
        case reddit, threads, bluesky, linkedin, youtube, telegram, soundcloud, snapchat
        case pinterest, spotify, kick, mastodon, tumblr, linktree, kofi, buymeacoffee
        case substack, medium, vimeo, steam, bandcamp, whatsapp, rumble, paypal
        case cashapp, venmo, vk, applemusic, applepodcasts, dribbble, behance, letterboxd
        case strava, odysee, gumroad, etsy

        var name: String {
            switch self {
            case .x: "X"
            case .instagram: "Instagram"
            case .facebook: "Facebook"
            case .tiktok: "TikTok"
            case .twitch: "Twitch"
            case .discord: "Discord"
            case .patreon: "Patreon"
            case .github: "GitHub"
            case .reddit: "Reddit"
            case .threads: "Threads"
            case .bluesky: "Bluesky"
            case .linkedin: "LinkedIn"
            case .youtube: "YouTube"
            case .telegram: "Telegram"
            case .soundcloud: "SoundCloud"
            case .snapchat: "Snapchat"
            case .pinterest: "Pinterest"
            case .spotify: "Spotify"
            case .kick: "Kick"
            case .mastodon: "Mastodon"
            case .tumblr: "Tumblr"
            case .linktree: "Linktree"
            case .kofi: "Ko-fi"
            case .buymeacoffee: "Buy Me a Coffee"
            case .substack: "Substack"
            case .medium: "Medium"
            case .vimeo: "Vimeo"
            case .steam: "Steam"
            case .bandcamp: "Bandcamp"
            case .whatsapp: "WhatsApp"
            case .rumble: "Rumble"
            case .paypal: "PayPal"
            case .cashapp: "Cash App"
            case .venmo: "Venmo"
            case .vk: "VK"
            case .applemusic: "Apple Music"
            case .applepodcasts: "Apple Podcasts"
            case .dribbble: "Dribbble"
            case .behance: "Behance"
            case .letterboxd: "Letterboxd"
            case .strava: "Strava"
            case .odysee: "Odysee"
            case .gumroad: "Gumroad"
            case .etsy: "Etsy"
            }
        }

        /// The brand's own color, as 0xRRGGBB.
        var brandHex: UInt32 {
            switch self {
            case .x: 0x000000
            case .instagram: 0xFF0069
            case .facebook: 0x0866FF
            case .tiktok: 0x000000
            case .twitch: 0x9146FF
            case .discord: 0x5865F2
            case .patreon: 0x000000
            case .github: 0x181717
            case .reddit: 0xFF4500
            case .threads: 0x000000
            case .bluesky: 0x1185FE
            case .linkedin: 0x0A66C2
            case .youtube: 0xFF0000
            case .telegram: 0x26A5E4
            case .soundcloud: 0xFF5500
            case .snapchat: 0xFFFC00
            case .pinterest: 0xBD081C
            case .spotify: 0x1ED760
            case .kick: 0x53FC19
            case .mastodon: 0x6364FF
            case .tumblr: 0x36465D
            case .linktree: 0x43E55E
            case .kofi: 0xFF6433
            case .buymeacoffee: 0xFFDD00
            case .substack: 0xFF6719
            case .medium: 0x000000
            case .vimeo: 0x1AB7EA
            case .steam: 0x000000
            case .bandcamp: 0x408294
            case .whatsapp: 0x25D366
            case .rumble: 0x85C742
            case .paypal: 0x002991
            case .cashapp: 0x00C244
            case .venmo: 0x008CFF
            case .vk: 0x0077FF
            case .applemusic: 0xFA243C
            case .applepodcasts: 0x9933CC
            case .dribbble: 0xEA4C89
            case .behance: 0x1769FF
            case .letterboxd: 0x202830
            case .strava: 0xFC4C02
            case .odysee: 0xEF1970
            case .gumroad: 0xFF90E8
            case .etsy: 0xF16521
            }
        }
    }

    let platform: Platform
    /// The profile's name as it appears in the link, without a leading "@".
    /// Empty when the link identifies the profile by an opaque ID (a Spotify
    /// artist, a WhatsApp channel); the chip then shows the platform's name.
    let handle: String
    let url: URL

    /// How a platform's URL names a profile.
    private enum Rule {
        /// `/name`
        case profile
        /// `/@name`
        case at
        /// `/<one of these>/name`
        case after([String])
        /// `/<one of these>/<opaque id>…`: a profile, but with no readable name.
        case unnamed([String])
        /// `/$name`
        case cashtag
        /// `/r/name` or `/u/name`, shown with its prefix.
        case reddit
    }

    private static let hosts: [String: (Platform, [Rule])] = [
        "x.com": (.x, [.profile]), "twitter.com": (.x, [.profile]),
        "instagram.com": (.instagram, [.profile]), "instagr.am": (.instagram, [.profile]),
        "facebook.com": (.facebook, [.profile]), "fb.com": (.facebook, [.profile]),
        "fb.me": (.facebook, [.profile]),
        "tiktok.com": (.tiktok, [.at]),
        "twitch.tv": (.twitch, [.profile]),
        "discord.gg": (.discord, [.profile]), "discord.com": (.discord, [.after(["invite"])]),
        "discordapp.com": (.discord, [.after(["invite"])]),
        "patreon.com": (.patreon, [.profile, .after(["c"])]),
        "github.com": (.github, [.profile]),
        "reddit.com": (.reddit, [.reddit]),
        "threads.net": (.threads, [.at]), "threads.com": (.threads, [.at]),
        "bsky.app": (.bluesky, [.after(["profile"])]),
        "linkedin.com": (.linkedin, [.after(["in", "company", "school"])]),
        // Only handles: a channel ID is not a name anyone would recognize.
        "youtube.com": (.youtube, [.at]),
        "t.me": (.telegram, [.profile]), "telegram.me": (.telegram, [.profile]),
        "soundcloud.com": (.soundcloud, [.profile]),
        "snapchat.com": (.snapchat, [.after(["add"]), .at]),
        "pinterest.com": (.pinterest, [.profile]),
        "open.spotify.com": (.spotify, [.unnamed(["artist", "show", "user", "playlist"])]),
        "kick.com": (.kick, [.profile]),
        "mastodon.social": (.mastodon, [.at]), "mastodon.online": (.mastodon, [.at]),
        "mstdn.social": (.mastodon, [.at]), "mas.to": (.mastodon, [.at]),
        "fosstodon.org": (.mastodon, [.at]), "hachyderm.io": (.mastodon, [.at]),
        "infosec.exchange": (.mastodon, [.at]), "mastodon.world": (.mastodon, [.at]),
        "tumblr.com": (.tumblr, [.profile]),
        "linktr.ee": (.linktree, [.profile]),
        "ko-fi.com": (.kofi, [.profile]),
        "buymeacoffee.com": (.buymeacoffee, [.profile]), "coff.ee": (.buymeacoffee, [.profile]),
        "substack.com": (.substack, [.at]),
        "medium.com": (.medium, [.at]),
        "vimeo.com": (.vimeo, [.profile]),
        "steamcommunity.com": (.steam, [.after(["id"]), .unnamed(["profiles", "groups"])]),
        "whatsapp.com": (.whatsapp, [.unnamed(["channel"])]),
        "rumble.com": (.rumble, [.after(["c", "user"])]),
        "paypal.me": (.paypal, [.profile]), "paypal.com": (.paypal, [.after(["paypalme"])]),
        "cash.app": (.cashapp, [.cashtag]),
        "venmo.com": (.venmo, [.after(["u"]), .profile]),
        "vk.com": (.vk, [.profile]),
        "music.apple.com": (.applemusic, [.unnamed(["artist"])]),
        "podcasts.apple.com": (.applepodcasts, [.unnamed(["podcast"])]),
        "dribbble.com": (.dribbble, [.profile]),
        "behance.net": (.behance, [.profile]),
        "letterboxd.com": (.letterboxd, [.profile]),
        "strava.com": (.strava, [.after(["athletes", "clubs"])]),
        "odysee.com": (.odysee, [.at]),
        "gumroad.com": (.gumroad, [.profile]),
        "etsy.com": (.etsy, [.after(["shop"])]),
    ]

    /// Platforms that give each profile its own subdomain.
    private static let subdomainHosts: [String: Platform] = [
        "tumblr.com": .tumblr, "substack.com": .substack, "bandcamp.com": .bandcamp,
        "gumroad.com": .gumroad,
    ]

    /// Path names that are pages of the site itself, not somebody's profile.
    private static let reserved: Set<String> = [
        "share", "sharer", "sharer.php", "intent", "hashtag", "search", "home", "explore", "i",
        "watch", "playlist", "results", "feed", "shorts", "live", "embed", "channel", "c", "user",
        "p", "reel", "reels", "stories", "tv", "videos", "directory", "settings", "login", "signup",
        "about", "help", "legal", "privacy", "terms", "posts", "join", "events", "groups", "pages",
        "discover", "tag", "tags", "music", "gaming", "premium", "redirect", "post", "hashtags",
        "profile.php", "watch.php", "story.php", "photo.php", "pin", "ideas", "blog", "pricing",
        "features", "download", "downloads", "app", "apps", "store", "shop", "products", "s", "u",
        "categories", "channels", "browse", "trending", "popular", "jobs", "press", "contact",
        "support", "docs", "api", "developers", "business", "ads", "marketplace", "topics",
    ]

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
            var host = components.host?.lowercased()
        else { return nil }
        for prefix in ["www.", "m.", "mobile.", "old.", "new."] where host.hasPrefix(prefix) {
            host.removeFirst(prefix.count)
        }
        // App Store country codes ("/us/artist/…") are not part of the profile.
        var path = components.path.split(separator: "/").map(String.init)
        if host.hasSuffix(".apple.com"), let first = path.first, first.count == 2 {
            path.removeFirst()
        }

        if let (platform, rules) = Self.hosts[host] {
            guard let handle = rules.lazy.compactMap({ Self.handle($0, path: path) }).first else { return nil }
            self.platform = platform
            self.handle = handle
        } else if let dot = host.firstIndex(of: "."),
            let platform = Self.subdomainHosts[String(host[host.index(after: dot)...])],
            path.isEmpty, dot > host.startIndex
        {
            self.platform = platform
            self.handle = String(host[..<dot])
        } else {
            return nil
        }
        self.url = url
    }

    private static func handle(_ rule: Rule, path: [String]) -> String? {
        switch rule {
        case .profile:
            guard path.count == 1 else { return nil }
            let name = path[0].hasPrefix("@") ? String(path[0].dropFirst()) : path[0]
            // An all-digit name is a post or video ID, not a profile.
            guard !name.isEmpty, !reserved.contains(name.lowercased()), !name.allSatisfy(\.isNumber)
            else { return nil }
            return name
        case .at:
            guard path.count == 1, path[0].hasPrefix("@"), path[0].count > 1 else { return nil }
            return String(path[0].dropFirst())
        case .after(let prefixes):
            guard path.count == 2, prefixes.contains(path[0].lowercased()) else { return nil }
            return path[1].hasPrefix("@") ? String(path[1].dropFirst()) : path[1]
        case .unnamed(let prefixes):
            guard path.count >= 2, prefixes.contains(path[0].lowercased()) else { return nil }
            return ""
        case .cashtag:
            guard path.count == 1, path[0].hasPrefix("$"), path[0].count > 1 else { return nil }
            return path[0]
        case .reddit:
            guard path.count == 2, ["r", "u", "user"].contains(path[0].lowercased()) else { return nil }
            return "\(path[0].lowercased() == "r" ? "r" : "u")/\(path[1])"
        }
    }
}
