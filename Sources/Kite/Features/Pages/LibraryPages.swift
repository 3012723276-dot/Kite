import SwiftUI

// MARK: - 最近播放

struct RecentsView: View {
    /// One merged row: NetEase / QQ音乐 / 汽水音乐 recent plays.
    /// `plays` is nil only for Soda rows whose payload carries no
    /// count — shown without a count, never invented.
    struct RecentRow: Identifiable {
        let track: Track
        let plays: Int?
        let platformID: String
        var playedAt: Date? = nil
        var id: Int { track.id }
    }

    @EnvironmentObject private var settings: SettingsManager
    @State private var records: [RecentRow] = []
    private enum Mode: String, CaseIterable, Identifiable {
        case latest, week, all
        var id: String { rawValue }
    }
    @State private var mode: Mode = .latest
    @State private var isLoading = true

    @EnvironmentObject private var account: AccountStore
    private let player = PlayerService.shared

    var body: some View {
        TrackListScrollView(trackIDs: records.map { $0.track.id }, style: .compact, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Picker("", selection: $mode) {
                        Text("最新播放").tag(Mode.latest)
                        Text("最近一周").tag(Mode.week)
                        Text("所有时间").tag(Mode.all)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 260)

                    Spacer()

                    Button {
                        player.play(tracks: records.map(\.track), source: .none,
                                    context: .recents,
                                    preserveTrackSources: true)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.pressable)
                    .disabled(records.isEmpty)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, 12)

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if records.isEmpty {
                    EmptyStateView(icon: "clock", title: "暂无播放记录")
                        .frame(minHeight: 300)
                }
            }
        } rows: { layout in
            recordList(layout: layout)
                .padding(.horizontal, Theme.Layout.contentInset - 10)
        } footer: {
            PlayerClearanceSpacer()
        }
        .navigationTitle(AppLanguageBundle.localizedString("最近播放"))
        .task(id: mode) {
            await load()
        }
    }

    @ViewBuilder
    private func recordList(layout: TrackListView.Layout) -> some View {
        switch layout {
        case .stack, .twoColumns:
            LazyVStack(spacing: 1) {
                ForEach(Array(records.enumerated()), id: \.element.id) { index, _ in recordRow(at: index) }
            }
        #if os(macOS)
        case .singleRow(let index):
            recordRow(at: index)
        #endif
        }
    }

    private func recordRow(at index: Int) -> some View {
        let record = records[index]
        let label = AggregatePlatformService.displayName(for: record.platformID)
        let trailing = record.plays.map {
            label + " · " + String(
                format: AppLanguageBundle.localizedString("%lld 次"), $0)
        } ?? label
        return TrackRow(
            track: record.track,
            index: index + 1,
            style: .compact,
            trailingText: trailing
        ) {
            player.play(tracks: records.map(\.track), source: .none,
                        startAt: record.track, context: .recents,
                        preserveTrackSources: true)
        }
    }

    /// Three platforms concurrently; a platform that is signed
    /// out or cannot answer contributes no rows instead of
    /// failing the page. 最新播放 aggregates 网易云/QQ音乐/
    /// 汽水音乐 by actual play time: QQ rows carry lastTime,
    /// Soda rows carry played-at / latest-first order, and
    /// NetEase (no timestamped recent API) comes from this
    /// device's listening events, which also cover Pinely plays
    /// not yet synced back. 最近一周/所有时间 keep the counted
    /// ranking. Counts are never invented.
    private func load() async {
        isLoading = records.isEmpty
        let mode = self.mode
        if mode == .latest {
            async let qq: [RecentRow] = {
                let rows = (try? await QQMusicClient.latestPlays()) ?? []
                return rows.map {
                    RecentRow(track: Track(platformRef: $0.ref),
                              plays: $0.plays,
                              platformID: $0.ref.platformID,
                              playedAt: $0.playedAt)
                }
            }()
            async let soda: [RecentRow] = {
                let rows = (try? await SodaMusicClient.latestPlays()) ?? []
                return rows.map {
                    RecentRow(track: Track(platformRef: $0.ref),
                              plays: $0.plays,
                              platformID: $0.ref.platformID,
                              playedAt: $0.playedAt)
                }
            }()
            let local: [RecentRow] = await MainActor.run {
                ListeningStatsStore.shared.events
                    .sorted { $0.date > $1.date }
                    .compactMap { event in
                        guard ["netease", "qqmusic", "qishui"]
                            .contains(event.platformKey),
                              let track = event.restoredTrack
                        else { return nil }
                        return RecentRow(track: track, plays: nil,
                                         platformID: event.platformKey,
                                         playedAt: event.date)
                    }
            }
            let merged = await qq + soda + local
            var seen = Set<Int>()
            records = merged.enumerated().sorted { a, b in
                switch (a.element.playedAt, b.element.playedAt) {
                case let (x?, y?):
                    return x == y ? a.offset < b.offset : x > y
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return a.offset < b.offset
                }
            }.map(\.element).filter { seen.insert($0.track.id).inserted }
            isLoading = false
            return
        }
        let week = mode == .week
        let uid = account.profile?.userId
        async let netease: [RecentRow] = {
            guard let uid,
                  let items = try? await NeteaseAPI.playRecords(
                      uid: uid, week: week) else { return [] }
            return items.map {
                RecentRow(track: $0.song, plays: $0.playCount,
                          platformID: "netease")
            }
        }()
        async let qq: [RecentRow] = {
            let rows = (try? await QQMusicClient.recentPlays(
                week: week)) ?? []
            return rows.map {
                RecentRow(track: Track(platformRef: $0.ref),
                          plays: $0.plays, platformID: $0.ref.platformID)
            }
        }()
        async let soda: [RecentRow] = {
            let rows = (try? await SodaMusicClient.recentPlays(
                week: week)) ?? []
            return rows.map {
                RecentRow(track: Track(platformRef: $0.ref),
                          plays: $0.plays, platformID: $0.ref.platformID)
            }
        }()
        let merged = await netease + qq + soda
        records = merged.enumerated().sorted { a, b in
            switch (a.element.plays, b.element.plays) {
            case let (x?, y?): return x == y ? a.offset < b.offset : x > y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.offset < b.offset
            }
        }.map(\.element)
        isLoading = false
    }
}

