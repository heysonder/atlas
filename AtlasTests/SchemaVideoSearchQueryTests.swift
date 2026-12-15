import Foundation
import Testing

@testable import Atlas

@available(iOS 27.3, *)
@Test func extractsVideoIDFromSharedLinks() {
    let cases: [(String, String?)] = [
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s", "dQw4w9WgXcQ"),
        ("https://m.youtube.com/watch?v=dQw4w9WgXcQ", "dQw4w9WgXcQ"),
        ("https://youtu.be/dQw4w9WgXcQ?si=abc", "dQw4w9WgXcQ"),
        ("https://www.youtube.com/shorts/abc123XYZ_-", "abc123XYZ_-"),
        ("https://www.youtube.com/live/abc123XYZ_-", "abc123XYZ_-"),
        ("https://www.youtube.com/embed/abc123XYZ_-", "abc123XYZ_-"),
        ("https://www.youtube.com/channel/UC123", nil),
        ("https://www.youtube.com/watch", nil),
        ("https://notyoutube.com/watch?v=dQw4w9WgXcQ", nil),
        ("https://example.com/watch?v=dQw4w9WgXcQ", nil),
    ]
    for (link, expected) in cases {
        #expect(SchemaVideoSearchQuery.videoID(from: URL(string: link)!) == expected, "\(link)")
    }
}

@Test func cardSizedPosterKeepsProxyHostAndDropsSignedSizing() {
    let rewritten = VideoThumbnailCache.cardSized(
        URL(string: "https://proxy.example/vi/E7lntF7y3k0/maxres2.jpg?host=i.ytimg.com&rs=AOn4CL&sqp=abc")!)
    #expect(rewritten.absoluteString == "https://proxy.example/vi/E7lntF7y3k0/mqdefault.jpg?host=i.ytimg.com")

    let direct = VideoThumbnailCache.cardSized(URL(string: "https://i.ytimg.com/vi/abc/hqdefault.jpg")!)
    #expect(direct.absoluteString == "https://i.ytimg.com/vi/abc/mqdefault.jpg")

    let other = URL(string: "https://proxy.example/vi_webp/abc/maxresdefault.webp?host=i.ytimg.com")!
    #expect(VideoThumbnailCache.cardSized(other) == other)
}
