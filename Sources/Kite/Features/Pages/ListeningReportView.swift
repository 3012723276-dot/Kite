import SwiftUI
#if os(iOS)
import UniformTypeIdentifiers
#endif
#if os(macOS)
import AppKit
#endif

/// 听歌报告: listening time, play count and most-played tracks/artists
/// for the week / month / year / all time, with a shareable summary
/// card. On iPhone/iPad (Beta9) the report aggregates NetEase, QQ
/// Music and Soda Music: the headline card is the three-platform
/// total, each platform row shows its own listening time and play
/// count, and tapping a platform opens its most-played tracks.
/// QQ Music / Soda Music with synced data show synced + Kite's
/// local statistics, labelled 平台同步 + 本机统计 with the breakdown
/// disclosed on the detail page. NetEase synced data stands alone
/// (Kite playback already counts there); without sync a row is
/// local statistics only, labelled 本机统计.
/// macOS keeps the original single-source report.
struct ListeningReportView: View {
    @ObservedObject private var stats = ListeningStatsStore.shared
    @EnvironmentObject private var account: AccountStore
    #if os(iOS)
    @ObservedObject private var platformAccounts = PlatformAccountStore.shared
    @State private var synced: [String: ListeningStatsStore.Report] = [:]
    @State private var isSyncing = false
    @State private var showLogin = false
    @State private var statsExportURL: URL?
    @State private var showStatsImporter = false
    @State private var statsImportError: String?
    #endif

    @State private var period: ListeningStatsStore.Period = .week
    @State private var shareImageURL: URL?

    private var report: ListeningStatsStore.Report {
        #if os(iOS)
        ListeningReportSync.total(platforms)
        #else
        stats.report(period: period)
        #endif
    }

    #if os(iOS)
    private var signedInPlatforms: Set<String> {
        var result: Set<String> = []
        if account.isLoggedIn { result.insert("netease") }
        if platformAccounts.hasQQCookie { result.insert("qqmusic") }
        if platformAccounts.hasQishuiCookie { result.insert("qishui") }
        return result
    }

    private var platforms: [PlatformListening] {
        ListeningReportSync.combine(
            local: stats.platformReports(period: period),
            synced: synced,
            signedIn: signedInPlatforms)
    }
    #endif