// MARK: - 音乐云盘

struct CloudView: View {
    @EnvironmentObject private var settings: SettingsManager
    @State private var items: [CloudSongItem] = []
    @State private var sizeInfo: String?
    @State private var isLoading = true

    private let player = PlayerService.shared

    var body: some View {
        let displayed = tracks
        TrackListScrollView(trackIDs: displayed.map(\.id), style: .compact, spacing: 16) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    if let sizeInfo {
                        Text(sizeInfo)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        player.play(tracks: tracks, source: .cloud, context: .cloud)
                    } label: {
                        Label("播放全部", systemImage: "play.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .buttonStyle(.pressable)
                    .disabled(items.isEmpty)
                }
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, 12)

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if items.isEmpty {
                    EmptyStateView(icon: "icloud", title: "云盘还没有歌曲",
                                   subtitle: "在网易云音乐客户端上传的歌曲会出现在这里")
                        .frame(minHeight: 300)
                }
            }
        } rows: { layout in
            TrackListView(tracks: displayed, style: .compact, source: .cloud, context: .cloud, layout: layout)
                .padding(.horizontal, Theme.Layout.contentInset - 10)
        } footer: {
            PlayerClearanceSpacer()
        }
        .navigationTitle(AppLanguageBundle.localizedString("音乐云盘"))
        .task {
            if items.isEmpty {
                await load()
            }
        }
    }

    private var tracks: [Track] {
        items.compactMap(\.simpleSong)
    }

    private func load() async {
        isLoading = items.isEmpty
        if let response = try? await NeteaseAPI.cloudSongs() {
            items = response.data ?? []
            if let size = response.size, let max = response.maxSize, max > 0 {
                let used = String(format: "%.1f", Double(size) / 1_073_741_824)
                let total = String(format: "%.0f", Double(max) / 1_073_741_824)
                sizeInfo = String(format: AppLanguageBundle.localizedString("已使用 %@ GB / %@ GB"), used, total)
            }
        }
        isLoading = false
    }
}
