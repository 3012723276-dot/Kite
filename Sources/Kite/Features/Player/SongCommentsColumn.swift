import SwiftUI

/// 歌曲评论 — aggregated read-only comments (Beta9): the same song is
/// matched on NetEase / QQ Music / 汽水音乐 and their comments are
/// merged into one list, each row tagged with its source platform at
/// the bottom-right. 「热门」sorts by likes, 「最新」by time. A
/// platform that has no match or fails simply contributes nothing.
/// Presented as a right-side panel on iPad and a sheet on iPhone.
struct SongCommentsColumn: View {
    var isPanel: Bool = false

    @EnvironmentObject private var player: PlayerService

    @State private var allComments: [SongComment] = []
    @State private var sortMode: CommentSortMode = .hot
    @State private var total = 0
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    /// Matched same-song tracks per source, kept for pagination.
    @State private var matched: [PlaybackSourceID: Track] = [:]
    @State private var pages: [PlaybackSourceID: Int] = [:]
    @State private var exhausted: Set<PlaybackSourceID> = []

    private static let pageSize = 20
    private static let sources: [PlaybackSourceID] = [.netease, .qqmusic, .qishui]

    private var track: Track? { player.currentTrack }
    private var displayed: [SongComment] {
        CommentSortMode.sorted(allComments, by: sortMode)
    }
    private var hasMore: Bool {
        matched.keys.contains { !exhausted.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.3)
            content
        }
        .frame(width: isPanel ? 340 : nil)
        .frame(maxWidth: isPanel ? nil : .infinity, maxHeight: .infinity)
        .background(isPanel ? AnyShapeStyle(Material.regular) : AnyShapeStyle(Color.clear))
        .clipShape(RoundedRectangle(cornerRadius: isPanel ? Theme.Radius.panel : 0,
                                    style: .continuous))
        .overlay {
            if isPanel {
                RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                    .strokeBorder(.primary.opacity(0.06), lineWidth: 0.5)
            }
        }
        .task(id: track?.id) {
            await loadFirstPage()
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("歌曲评论")
                .font(.headline)
            if total > 0 {
                Text("\(total) 条")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("排序", selection: $sortMode) {
                Text("热门").tag(CommentSortMode.hot)
                Text("最新").tag(CommentSortMode.latest)
            }
            .pickerStyle(.segmented)
            .frame(width: 128)
            .labelsHidden()
            if isPanel {
                Button {
                    player.activePanel = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .background(.primary.opacity(0.06), in: Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("关闭评论")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private var content: some View {
        if let track, track.isLocal {
            EmptyStateView(icon: "text.bubble", title: "本地歌曲没有评论",
                           subtitle: "评论来自网易云音乐、QQ音乐与汽水音乐")
        } else if track == nil {
            EmptyStateView(icon: "text.bubble", title: "暂无正在播放的歌曲")
        } else if isLoading && allComments.isEmpty {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("评论加载中…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, allComments.isEmpty {
            VStack(spacing: 12) {
                EmptyStateView(icon: "wifi.exclamationmark", title: "评论加载失败",
                               subtitle: LocalizedStringKey(errorMessage))
                    .frame(minHeight: 180)
                Button("重试") {
                    Task { await loadFirstPage() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
            .padding(.bottom, 24)
        } else if allComments.isEmpty {
            EmptyStateView(icon: "text.bubble", title: "还没有评论",
                           subtitle: "来听这首歌的人还没有留下评论")
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(displayed) { comment in
                        SongCommentRow(comment: comment)
                        Divider().opacity(0.25).padding(.leading, 58)
                    }
                    if hasMore {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            HStack(spacing: 8) {
                                if isLoadingMore {
                                    ProgressView().controlSize(.small)
                                }
                                Text(isLoadingMore ? "加载中…" : "加载更多评论")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Theme.accent)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoadingMore)
                    }
                    PlayerClearanceSpacer()
                }
                .padding(.horizontal, 16)
            }
            .refreshable {
                await loadFirstPage()
            }
        }
    }

    // MARK: - Loading (aggregated across platforms)

    private func loadFirstPage() async {
        guard let track, !track.isLocal else {
            allComments = []
            total = 0
            errorMessage = nil
            matched = [:]
            pages = [:]
            exhausted = []
            return
        }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        // Match the same song on each platform concurrently; the
        // track's own platform matches itself without a search.
        var found: [PlaybackSourceID: Track] = [:]
        await withTaskGroup(of: (PlaybackSourceID, Track?).self) { group in
            for source in Self.sources {
                group.addTask { @MainActor in
                    (source, await PlaybackSourceMatcher.match(track, on: source))
                }
            }
            for await (source, match) in group {
                if let match { found[source] = match }
            }
        }
        // A cancelled refresh (pull-to-refresh superseded, sheet
        // dismissed, track changed) must not wipe what's on screen.
        guard !Task.isCancelled, player.currentTrack?.id == track.id else { return }
        matched = found
        pages = [:]
        exhausted = Set(Self.sources.filter { found[$0] == nil })
        // Keep existing comments visible until the new first page
        // actually lands; fetchPages replaces them on success.
        await fetchPages(track: track, firstPage: true)
    }

    private func loadMore() async {
        guard let track, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        await fetchPages(track: track, firstPage: false)
    }

    /// Fetches the next page from every not-yet-exhausted source and
    /// merges. One platform failing never sinks the others; an error
    /// surfaces only when nothing at all came back on the first page.
    /// Cancellation (refresh superseded, sheet dismissed, track
    /// changed) is not a load failure and must never surface as one.
    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return true
        }
        return false
    }

    private func fetchPages(track: Track, firstPage: Bool) async {
        var collected: [SongComment] = []
        var failures: [String] = []
        var collectedTotal = 0
        var cancelled = false
        for source in Self.sources where !exhausted.contains(source) {
            guard let matchedTrack = matched[source] else { continue }
            if Task.isCancelled { cancelled = true; break }
            let page = pages[source, default: 0]
            do {
                let (comments, sourceTotal, more) = try await fetch(
                    source: source, matchedTrack: matchedTrack, page: page)
                collected.append(contentsOf: comments)
                if firstPage { collectedTotal += sourceTotal }
                pages[source] = page + 1
                if !more || comments.isEmpty { exhausted.insert(source) }
            } catch {
                if Self.isCancellation(error) {
                    // Silently stop: keep existing comments, don't
                    // mark the source exhausted, don't show an error.
                    cancelled = true
                    break
                }
                exhausted.insert(source)
                failures.append(error.localizedDescription)
                RunLogStore.shared.log(
                    "评论聚合：\(source.rawValue) 加载失败：\(error.localizedDescription)",
                    level: .warning, category: "comments")
            }
        }
        guard !cancelled, !Task.isCancelled,
              player.currentTrack?.id == track.id else { return }
        if firstPage {
            total = collectedTotal
            allComments = CommentSortMode.merged([], adding: collected)
        } else {
            allComments = CommentSortMode.merged(allComments, adding: collected)
        }
        if firstPage, allComments.isEmpty, let failure = failures.first {
            errorMessage = failure
        }
    }

    private func fetch(source: PlaybackSourceID, matchedTrack: Track,
                       page: Int) async throws -> ([SongComment], Int, Bool) {
        switch source {
        case .netease:
            let result = try await NeteaseAPI.songComments(
                id: matchedTrack.id, limit: Self.pageSize,
                offset: page * Self.pageSize)
            var comments = result.comments
            if page == 0 { comments = result.hotComments + comments }
            return (comments, result.total, result.more)
        case .qqmusic:
            guard let ref = matchedTrack.platformRef,
                  let songID = ref.extra?["songID"] else {
                return ([], 0, false)
            }
            let result = try await QQMusicClient.comments(
                songID: songID, page: page, pageSize: Self.pageSize)
            return (result.comments.map { map($0, source: "qqmusic") },
                    result.total, result.hasMore)
        case .qishui:
            guard let ref = matchedTrack.platformRef,
                  let result = await SodaMusicClient.comments(
                    trackID: ref.trackID, page: page,
                    pageSize: Self.pageSize) else {
                return ([], 0, false)
            }
            return (result.comments.map { map($0, source: "qishui") },
                    result.total, result.hasMore)
        case .plugin:
            return ([], 0, false)
        }
    }

    private func map(_ comment: PlatformComment,
                     source: String) -> SongComment {
        SongComment(
            commentId: Int64(comment.commentID)
                ?? Int64(truncatingIfNeeded: comment.commentID.hashValue),
            nickname: comment.author,
            avatarUrl: comment.avatarURL,
            content: comment.content,
            time: comment.timeMS ?? 0,
            likedCount: comment.likedCount,
            source: source)
    }
}

private struct SongCommentRow: View {
    let comment: SongComment

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            CachedAsyncImage(url: comment.user?.avatarUrl?.resizedImageURL(64),
                             animated: false)
                .frame(width: 32, height: 32)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(comment.user?.nickname ?? String(localized: "网易云用户"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(Self.relativeDate(comment.date))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: 0)
                    if comment.likedCount > 0 {
                        Label("\(comment.likedCount)", systemImage: "hand.thumbsup")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }
                if let replied = comment.beReplied.first,
                   let content = replied.content, !content.isEmpty {
                    Text("回复 \(replied.user?.nickname ?? "")：\(content)")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.small,
                                                         style: .continuous))
                }
                Text(comment.content)
                    .font(.system(size: 13.5))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Spacer()
                    Text(comment.sourceDisplayName)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 10)
    }

    private static func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}
