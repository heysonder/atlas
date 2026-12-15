import Foundation
import Testing
import UIKit

@testable import Atlas

@Test func descriptionTurnsAVideoLinkIntoACardBetweenItsText() {
    let content = DescriptionContent(
        """
        Can you trust MKBHD videos? Part 2.

        Part 1: https://youtu.be/dQw4w9WgXcQ

        MKBHD Merch: http://shop.MKBHD.com
        """)

    #expect(content.blocks.count == 3)
    #expect(content.blocks[0] == .text(id: 1, inlines: [.text("Can you trust MKBHD videos? Part 2.\n\nPart 1:")]))
    guard case .video(_, let videoID, _) = content.blocks[1] else {
        Issue.record("Expected a video card")
        return
    }
    #expect(videoID == "dQw4w9WgXcQ")
    guard case .text(_, let inlines) = content.blocks[2] else {
        Issue.record("Expected trailing text")
        return
    }
    #expect(inlines.first == .text("MKBHD Merch: "))
    #expect(inlines.last == .link(label: "http://shop.MKBHD.com", url: URL(string: "http://shop.MKBHD.com")!))
}

@Test func descriptionGroupsSocialProfilesIntoChips() {
    let content = DescriptionContent(
        """
        ~
        http://twitter.com/MKBHD
        Instagram: https://www.instagram.com/mkbhd/
        https://facebook.com/MKBHD
        """)

    guard content.blocks.count == 2, case .socials(_, let entries) = content.blocks[1] else {
        Issue.record("Expected text followed by one group of chips")
        return
    }
    #expect(entries.map(\.link.platform) == [.x, .instagram, .facebook])
    #expect(entries.map(\.link.handle) == ["MKBHD", "mkbhd", "MKBHD"])
    #expect(entries.map(\.prefix) == ["", "Instagram:", ""])
}

@Test func descriptionKeepsNonProfileSocialLinksAsPlainLinks() {
    let tweet = DescriptionContent("https://twitter.com/MKBHD/status/1234567890")
    let sentence = DescriptionContent("Follow me at https://twitter.com/MKBHD for more behind the scenes stuff")

    for content in [tweet, sentence] {
        #expect(content.blocks.count == 1)
        guard case .text = content.blocks.first else {
            Issue.record("Expected a text block")
            continue
        }
    }
}

@Test func descriptionLinksTimestampsAndLimitsVideoCards() {
    let ids = (0..<6).map { "abcdefghij\($0)" }
    let links = ids.map { "https://www.youtube.com/watch?v=\($0)" }.joined(separator: "\n")
    let content = DescriptionContent("0:00 Intro\n1:02:03 Outro\n\(links)\nhttps://youtu.be/\(ids[0])")

    guard case .text(_, let inlines) = content.blocks.first else {
        Issue.record("Expected leading text")
        return
    }
    #expect(inlines.contains(.timestamp(label: "0:00", seconds: 0)))
    #expect(inlines.contains(.timestamp(label: "1:02:03", seconds: 3_723)))

    let cards = content.blocks.compactMap { block -> String? in
        if case .video(_, let videoID, _) = block { return videoID }
        return nil
    }
    #expect(cards == Array(ids.prefix(DescriptionContent.maximumVideoCards)))

    let inlineVideos = content.blocks.flatMap { block -> [String] in
        guard case .text(_, let inlines) = block else { return [] }
        return inlines.compactMap {
            if case .video(_, let videoID) = $0 { return videoID }
            return nil
        }
    }
    // The links past the card limit, and the repeat of a carded video.
    #expect(inlineVideos == [ids[4], ids[5], ids[0]])
}