    var body: some View {
        List {
            Section {
                Picker("时间范围", selection: $period) {
                    ForEach(ListeningStatsStore.Period.allCases) { period in
                        Text(Self.periodName(period)).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

            #if os(iOS)
            aggregatedSections
            #else
            legacySections
            #endif

            #if os(iOS)
            Section {
                if let statsExportURL {
                    ShareLink(item: statsExportURL) {
                        Label("导出本机统计备份", systemImage: "square.and.arrow.up")
                    }
                }
                Button {
                    showStatsImporter = true
                } label: {
                    Label("导入本机统计备份", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("本机统计备份")
            } footer: {
                Text("把这台设备上的本机听歌记录导出成备份文件，换设备后在新设备导入即可合并；重复导入同一文件不会重复计算。")
            }
            #endif

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("听歌报告")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isSyncing {
                    ProgressView()
                } else if let shareImageURL {
                    ShareLink(item: shareImageURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("分享听歌报告")
                }
            }
        }
        .sheet(isPresented: $showLogin) {
            LoginCenterView()
        }
        .fileImporter(isPresented: $showStatsImporter,
                      allowedContentTypes: Self.statsBackupContentTypes,
                      allowsMultipleSelection: false) { result in
            importStatsBackup(result)
        }
        .alert("导入失败", isPresented: Binding(
            get: { statsImportError != nil },
            set: { if !$0 { statsImportError = nil } }
        )) {
            Button("好", role: .cancel) { statsImportError = nil }
        } message: {
            Text(statsImportError ?? "")
        }
        #endif
        .task(id: period) {
            stats.activate(scope: account.offlineScope)
            #if os(iOS)
            await syncPlatforms()
            prepareStatsExport()
            #endif
            refreshShareCard()
        }
        .onChange(of: stats.events.count) { _ in
            refreshShareCard()
            #if os(iOS)
            prepareStatsExport()
            #endif
        }
        #if os(iOS)
        .onChange(of: signedInPlatforms) { _ in
            Task { await syncPlatforms() }
        }
        #endif
    }

    #if os(iOS)
    static var statsBackupContentTypes: [UTType] {
        var types: [UTType] = [.json]
        if let custom = UTType(filenameExtension: ListeningStatsBackup.fileExtension) {
            types.insert(custom, at: 0)
        }
        return types
    }

    private func prepareStatsExport() {
        guard !stats.events.isEmpty,
              let data = try? stats.exportBackup() else {
            statsExportURL = nil
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Kite本机听歌统计")
            .appendingPathExtension(ListeningStatsBackup.fileExtension)
        do {
            try data.write(to: url, options: .atomic)
            statsExportURL = url
        } catch {
            statsExportURL = nil
        }
    }

    private func importStatsBackup(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let added = try stats.importBackup(Data(contentsOf: url))
                prepareStatsExport()
                refreshShareCard()
                ToastCenter.shared.show(added > 0
                    ? String.localizedStringWithFormat(
                        AppLanguageBundle.localizedString(
                            "已导入 %lld 条本机听歌记录"), added)
                    : AppLanguageBundle.localizedString(
                        "备份里的记录都已存在，没有新增"))
            } catch {
                statsImportError = error.localizedDescription
            }
        case .failure(let error):
            if (error as? CocoaError)?.code != .userCancelled {
                statsImportError = error.localizedDescription
            }
        }
    }

    @ViewBuilder
    private var aggregatedSections: some View {
        if report.playCount == 0 && signedInPlatforms.isEmpty {
            Section {
                EmptyStateView(icon: "chart.bar", title: "这段时间还没有听歌记录",
                               subtitle: "播放一些音乐，报告会从这里开始统计")
                    .frame(minHeight: 220)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section {
                ListeningReportShareCard(period: period, report: report,
                                         platforms: platforms)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                ForEach(platforms) { platform in
                    platformRow(platform)
                }
            } header: {
                Text("各平台听歌时长")
            } footer: {
                Text("平台同步的时长按播放次数 × 歌曲长度估算；网易云音乐和 QQ音乐只显示平台同步（Pinely 播放已计入），汽水音乐再加上 Pinely 本机统计，合计为两者相加，本机播放若已同步到平台可能重复计算；同步不到的平台只显示本机统计。")
            }

            if !report.topTracks.isEmpty {
                Section("常听歌曲") {
                    ForEach(Array(report.topTracks.enumerated()),
                            id: \.element.id) { index, track in
                        RankedTrackRow(index: index, track: track,
                                       queue: report.topTracks)
                    }
                }
            }

            if !report.topArtists.isEmpty {
                Section("常听歌手") {
                    ForEach(Array(report.topArtists.enumerated()),
                            id: \.element.id) { index, artist in
                        RankedArtistRow(index: index, artist: artist)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func platformRow(_ platform: PlatformListening) -> some View {
        if !platform.isSignedIn && platform.report.playCount == 0
            && ["netease", "qqmusic", "qishui"].contains(platform.platform) {
            Button {
                showLogin = true
            } label: {
                platformRowLabel(platform, trailing: "未登录 · 去登录")
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                PlatformListeningDetailView(platform: platform,
                                            period: period)
            } label: {
                platformRowLabel(
                    platform,
                    trailing: Self.sourceLabel(platform.source))
            }
        }
    }

    private func platformRowLabel(_ platform: PlatformListening,
                                  trailing: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: Self.platformIcon(platform.platform))
                .font(.system(size: 17))
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(Self.platformName(platform.platform))
                    .font(.system(size: 15, weight: .semibold))
                Text(trailing)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(Self.durationText(platform.report.totalSeconds))
                    .font(.system(size: 15, weight: .semibold)
                        .monospacedDigit())
                Text("\(platform.report.playCount) 次")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func platformIcon(_ platform: String) -> String {
        switch platform {
        case "netease": return "music.note"
        case "qqmusic": return "q.circle.fill"
        case "qishui": return "drop.fill"
        case "plugin": return "puzzlepiece.extension.fill"
        default: return "folder.fill"
        }
    }

    static func sourceLabel(
        _ source: PlatformListening.Source
    ) -> LocalizedStringKey {
        switch source {
        case .synced: return "平台同步"
        case .local: return "本机统计"
        case .syncedPlusLocal: return "平台同步 + 本机统计"
        }
    }

    private func syncPlatforms() async {
        isSyncing = true
        synced = await ListeningReportSync.fetchSynced(
            period: period,
            neteaseUID: account.isLoggedIn ? account.profile?.userId : nil,
            qqSignedIn: platformAccounts.hasQQCookie,
            qishuiSignedIn: platformAccounts.hasQishuiCookie)
        isSyncing = false
        refreshShareCard()
    }
    #endif

    @ViewBuilder
    private var legacySections: some View {
        if report.playCount == 0 {
            Section {
                EmptyStateView(icon: "chart.bar", title: "这段时间还没有听歌记录",
                               subtitle: "播放一些音乐，报告会从这里开始统计")
                    .frame(minHeight: 220)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section {
                ListeningReportShareCard(period: period, report: report)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            if !report.topTracks.isEmpty {
                Section("常听歌曲") {
                    ForEach(Array(report.topTracks.enumerated()),
                            id: \.element.id) { index, track in
                        RankedTrackRow(index: index, track: track,
                                       queue: report.topTracks)
                    }
                }
            }

            if !report.topArtists.isEmpty {
                Section("常听歌手") {
                    ForEach(Array(report.topArtists.enumerated()),
                            id: \.element.id) { index, artist in
                        RankedArtistRow(index: index, artist: artist)
                    }
                }
            }
        }
    }

    private func refreshShareCard() {
        #if os(iOS)
        shareImageURL = Self.renderShareCard(period: period, report: report,
                                            platforms: platforms)
        #else
        shareImageURL = Self.renderShareCard(period: period, report: report)
        #endif
    }

    // Period / platform names and durations go through
    // AppLanguageBundle: plain localized-string lookups and the
    // models' displayName resolve against the system language and
    // ignore the in-app language choice, which left this page
    // Chinese under an English UI (Beta18).
    static func periodName(_ period: ListeningStatsStore.Period) -> String {
        switch period {
        case .week: return AppLanguageBundle.localizedString("本周")
        case .month: return AppLanguageBundle.localizedString("本月")
        case .year: return AppLanguageBundle.localizedString("今年")
        case .all: return AppLanguageBundle.localizedString("全部")
        }
    }

    static func platformName(_ platform: String) -> String {
        switch platform {
        case "netease": return AppLanguageBundle.localizedString("网易云音乐")
        case "qqmusic": return AppLanguageBundle.localizedString("QQ音乐")
        case "qishui": return AppLanguageBundle.localizedString("汽水音乐")
        case "plugin": return AppLanguageBundle.localizedString("插件")
        default: return AppLanguageBundle.localizedString("本地音乐")
        }
    }

    static func durationText(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return String.localizedStringWithFormat(
                AppLanguageBundle.localizedString("%lld 小时 %lld 分钟"),
                hours, minutes)
        }
        if minutes > 0 {
            return String.localizedStringWithFormat(
                AppLanguageBundle.localizedString("%lld 分钟"), minutes)
        }
        return String.localizedStringWithFormat(
            AppLanguageBundle.localizedString("%lld 秒"), seconds)
    }

    /// Renders the share card to a PNG in the temporary directory so it
    /// can go through the system share sheet as a file.
    @MainActor
    private static func renderShareCard(
        period: ListeningStatsStore.Period,
        report: ListeningStatsStore.Report,
        platforms: [PlatformListening] = []
    ) -> URL? {
        guard report.playCount > 0 else { return nil }
        let renderer = ImageRenderer(
            content: ListeningReportShareCard(period: period, report: report,
                                              platforms: platforms)
                .frame(width: 360)
        )
        renderer.scale = 3
        #if os(iOS)
        guard let image = renderer.uiImage,
              let data = image.pngData() else { return nil }
        #else
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else { return nil }
        #endif
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("kite-listening-report-\(period.rawValue).png")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

/// One ranked track row; tapping replays it within its ranked queue
/// when the stored metadata can rebuild the track.
struct RankedTrackRow: View {
    let index: Int
    let track: ListeningStatsStore.RankedTrack
    let queue: [ListeningStatsStore.RankedTrack]

    var body: some View {
        Button {
            play()
        } label: {
            HStack(spacing: 10) {
                Text("\(index + 1)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(index < 3 ? Theme.accent : .secondary)
                    .frame(width: 20)
                CachedAsyncImage(url: track.artworkURL?.resizedImageURL(80),
                                 animated: false)
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6,
                                                style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(track.name)
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(track.artistNames)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text("\(track.plays) 次")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(.plain)
        .disabled(track.track == nil)
    }

    private func play() {
        guard let start = track.track else { return }
        let tracks = queue.compactMap(\.track)
        PlayerService.shared.play(tracks: tracks, source: .none,
                                  startAt: start,
                                  preserveTrackSources: true)
    }
}

struct RankedArtistRow: View {
    let index: Int
    let artist: ListeningStatsStore.RankedArtist

    var body: some View {
        HStack(spacing: 10) {
            Text("\(index + 1)")
                .font(.system(size: 13, weight: .semibold).monospacedDigit())
                .foregroundStyle(index < 3 ? Theme.accent : .secondary)
                .frame(width: 20)
            Text(artist.name)
                .font(.system(size: 14))
                .lineLimit(1)
            Spacer()
            Text("\(artist.plays) 次 · \(ListeningReportView.durationText(artist.seconds))")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }
}

#if os(iOS)
/// One platform's slice of the report: its listening time, play
/// count, most-played tracks (tap to play) and artists.
struct PlatformListeningDetailView: View {
    let platform: PlatformListening
    let period: ListeningStatsStore.Period

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: ListeningReportView
                            .platformIcon(platform.platform))
                        Text("\(ListeningReportView.platformName(platform.platform)) · \(ListeningReportView.periodName(period))")
                            .font(.headline)
                        Spacer()
                        Text(ListeningReportView
                            .sourceLabel(platform.source))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(ListeningReportView.durationText(
                        platform.report.totalSeconds))
                        .font(.system(size: 30, weight: .bold)
                            .monospacedDigit())
                    Text("\(platform.report.playCount) 次播放 · \(platform.report.distinctTracks) 首歌曲")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if platform.source == .syncedPlusLocal,
                       let synced = platform.syncedReport,
                       let local = platform.localReport {
                        Text("平台同步 \(ListeningReportView.durationText(synced.totalSeconds)) · \(synced.playCount) 次")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text("本机统计 \(ListeningReportView.durationText(local.totalSeconds)) · \(local.playCount) 次")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text("合计为两者相加；本机播放若已同步到平台可能重复计算。平台同步时长按播放次数 × 歌曲长度估算")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else if platform.source == .synced {
                        Text("时长按播放次数 × 歌曲长度估算")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 4)
            }

            if platform.report.topTracks.isEmpty {
                Section {
                    EmptyStateView(
                        icon: "chart.bar",
                        title: "这段时间还没有听歌记录",
                        subtitle: platform.isSignedIn
                            ? "在这个平台播放一些音乐，报告会从这里开始统计"
                            : "登录后可同步这个平台的听歌数据")
                        .frame(minHeight: 180)
                        .listRowBackground(Color.clear)
                }
            } else {
                Section("常听歌曲") {
                    ForEach(Array(platform.report.topTracks.enumerated()),
                            id: \.element.id) { index, track in
                        RankedTrackRow(index: index, track: track,
                                       queue: platform.report.topTracks)
                    }
                }
            }

            if !platform.report.topArtists.isEmpty {
                Section("常听歌手") {
                    ForEach(Array(platform.report.topArtists.enumerated()),
                            id: \.element.id) { index, artist in
                        RankedArtistRow(index: index, artist: artist)
                    }
                }
            }

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle(ListeningReportView.platformName(platform.platform))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif

/// The summary card shown at the top of the report and rendered for
/// sharing. Uses only Kite theme tokens; foreground is `Theme.onAccent`
/// so it stays readable on the monochrome Beta9 accent in both modes.
struct ListeningReportShareCard: View {
    let period: ListeningStatsStore.Period
    let report: ListeningStatsStore.Report
    var platforms: [PlatformListening] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.fill")
                    .foregroundStyle(Theme.onAccent)
                Text("听歌报告 · \(ListeningReportView.periodName(period))")
                    .font(.headline)
                    .foregroundStyle(Theme.onAccent)
                Spacer()
                Text("Pinely")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.onAccent.opacity(0.85))
            }

            Text(ListeningReportView.durationText(report.totalSeconds))
                .font(.system(size: 34, weight: .bold).monospacedDigit())
                .foregroundStyle(Theme.onAccent)

            HStack(spacing: 24) {
                stat(value: "\(report.playCount)", label: AppLanguageBundle.localizedString("播放次数"))
                stat(value: "\(report.distinctTracks)", label: AppLanguageBundle.localizedString("听过的歌曲"))
                if let top = report.topArtists.first {
                    stat(value: top.name, label: AppLanguageBundle.localizedString("最常听的歌手"))
                }
            }

            let playedPlatforms = platforms.filter {
                $0.report.playCount > 0
            }
            if playedPlatforms.count > 1 {
                HStack(spacing: 16) {
                    ForEach(playedPlatforms) { platform in
                        stat(
                            value: ListeningReportView.durationText(
                                platform.report.totalSeconds),
                            label: ListeningReportView.platformName(platform.platform))
                    }
                }
            }

            if let top = report.topTracks.first {
                HStack(spacing: 10) {
                    CachedAsyncImage(url: top.artworkURL?.resizedImageURL(96),
                                     animated: false)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("最常听")
                            .font(.caption2)
                            .foregroundStyle(Theme.onAccent.opacity(0.75))
                        Text("\(top.name) · \(top.artistNames)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.onAccent)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text("\(top.plays) 次")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.onAccent.opacity(0.85))
                }
            }
        }
        .padding(18)
        .background(Theme.accentGradient,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.large,
                                         style: .continuous))
    }

    private func stat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(Theme.onAccent)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(Theme.onAccent.opacity(0.75))
        }
    }
}
