import SwiftUI
#if os(macOS)
import AppKit
#endif

/// 听歌报告 (stage 2): listening time, play count and most-played
/// tracks/artists for the week / month / year / all time, from the local
/// `ListeningStatsStore`, with a shareable summary card.
struct ListeningReportView: View {
    @ObservedObject private var stats = ListeningStatsStore.shared
    @EnvironmentObject private var account: AccountStore

    @State private var period: ListeningStatsStore.Period = .week
    @State private var shareImageURL: URL?

    private var report: ListeningStatsStore.Report {
        stats.report(period: period)
    }

    var body: some View {
        List {
            Section {
                Picker("时间范围", selection: $period) {
                    ForEach(ListeningStatsStore.Period.allCases) { period in
                        Text(period.displayName).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }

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
                        ForEach(Array(report.topTracks.enumerated()), id: \.element.id) { index, track in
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
                    }
                }

                if !report.topArtists.isEmpty {
                    Section("常听歌手") {
                        ForEach(Array(report.topArtists.enumerated()), id: \.element.id) { index, artist in
                            HStack(spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(index < 3 ? Theme.accent : .secondary)
                                    .frame(width: 20)
                                Text(artist.name)
                                    .font(.system(size: 14))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(artist.plays) 次 · \(Self.durationText(artist.seconds))")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                }
            }

            Section {
                PlayerClearanceSpacer()
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("听歌报告")
        #if os(iOS)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let shareImageURL {
                    ShareLink(item: shareImageURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("分享听歌报告")
                }
            }
        }
        #endif
        .task(id: period) {
            stats.activate(scope: account.offlineScope)
            shareImageURL = Self.renderShareCard(period: period, report: report)
        }
        .onChange(of: stats.events.count) { _ in
            shareImageURL = Self.renderShareCard(period: period, report: report)
        }
    }

    static func durationText(_ seconds: Int) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 {
            return String(localized: "\(hours) 小时 \(minutes) 分钟")
        }
        if minutes > 0 {
            return String(localized: "\(minutes) 分钟")
        }
        return String(localized: "\(seconds) 秒")
    }

    /// Renders the share card to a PNG in the temporary directory so it
    /// can go through the system share sheet as a file.
    @MainActor
    private static func renderShareCard(period: ListeningStatsStore.Period,
                                        report: ListeningStatsStore.Report) -> URL? {
        guard report.playCount > 0 else { return nil }
        let renderer = ImageRenderer(
            content: ListeningReportShareCard(period: period, report: report)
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

/// The summary card shown at the top of the report and rendered for
/// sharing. Uses only Kite theme tokens.
struct ListeningReportShareCard: View {
    let period: ListeningStatsStore.Period
    let report: ListeningStatsStore.Report

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "chart.bar.fill")
                    .foregroundStyle(.white)
                Text("听歌报告 · \(period.displayName)")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text("Kite")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            Text(ListeningReportView.durationText(report.totalSeconds))
                .font(.system(size: 34, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)

            HStack(spacing: 24) {
                stat(value: "\(report.playCount)", label: "播放次数")
                stat(value: "\(report.distinctTracks)", label: "听过的歌曲")
                if let top = report.topArtists.first {
                    stat(value: top.name, label: "最常听的歌手")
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
                            .foregroundStyle(.white.opacity(0.75))
                        Text("\(top.name) · \(top.artistNames)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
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

    private func stat(value: String, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.75))
        }
    }
}
