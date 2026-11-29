import Foundation

extension String {
    /// Safe as one query value: unlike `.urlQueryAllowed`, also escapes `&`, `+`, `=`, `?`, `#`
    /// (a raw "&" cut searches like "Aesop Rock & Blockhead" in half).
    var queryEncoded: String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return addingPercentEncoding(withAllowedCharacters: allowed) ?? self
    }
}

// Shapes mirror src/types.ts in edideaur/AOTY-api.
// Only the fields the app uses are declared; JSONDecoder ignores the rest.

/// A compact album card — used by releases, upcoming, discover and search.
struct AlbumBlock: Codable, Identifiable, Hashable {
    let url: String
    let artist: String
    let title: String
    let cover: String
    let mediaType: String?
    let releaseDate: String?
    let criticScore: Double?
    let criticCount: Int?
    let userScore: Double?
    let userCount: Int?
    let rating: Double?      // the profile owner's own rating, on profile pages
    let ratedDate: String?   // when they rated it ("16h ago", "Nov 2")
    let mustHear: Bool?

    var id: String { url }
    var slug: String? { AlbumSlug.from(url) }
    var coverURL: URL? { cover.isEmpty ? nil : URL(string: cover) }

    enum CodingKeys: String, CodingKey {
        case url, artist, title, cover, mediaType, releaseDate, criticScore, criticCount, userScore, userCount, rating, ratedDate, mustHear
    }
    /// AOTY scores are 0–100, read from AOTY's own score. Anything else means the page wasn't read
    /// right, so show no score rather than a guess.
    static func fixScore(_ v: Double?) -> Double? {
        guard let v, (0...100).contains(v) else { return nil }
        return v
    }

    /// Lenient: one release with a missing cover or odd field never empties a whole list.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        artist = (try? c.decode(String.self, forKey: .artist)) ?? ""
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        cover = (try? c.decode(String.self, forKey: .cover)) ?? ""
        mediaType = try? c.decode(String.self, forKey: .mediaType)
        releaseDate = try? c.decode(String.self, forKey: .releaseDate)
        criticScore = Self.fixScore(try? c.decode(Double.self, forKey: .criticScore))
        criticCount = try? c.decode(Int.self, forKey: .criticCount)
        userScore = Self.fixScore(try? c.decode(Double.self, forKey: .userScore))
        userCount = try? c.decode(Int.self, forKey: .userCount)
        rating = try? c.decode(Double.self, forKey: .rating)
        ratedDate = try? c.decode(String.self, forKey: .ratedDate)
        mustHear = try? c.decode(Bool.self, forKey: .mustHear)
    }
}

struct FollowUser: Codable, Identifiable, Hashable {
    let username: String
    let name: String
    let avatar: String?
    var nameColor: String? = nil
    var id: String { username.lowercased() }
}

struct FollowList: Decodable { let users: [FollowUser] }

/// Turns AOTY's rating dates ("16h ago", "3 days ago", "Nov 2", "Oct 17, 2025") into Dates.
enum RatedDate {
    static func parse(_ raw: String?, now: Date = .now) -> Date? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces), !raw.isEmpty else { return nil }
        let s = raw.lowercased()
        if let m = s.firstMatch(of: /^(\d+)\s*(s|m|min|mins|h|hr|hrs|d|w|mo|y|second|minute|hour|day|week|month|year)s?\s+ago$/) {
            let n = Double(m.1) ?? 0
            let unit: Double
            switch String(m.2) {
            case "s", "second": unit = 1
            case "m", "min", "mins", "minute": unit = 60
            case "h", "hr", "hrs", "hour": unit = 3600
            case "d", "day": unit = 86400
            case "w", "week": unit = 604800
            case "mo", "month": unit = 2_592_000
            default: unit = 31_536_000
            }
            return now.addingTimeInterval(-n * unit)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["MMM d, yyyy", "MMM d yyyy", "MMMM d, yyyy", "yyyy-MM-dd", "MMM yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: raw) { return d }
        }
        for fmt in ["MMM d", "MMMM d"] {
            f.dateFormat = fmt
            if let d = f.date(from: raw) {
                let cal = Calendar.current
                var c = cal.dateComponents([.month, .day], from: d)
                c.year = cal.component(.year, from: now)
                guard var dated = cal.date(from: c) else { continue }
                if dated > now.addingTimeInterval(86400) { dated = cal.date(byAdding: .year, value: -1, to: dated) ?? dated }
                return dated
            }
        }
        return nil
    }
}

struct Me: Decodable {
    struct Notifications: Decodable { let href: String?; let count: Int? }
    let username: String?
    let avatar: String?
    var notifications: Notifications? = nil
}

struct ProfileStat: Codable, Hashable {
    let label: String
    let value: String
}

struct ProfileLink: Codable, Hashable, Identifiable {
    let name: String
    let url: String
    var icon: String? = nil
    var id: String { url }
    var destination: URL? {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        else if !s.contains("://") { s = "https://" + s }
        return URL(string: s) ?? s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
    }
}

struct Profile: Codable {
    let username: String
    let displayName: String?
    var nameColor: String? = nil
    let avatar: String?
    let stats: [ProfileStat]
    let about: String?
    var links: [ProfileLink]? = nil
    let albums: [AlbumBlock]
    let recent: [AlbumBlock]?
    let ratingsPath: String?
    let reviews: [ProfileReview]?
    let following: [FollowUser]?
}

