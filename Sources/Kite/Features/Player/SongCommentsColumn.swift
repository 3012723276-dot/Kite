import SwiftUI

/// 歌曲评论 — read-only comment column for the current song (stage 2).
/// Presented as a right-side panel on iPad (via `RightPanel.comments`)
/// and as a sheet from the now-playing page on iPhone. Posting and
/// liking need write endpoints and are deliberately out of scope here.
struct SongCommentsColumn: View {
    /// Panel presentation gets the fixed column width and a close button;
    /// sheet presentation fills the sheet and relies on swipe-to-dismiss.
    var isPanel: Bool = false

    @EnvironmentObject private var player: PlayerService

    @State private var hotComments: [SongComment] = []
    @State private var comments: [SongComment] = []
    @State private var total = 0
    @State private var hasMore = false
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    /// Stage 5: platform track whose platform has no comment capability.
    @State private var noCommentCapability = false
    @State private var platformPage = 0

    private static let pageSize = 20

    private var track: Track? { player.currentTrack }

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
                           subtitle: "评论来自网易云音乐")
        } else if noCommentCapability {
            EmptyStateView(icon: "text.bubble", title: "该平台暂不支持评论",
                           subtitle: "启用支持评论的插件平台后可在这里查看")
        } else if track == nil {
            EmptyStateView(icon: "text.bubble", title: "暂无正在播放的歌曲")
        } else if isLoading && comments.isEmpty && hotComments.isEmpty {
            VStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("评论加载中…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, comments.isEmpty && hotComments.isEmpty {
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
        } else if comments.isEmpty && hotComments.isEmpty {
            EmptyStateView(icon: "text.bubble", title: "还没有评论",
                           subtitle: "来听这首歌的人还没有留下评论")
        } else {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !hotComments.isEmpty {
                        sectionLabel("热门评论")
                        ForEach(hotComments) { comment in
                            SongCommentRow(comment: comment)
                            Divider().opacity(0.25).padding(.leading, 58)
                        }
                    }
                    if !comments.isEmpty {
                        sectionLabel("最新评论")
                        ForEach(comments) { comment in
                            SongCommentRow(comment: comment)
                            Divider().opacity(0.25).padding(.leading, 58)
                        }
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

    private func sectionLabel(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 16)
            .padding(.bottom, 6)
    }

    // MARK: - Loading

    private func loadFirstPage() async {
        guard let track, !track.isLocal else {
            hotComments = []
            comments = []
            total = 0
            hasMore = false
            errorMessage = nil
            noCommentCapability = false
            return
        }
        isLoading = true
        errorMessage = nil
        noCommentCapability = false
        platformPage = 0
        defer { isLoading = false }
        // Stage 5: route by the track's platform.
        if let ref = track.platformRef {
            await loadPlatformComments(ref: ref, track: track, firstPage: true)
            return
        }
        do {
            let page = try await NeteaseAPI.songComments(id: track.id,
                                                         limit: Self.pageSize,
                                                         offset: 0)
            guard player.currentTrack?.id == track.id else { return }
            hotComments = page.hotComments
            comments = page.comments
            total = page.total
            hasMore = page.more
        } catch {
            guard player.currentTrack?.id == track.id else { return }
            errorMessage = error.localizedDescription
            RunLogStore.shared.log("歌曲评论加载失败（\(track.id)）：\(error.localizedDescription)",
                                   level: .warning, category: "comments")
        }
    }

    private func loadMore() async {
        guard let track, hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let ref = track.platformRef {
            platformPage += 1
            await loadPlatformComments(ref: ref, track: track, firstPage: false)
            return
        }
        do {
            let page = try await NeteaseAPI.songComments(id: track.id,
                                                         limit: Self.pageSize,
                                                         offset: comments.count)
            guard player.currentTrack?.id == track.id else { return }
            let known = Set(comments.map(\.commentId))
            comments.append(contentsOf: page.comments.filter { !known.contains($0.commentId) })
            total = page.total
            hasMore = page.more && !page.comments.isEmpty
        } catch {
            RunLogStore.shared.log("歌曲评论分页加载失败（\(track.id)）：\(error.localizedDescription)",
                                   level: .warning, category: "comments")
        }
    }
    /// QQ / plugin comments mapped onto the shared column. A nil result
    /// means the platform has no comment capability (empty state).
    private func loadPlatformComments(ref: PlatformTrackRef, track: Track,
                                      firstPage: Bool) async {
        do {
            let result = try await AggregatePlatformService.comments(
                ref: ref, page: platformPage, pageSize: Self.pageSize)
            guard player.currentTrack?.id == track.id else { return }
            guard let result else {
                noCommentCapability = true
                hotComments = []
                comments = []
                total = 0
                hasMore = false
                return
            }
            let mapped = result.comments.map { comment in
                SongComment(
                    commentId: Int64(comment.commentID) ?? Int64(truncatingIfNeeded: comment.commentID.hashValue),
                    nickname: comment.author,
                    avatarUrl: comment.avatarURL,
                    content: comment.content,
                    time: comment.timeMS ?? 0,
                    likedCount: comment.likedCount)
            }
            if firstPage {
                hotComments = []
                comments = mapped
            } else {
                let known = Set(comments.map(\.commentId))
                comments.append(contentsOf: mapped.filter { !known.contains($0.commentId) })
            }
            total = result.total
            hasMore = result.hasMore && !mapped.isEmpty
        } catch {
            guard player.currentTrack?.id == track.id else { return }
            if firstPage {
                errorMessage = error.localizedDescription
            }
            RunLogStore.shared.log(
                "平台评论加载失败（\(ref.platformID)）：\(error.localizedDescription)",
                level: .warning, category: "comments")
        }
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
