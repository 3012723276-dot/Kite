import Foundation

/// One NetEase song comment (read-only; posting/liking is a later stage).
/// Decoded tolerantly: fields the endpoint omits or retypes degrade to
/// defaults instead of failing the whole page.
struct SongComment: Decodable, Identifiable, Hashable {
    struct User: Decodable, Hashable {
        let userId: Int
        let nickname: String
        let avatarUrl: String?

        private enum CodingKeys: String, CodingKey {
            case userId, nickname, avatarUrl
        }

        init(userId: Int, nickname: String, avatarUrl: String?) {
            self.userId = userId
            self.nickname = nickname
            self.avatarUrl = avatarUrl
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            userId = (try? c.decode(Int.self, forKey: .userId)) ?? 0
            nickname = (try? c.decode(String.self, forKey: .nickname)) ?? ""
            avatarUrl = try? c.decode(String.self, forKey: .avatarUrl)
        }
    }

    struct Replied: Decodable, Hashable {
        let user: User?
        let content: String?

        private enum CodingKeys: String, CodingKey {
            case user, content
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            user = try? c.decode(User.self, forKey: .user)
            content = try? c.decode(String.self, forKey: .content)
        }
    }

    /// NetEase comment ids outgrow 32 bits; keep them 64-bit end to end.
    let commentId: Int64
    let user: User?
    let content: String
    /// Milliseconds since the epoch, as served.
    let time: Int64
    let likedCount: Int
    let beReplied: [Replied]
    /// Origin platform for the aggregated column (Beta9):
    /// "netease" / "qqmusic" / "qishui" / plugin id.
    var source: String = "netease"

    var id: String { "\(source)-\(commentId)" }

    var sourceDisplayName: String {
        switch source {
        case "netease": return String(localized: "网易云音乐")
        case "qqmusic": return String(localized: "QQ音乐")
        case "qishui": return String(localized: "汽水音乐")
        default: return source
        }
    }
    var date: Date { Date(timeIntervalSince1970: TimeInterval(time) / 1000) }

    private enum CodingKeys: String, CodingKey {
        case commentId, user, content, time, likedCount, beReplied
    }

    /// Memberwise init for mapping other platforms' comments (stage 5)
    /// onto the shared comment column.
    init(commentId: Int64, nickname: String, avatarUrl: String?,
         content: String, time: Int64, likedCount: Int,
         source: String = "netease") {
        self.commentId = commentId
        user = User(userId: 0, nickname: nickname, avatarUrl: avatarUrl)
        self.content = content
        self.time = time
        self.likedCount = likedCount
        beReplied = []
        self.source = source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commentId = (try? c.decode(Int64.self, forKey: .commentId))
            ?? (try? c.decode(String.self, forKey: .commentId)).flatMap(Int64.init) ?? 0
        user = try? c.decode(User.self, forKey: .user)
        content = (try? c.decode(String.self, forKey: .content)) ?? ""
        time = (try? c.decode(Int64.self, forKey: .time)) ?? 0
        likedCount = (try? c.decode(Int.self, forKey: .likedCount)) ?? 0
        beReplied = (try? c.decode([Replied].self, forKey: .beReplied)) ?? []
    }
}

/// One page of song comments: the pinned hot list (first page only, as
/// served) plus the chronological list and its pagination state.
struct SongCommentsPage: Decodable {
    let hotComments: [SongComment]
    let comments: [SongComment]
    let total: Int
    let more: Bool

    private enum CodingKeys: String, CodingKey {
        case hotComments, comments, total, more
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hotComments = (try? c.decode([SongComment].self, forKey: .hotComments)) ?? []
        comments = (try? c.decode([SongComment].self, forKey: .comments)) ?? []
        total = (try? c.decode(Int.self, forKey: .total)) ?? comments.count
        more = (try? c.decode(Bool.self, forKey: .more)) ?? false
    }

    init(hotComments: [SongComment], comments: [SongComment], total: Int, more: Bool) {
        self.hotComments = hotComments
        self.comments = comments
        self.total = total
        self.more = more
    }
}

/// Aggregated-comment ordering (Beta9): 热门 = most liked first,
/// 最新 = newest first. Ties break deterministically.
enum CommentSortMode: String, CaseIterable {
    case hot
    case latest

    static func sorted(_ comments: [SongComment],
                       by mode: CommentSortMode) -> [SongComment] {
        switch mode {
        case .hot:
            return comments.sorted {
                if $0.likedCount != $1.likedCount {
                    return $0.likedCount > $1.likedCount
                }
                return $0.time > $1.time
            }
        case .latest:
            return comments.sorted {
                if $0.time != $1.time { return $0.time > $1.time }
                return $0.likedCount > $1.likedCount
            }
        }
    }

    /// Merges pages from several platforms, dropping duplicates
    /// (same source + id, e.g. NetEase hot ∩ latest).
    static func merged(_ existing: [SongComment],
                       adding new: [SongComment]) -> [SongComment] {
        var seen = Set(existing.map(\.id))
        return existing + new.filter { seen.insert($0.id).inserted }
    }
}