/// A review on a user's profile: album info + their score and text.
struct ProfileReview: Codable, Identifiable, Hashable {
    let id: String
    let albumUrl: String?
    let artist: String
    let album: String
    let cover: String?
    let rating: Double?
    let text: String
    let isTruncated: Bool?
    let url: String?
    let likes: Int?
    var liked: Bool? = nil
    var commentCount: Int? = nil
    var reviewId: Int? = nil
    let date: String?
    var slug: String? { albumUrl.flatMap(AlbumSlug.from) }
    var coverURL: URL? { cover.flatMap(URL.init(string:)) }
}

struct ProfileReviewList: Decodable { let reviews: [ProfileReview] }

/// One row on a ratings chart (/ratings).
struct ChartItem: Decodable, Identifiable, Hashable {
    let rank: Int
    let artist: String
    let album: String
    let url: String
    let cover: String?
    let date: String?
    let genres: [String]?
    let score: Double?
    let ratingCount: Int?
    let mustHear: Bool?

    var id: String { url }
    var slug: String? { AlbumSlug.from(url) }
    var coverURL: URL? { cover.flatMap(URL.init(string:)) }
}

struct Track: Decodable, Identifiable, Hashable {
    let number: Int
    let title: String
    let length: String?
    let rating: Double?
    let features: [String]?
    var artist: String? = nil
    var id: String { "\(number)-\(title)" }
}

struct CriticReview: Decodable, Identifiable, Hashable {
    let image: String?
    let score: Double?
    let publication: String
    let author: String?
    let text: String
    let url: String?
    let date: String?
    var id: String { publication + (author ?? "") + (date ?? "") }
}

struct UserReview: Decodable, Identifiable, Hashable {
    let reviewId: Int?
    let username: String
    let userSlug: String?
    var nameColor: String? = nil
    let avatar: String?
    let rating: Double?
    let text: String
    let isTruncated: Bool?
    let url: String?
    let likes: Int?
    var commentCount: Int? = nil
    var liked: Bool? = nil
    let date: String?
    var avatarURL: URL? { avatar.flatMap(URL.init(string:)) }
    var id: String { reviewId.map(String.init) ?? username + (date ?? "") }
}

struct StreamingLink: Decodable, Hashable {
    let platform: String
    let url: String
}

struct RankingInfo: Decodable, Hashable {
    let year: Int?
    let rank: Int
    let total: Int?
}

/// Full album page (/album?slug=…).
/// Your own box on an album page (only when signed in).
struct MyAlbumBox: Decodable, Hashable {
    let albumID: Int?
    var listened: Bool?
    var liked: Bool?
    var saved: Bool?
    var rating: Double?
    var review: String?
    var canReview: Bool?
    let name: String?
    let nameColor: String?
    let avatar: String?
    var userSlug: String? = nil
    var reviewURL: String? = nil
}

struct AlbumDetail: Decodable, Hashable {
    var me: MyAlbumBox? = nil
    let url: String
    let title: String
    let artist: String
    let artistUrl: String?
    let cover: String
    let datePublished: String?
    let format: String?
    let label: String?
    let genres: [String]?
    let tags: [String]?
    let totalLength: String?
    let mustHear: Bool?
    let criticScore: Double?
    let criticCount: Int?
    let criticRanking: RankingInfo?
    let userScore: Double?
    let userCount: Int?
    let userRanking: RankingInfo?
    let tracklist: [Track]?
    let streamingLinks: [StreamingLink]?
    let reviews: [CriticReview]?
    let popularUserReviews: [UserReview]?
    let similarAlbums: [AlbumBlock]?
    let moreAlbums: [AlbumBlock]?

    var coverURL: URL? { URL(string: cover) }
}

// MARK: - Response envelopes

struct DistributionRow: Decodable, Hashable {
    let label: String
    let count: Int
}

struct UserReviewsPage: Decodable {
    let reviews: [UserReview]
    let total: Int?
    let totalPages: Int?
    let distribution: [DistributionRow]?
}

struct AlbumListResponse: Decodable {
    let page: Int?
    let albums: [AlbumBlock]
}

struct ChartResponse: Decodable {
    let source: String?
    let period: String?
    let page: Int?
    let totalPages: Int?
    let items: [ChartItem]
}

struct APIErrorBody: Decodable {
    let error: String?
    let message: String?
    let detail: String?
}

// MARK: - Slugs

enum AlbumSlug {
    /// "https://www.albumoftheyear.org/album/12345-artist-title.php" → "12345-artist-title"
    /// Also handles relative "/album/12345-artist-title/" forms.
    static func from(_ url: String) -> String? {
        guard let range = url.range(of: "/album/") else { return nil }
        var rest = String(url[range.upperBound...])
        if let q = rest.firstIndex(where: { $0 == "?" || $0 == "#" }) { rest = String(rest[..<q]) }
        rest = rest.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if rest.hasSuffix(".php") { rest.removeLast(4) }
        if let slash = rest.firstIndex(of: "/") { rest = String(rest[..<slash]) }
        return rest.isEmpty ? nil : rest
    }
}