@Test func descriptionReadsLinksFromPipedHTMLAnchors() {
    let content = DescriptionContent(
        html: """
            Part 2.<br><br>Part 1: <a href="https://www.youtube.com/watch?v=5nLWTVTwOhY&amp;t=0">Can You Trust MKBHD?</a>\
            <br><br>Merch: <a href="http://shop.MKBHD.com/">http://shop.MKBHD.com</a><br>\
            <a href="https://www.youtube.com/watch?v=KTDJiVpSDTI&amp;t=62">1:02</a> Intro <a href="/hashtag/tech">#tech</a>\
            <br>~<br><a href="http://twitter.com/MKBHD">Twitter: MKBHD</a><br>\
            <a href="https://www.youtube.com/redirect?q=https%3A%2F%2Finstagram.com%2FMKBHD">Instagram: MKBHD</a>
            """)

    #expect(content.blocks.count == 4)
    #expect(content.blocks[0] == .text(id: 1, inlines: [.text("Part 2.\n\nPart 1:")]))
    #expect(content.blocks[1] == .video(id: 2, videoID: "5nLWTVTwOhY", title: "Can You Trust MKBHD?"))
    #expect(
        content.blocks[2]
            == .text(
                id: 4,
                inlines: [
                    .text("Merch: "),
                    .link(label: "http://shop.MKBHD.com", url: URL(string: "http://shop.MKBHD.com/")!),
                    .text("\n"),
                    .timestamp(label: "1:02", seconds: 62),
                    .text(" Intro #tech\n~"),
                ]))
    guard case .socials(_, let entries) = content.blocks[3] else {
        Issue.record("Expected chips")
        return
    }
    #expect(entries.map(\.link.platform) == [.x, .instagram])
    #expect(entries.map(\.link.handle) == ["MKBHD", "MKBHD"])
}

@Test func socialLinksAreRecognizedAcrossPlatforms() {
    func link(_ string: String) -> DescriptionSocialLink? { DescriptionSocialLink(url: URL(string: string)!) }

    let expected: [(String, DescriptionSocialLink.Platform, String)] = [
        ("https://www.threads.net/@mkbhd", .threads, "mkbhd"),
        ("https://bsky.app/profile/mkbhd.com", .bluesky, "mkbhd.com"),
        ("https://www.tiktok.com/@mkbhd", .tiktok, "mkbhd"),
        ("https://discord.gg/mkbhd", .discord, "mkbhd"),
        ("https://www.reddit.com/r/mkbhd/", .reddit, "r/mkbhd"),
        ("https://mastodon.social/@mkbhd", .mastodon, "mkbhd"),
        ("https://www.snapchat.com/add/mkbhd", .snapchat, "mkbhd"),
        ("https://linktr.ee/mkbhd", .linktree, "mkbhd"),
        ("https://mkbhd.substack.com", .substack, "mkbhd"),
        ("https://mkbhd.bandcamp.com/", .bandcamp, "mkbhd"),
        ("https://cash.app/$mkbhd", .cashapp, "$mkbhd"),
        ("https://open.spotify.com/artist/4Z8W4fKeB5YxbusRsdQVPb?si=1", .spotify, ""),
        ("https://podcasts.apple.com/us/podcast/waveform/id1474429475", .applepodcasts, ""),
        ("https://www.youtube.com/@mkbhd", .youtube, "mkbhd"),
    ]
    for (url, platform, handle) in expected {
        let link = link(url)
        #expect(link?.platform == platform, "\(url)")
        #expect(link?.handle == handle, "\(url)")
    }

    for url in [
        "https://www.instagram.com/p/Cabc123/", "https://www.facebook.com/profile.php?id=1",
        "https://vimeo.com/123456789", "https://www.tiktok.com/discover", "https://example.com/mkbhd",
        "https://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ", "https://substack.com",
    ] {
        #expect(link(url) == nil, "\(url)")
    }
}

@Test func everySocialPlatformHasALogoAsset() {
    for platform in DescriptionSocialLink.Platform.allCases {
        #expect(UIImage(named: "Social/\(platform.rawValue)") != nil, "\(platform.rawValue)")
    }
}

@Test func youTubeLinkRecognizesVideoURLForms() {
    func id(_ string: String) -> String? { YouTubeLink.videoID(from: URL(string: string)!) }

    #expect(id("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s") == "dQw4w9WgXcQ")
    #expect(id("https://youtu.be/dQw4w9WgXcQ?si=abc") == "dQw4w9WgXcQ")
    #expect(id("https://m.youtube.com/shorts/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
    #expect(id("https://youtube.com/live/dQw4w9WgXcQ") == "dQw4w9WgXcQ")
    #expect(id("https://www.youtube.com/playlist?list=PL123") == nil)
    #expect(id("https://www.youtube.com/@mkbhd") == nil)
    #expect(id("https://example.com/watch?v=dQw4w9WgXcQ") == nil)
    #expect(id("https://youtu.be/short") == nil)
}

@Test func commentCountIsNotLimitedToTheLoadedCommentBudget() {
    #expect(CommentWorkBudget.commentCount(48_213) == 48_213)
    #expect(CommentWorkBudget.commentCount(nil) == -1)
    #expect(CommentWorkBudget.commentCount(-4) == -1)
}
