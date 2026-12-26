#if os(iOS)
import Combine
import AVFoundation
import Foundation

enum RepeatMode: String, CaseIterable {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// Where the current queue came from — used for scrobbling and UI affordances.
enum PlaySource: Codable, Equatable {
    case playlist(Int)
    case album(Int)
    case artist(Int)
    case daily
    case cloud
    case none

    var sourceID: Int {
        switch self {
        case .playlist(let id), .album(let id), .artist(let id): return id
        default: return 0
        }
    }
}

/// Where playback started from — listed under "Recently Played" in the Dock
/// menu, where picking one reloads it and starts playing again.
///
/// This is deliberately separate from `PlaySource`: heartbeat mode plays out
/// of the liked-songs playlist for scrobbling purposes, but as a *place* it is
/// its own thing, and the recents page has no source at all.
struct PlayContext: Codable, Hashable {
    enum Kind: String, Codable {
        /// Reloaded by id.
        case playlist, album, artist
        /// Fixed per-account entry points, each reloaded from its own API.
        case daily, cloud, recents, heartbeat, fm
    }

    let kind: Kind
    /// Zero for the fixed entry points, which have no id of their own.
    let id: Int
    let name: String

    static func playlist(id: Int, name: String) -> PlayContext {
        .init(kind: .playlist, id: id, name: name)
    }

    static func album(id: Int, name: String) -> PlayContext {
        .init(kind: .album, id: id, name: name)
    }

    static func artist(id: Int, name: String) -> PlayContext {
        .init(kind: .artist, id: id, name: name)
    }

    static var daily: PlayContext { .init(kind: .daily, id: 0, name: String(localized: "每日推荐")) }
    static var cloud: PlayContext { .init(kind: .cloud, id: 0, name: String(localized: "音乐云盘")) }
    static var recents: PlayContext { .init(kind: .recents, id: 0, name: String(localized: "最近播放")) }
    static var heartbeat: PlayContext { .init(kind: .heartbeat, id: 0, name: String(localized: "心动模式")) }
    static var fm: PlayContext { .init(kind: .fm, id: 0, name: String(localized: "私人漫游")) }

    /// Identity is the place, not its current title — a renamed playlist is
    /// still the same entry in the recents list.
    static func == (lhs: PlayContext, rhs: PlayContext) -> Bool {
        lhs.kind == rhs.kind && lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(id)
    }
}

enum RightPanel {
    case lyrics, queue
    /// Song comments (stage 2, iOS/iPad only; the macOS PlayerService
    /// keeps its own two-case enum).
    case comments
}

/// The playback engine: queue, shuffle/repeat, personal FM, URL resolution,
/// lyrics, scrobbling. Modeled on YesPlayMusic's Player class, backed by AVPlayer.
/// High-frequency playback position, isolated so per-tick updates only
/// re-render the scrubbers/lyrics that observe it — not every view holding
/// the PlayerService.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var progress: TimeInterval = 0
}

/// Which lyric line is current.
///
/// Every lyric view used to derive this itself, which meant observing the clock
/// and re-rendering on every tick just to discover the line hadn't changed —
/// and for the now-playing page, whose body is the whole immersive layout, that
/// was five full re-evaluations a second. Computing it once here and publishing
/// only on a change turns that into one re-render per lyric line.
@MainActor
final class LyricsCursor: ObservableObject {
    @Published var activeIndex: Int?
}

@MainActor
final class PlayerService: ObservableObject {
    static let shared = PlayerService()

    // MARK: - Observable state

    @Published private(set) var queue: [Track] = []
    @Published private(set) var shuffledQueue: [Track] = []
    @Published private(set) var playNextList: [Track] = []
    @Published private(set) var currentIndex = -1
    @Published private(set) var currentTrack: Track?
    private var playbackAccountID: Int?
    @Published private(set) var source: PlaySource = .none
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var servedQuality: String?
    @Published private(set) var unblockSource: String?
    /// Beta8: which 播放源 is serving the current track (nil for
    /// local files). Drives the player menu's checked row and the
    /// quality names.
    @Published private(set) var currentPlaybackSource: PlaybackSourceID?
    /// Beta8 explicit-link queue marker, kept for call-site
    /// compatibility. Beta18 原平台优先 applies to every
    /// queue now, so resolution no longer branches on it.
    private var preserveTrackSources = false
    @Published private(set) var isTrial = false
    let clock = PlaybackClock()
    let lyricsCursor = LyricsCursor()
    let sleepTimer = SleepTimer()
    /// Passthrough to the clock so existing `progress` reads/writes keep working.
    var progress: TimeInterval {
        get { clock.progress }
        set { clock.progress = newValue }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "player.repeat") }
    }

    @Published private(set) var shuffleEnabled = false
    @Published var volume: Float = 1 {
        didSet {
            engine.volume = volume
            UserDefaults.standard.set(volume, forKey: "player.volume")
        }
    }

    @Published private(set) var isFMMode = false
    @Published private(set) var fmUpcoming: [Track] = []
    /// Where playback was most recently started from, newest first —
    /// surfaced as "Recently Played" in the Dock menu.
    @Published private(set) var recentContexts: [PlayContext] = []
    @Published private(set) var lyrics: ParsedLyrics?
    @Published var activePanel: RightPanel?
    @Published var showNowPlaying = false

    /// The list the player is walking through (shuffled or ordered).
    var activeQueue: [Track] { shuffleEnabled ? shuffledQueue : queue }

    var upcomingTracks: [Track] {
        guard !activeQueue.isEmpty, currentIndex >= 0 else { return playNextList }
        let rest = activeQueue.suffix(from: min(currentIndex + 1, activeQueue.count))
        return playNextList + Array(rest.prefix(200))
    }

    var hasCurrentTrack: Bool { currentTrack != nil }

    // MARK: - Engine

    private let engine = AVPlayer()
    private var lastPlaybackCheckpoint = ContinuousClock.now

    /// Live playback position straight from the player, for smooth per-frame
    /// karaoke highlighting (the published `progress` is intentionally coarse).
    var livePlaybackTime: TimeInterval {
        let t = engine.currentTime().seconds
        return t.isFinite ? t : progress
    }
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?
    private var audioResourceLoader: CachingAudioResourceLoader?
    private var pendingAudioResourceLoader: CachingAudioResourceLoader?
    private var audioCacheLease: UUID?
    private var statusObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    /// Ticket for the current track switch; see TrackSwitchGate.
    /// Async resolve/lyrics work for an older ticket must not land.
    private var switchGate = TrackSwitchGate()
    private var resolveGeneration: Int { switchGate.generation }
    /// Same idea for roaming advances: concurrent fmAdvance calls
    /// (rapid 下一首 taps, auto-advance racing a manual skip) settle
    /// on the last one instead of whichever fetch finishes last.
    private var fmAdvanceGate = TrackSwitchGate()
    /// Beta9 切歌加速：the in-flight resolve / lyrics work for the
    /// current track. Kept so a rapid skip cancels the superseded
    /// track's network requests instead of leaving them competing
    /// with the new track's for bandwidth (the generation guard
    /// already kept their results from landing; it did not stop
    /// the requests themselves).
    private var resolveTask: Task<Void, Never>?
    private var lyricsTask: Task<Void, Never>?
    /// Next-track resolution prefetch (match + stream URL), and the
    /// short-lived URL cache it fills. Stream URLs are signed and
    /// expire, so entries are only trusted for ten minutes.
    private var prefetchTask: Task<Void, Never>?
    private var prefetchedURLs: [String: (url: URL,
                                           servedQuality: String?,
                                           durationMS: Int?,
                                           at: Date)] = [:]
    private var consecutiveFailures = 0
    private var attemptedUnblockSources: Set<AudioSourceID> = []
    private var currentUnblockSourceID: AudioSourceID?
    /// Stage 4: plugin audio sources already tried for this track, and
    /// the plugin serving the current item (for failure fall-through).
    private var attemptedPluginSourceIDs: Set<String> = []
    private var currentPluginSourceID: String?
    /// The resolve generation that already spent its one reload after a
    /// failed item, so a reload that fails too gives up instead of looping.
    private var itemRetryGeneration: Int?
    /// Set when a failure skips to the next song, so that skip keeps counting
    /// toward the stop after five in a row instead of resetting it.
    private var advancingAfterFailure = false
    private var scrobbled = false
    private var startScrobbled = false

    // MARK: - Offline playback (downloads)

    /// The song that could not play because it is not on this device.
    @Published var offlineIssue: OfflinePlaybackIssue?
    /// Held while the player item reads a downloaded file, so the download
    /// cannot be deleted from under it.
    private var offlinePlaybackLease: OfflinePlaybackLease?
    private var offlineScan: Task<Void, Never>?
    private var offlineScanID = UUID()
    private var networkState = DownloadNetworkState.unknown
    private var networkObservation: AnyCancellable?
    private var offlineActivatedScope: String?
    /// Set by an automatic advance and consumed by `startPlaying`: a song that
    /// turns out to be missing offline is skipped rather than reported.
    private var pendingAutoAdvance = false
    private var currentWasAdvanced = false

    // MARK: - Queue prefetch (song cache)

    /// Fills the cache with the next few songs while the network is free.
    private let queuePrefetcher = QueuePrefetcher()
    private var prefetchObservations: Set<AnyCancellable> = []
    private var prefetchUpdateScheduled = false

    private enum ResolvedURLLoadResult {
        case loaded
        case superseded
    }

    private init() {
        engine.actionAtItemEnd = .pause
        sleepTimer.onDeadlineReached = { [weak self] in
            self?.pause()
        }
        volume = UserDefaults.standard.object(forKey: "player.volume") as? Float ?? 0.8
        engine.volume = volume
        repeatMode = UserDefaults.standard.string(forKey: "player.repeat")
            .flatMap(RepeatMode.init) ?? .off

        #if os(iOS)
        Self.activateAudioSession()

        // Resume after interruptions (phone calls, WeChat voice messages, …).
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                self?.handleAudioInterruption(note)
            }
        }
        // Pause when the output route disappears (headphones unplugged).
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self,
                      let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
                else { return }
                if reason == .oldDeviceUnavailable, self.isPlaying {
                    self.pause()
                } else if reason == .newDeviceAvailable, self.isPlaying {
                    // Beta22 后台没声：切后台/换输出后会话可能
                    // 已被系统停掉，isPlaying 还是 true 但没声。
                    Self.activateAudioSession()
                    self.engine.play()
                }
            }
        }
        #endif

        timeObserver = engine.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }

                // Lyrics need this cadence to stay in sync; the cursor itself
                // only publishes when the line actually changes.
                self.updateLyricsCursor(at: seconds)

                // The scrubber does not. Publishing the position every tick
                // re-renders it — and SwiftUI rebuilds the display list for the
                // whole tree each time — to move the thumb a fraction of a
                // pixel. Half a second is still smoother than the eye needs.
                if abs(seconds - self.progress) > 0.45 {
                    self.progress = seconds
                    NowPlayingManager.shared.updateElapsed(seconds, rate: self.isPlaying ? 1 : 0)
                }
                if self.isPlaying, self.lastPlaybackCheckpoint.duration(to: .now) >= .seconds(20) {
                    self.persistState()
                }
            }
        }

        statusObservation = engine.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                self?.isBuffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
            }
        }

        NowPlayingManager.shared.attach(to: self)
        offlineActivatedScope = AccountStore.shared.offlineScope
        networkObservation = DownloadManager.shared.$network.removeDuplicates().sink { [weak self] network in
            self?.networkState = network
        }
        observePrefetchInputs()
        // The cache keeps its default limit until something writes to it, and
        // trims to that on every release; a cache-only session must not lose
        // songs on the way.
        if SettingsManager.shared.enableAudioCache {
            Task { try? await AudioCache.shared.enforce(maximumSizeMB: await SettingsManager.shared.effectiveAudioCacheSizeMB()) }
        }
        restoreState()
    }

    /// Set while the user drags the seek bar so the time observer doesn't fight the thumb.
    var isScrubbing = false

    #if os(iOS)
    private var wasPlayingBeforeInterruption = false

    /// Beta22 后台没声：会话只在 init 激活过一次。切后台、
    /// 来电/语音打断、别的 App 抢会话之后，AVAudioSession
    /// 可能已 inactive，engine.play() 照样调用、界面显示
    /// 播放中，就是没声音。每次真正出声前都重新激活。
    static func activateAudioSession() {
        do {
            try AVAudioSession.sharedInstance().setCategory(
                .playback, mode: .default,
                policy: .longFormAudio, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            RunLogStore.shared.log(
                "音频会话激活失败：\(error.localizedDescription)",
                level: .warning, category: "player")
        }
    }

    private func handleAudioInterruption(_ note: Notification) {
        guard let typeValue = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }
        switch type {
        case .began:
            wasPlayingBeforeInterruption = isPlaying
            if isPlaying {
                // The system already silenced us; sync our state and UI.
                isPlaying = false
                NowPlayingManager.shared.updateElapsed(progress, rate: 0)
                persistState()
            }
        case .ended:
            let optionsValue = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
            // Beta22: shouldResume 不是每次都给（切后台被
            // 其他 App 抢会话时经常没有），此前直接 return，
            // 回来就是播放中没声音。打断前在播就恢复。
            guard wasPlayingBeforeInterruption else { return }
            _ = options
            wasPlayingBeforeInterruption = false
            Self.activateAudioSession()
            engine.play()
            isPlaying = true
            NowPlayingManager.shared.updateElapsed(progress, rate: 1)
        @unknown default:
            break
        }
    }
    #endif

    // MARK: - Entry points

    /// - Parameter context: the place these tracks came from. Supplying it
    ///   lists that place in the Dock menu's recently played section; callers
    ///   playing an ad-hoc selection (search results, a single track) omit it.
    func play(tracks: [Track], source: PlaySource, startAt track: Track? = nil,
              context: PlayContext? = nil,
              preserveTrackSources: Bool = false) {
        guard !tracks.isEmpty else { return }
        // 新队列清除手动钉选，回各歌原平台。
        SettingsManager.shared.preferredPlaybackSource = nil
        if let context { recordRecent(context) }
        isFMMode = false
        self.preserveTrackSources = preserveTrackSources
        queue = tracks
        self.source = source
        playNextList.removeAll()
        let startTrack = track ?? tracks[0]
        if shuffleEnabled {
            reshuffle(keeping: startTrack)
            currentIndex = 0
        } else {
            currentIndex = tracks.firstIndex(where: { $0.id == startTrack.id }) ?? 0
        }
        startPlaying(activeQueue[currentIndex])
    }

    func playTrack(_ track: Track) {
        if let idx = activeQueue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            startPlaying(track)
        } else {
            play(tracks: [track], source: .none)
        }
    }

    /// Beta8: manual 播放源 switch from the player menu. Pins the
    /// source (persisted, ahead of the order) and restarts the
    /// current song from the matched track on that platform —
    /// that track's own source is the chosen one, so it plays
    /// there. Beta18: subsequent queue tracks go back to
    /// their own platform first （不要跳）; the pin only orders
    /// the last-resort cross-platform fallback.
    func switchPlaybackSource(to source: PlaybackSourceID,
                              matchedTrack: Track) {
        SettingsManager.shared.preferredPlaybackSource = source
        preserveTrackSources = false
        startPlaying(matchedTrack)
    }

    /// Insert a track right after the current one.
    func addToPlayNext(_ track: Track, playNow: Bool = false) {
        playNextList.append(track)
        if playNow || currentTrack == nil {
            advanceToNext(userInitiated: true)
        } else {
            ToastCenter.shared.show(String(localized: "已添加到下一首播放"))
            prefetchNextTrack()
        }
    }

    func togglePlayPause() {
        guard let track = currentTrack else { return }
        if isPlaying {
            pause()
            return
        } else if engine.currentItem == nil {
            // Restored session: re-resolve the source.
            startPlaying(track, resumeAt: progress)
            return
        } else {
            Self.activateAudioSession()
            engine.play()
            isPlaying = true
            scrobbleStartIfNeeded()
        }
        NowPlayingManager.shared.updateElapsed(progress, rate: isPlaying ? 1 : 0)
    }

    func pause() {
        engine.pause()
        isPlaying = false
        AudioSpectrum.shared.reset()
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
        persistState()
    }

    func next() {
        advanceToNext(userInitiated: true)
    }

    func previous() {
        if isFMMode { return }
        if progress > 4 || activeQueue.isEmpty {
            seek(to: 0)
            return
        }
        var idx = currentIndex - 1
        if idx < 0 {
            guard repeatMode == .all else {
                seek(to: 0)
                return
            }
            idx = activeQueue.count - 1
        }
        currentIndex = idx
        startPlaying(activeQueue[idx])
    }

    /// Recomputes the current lyric line, publishing only on a change.
    /// The lead makes a line light up just before it is sung.
    private func updateLyricsCursor(at seconds: TimeInterval) {
        let index = lyrics?.activeIndex(at: seconds + 0.2)
        if index != lyricsCursor.activeIndex {
            lyricsCursor.activeIndex = index
        }
    }

    func seek(to seconds: TimeInterval, completion: (@MainActor () -> Void)? = nil) {
        progress = seconds
        updateLyricsCursor(at: seconds)
        engine.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            guard let completion else { return }
            Task { @MainActor in completion() }
        }
        NowPlayingManager.shared.updateElapsed(seconds, rate: isPlaying ? 1 : 0)
        persistState()
    }

    func toggleShuffle() {
        guard !isFMMode else { return }
        shuffleEnabled.toggle()
        guard let current = currentTrack else { return }
        if shuffleEnabled {
            reshuffle(keeping: current)
            currentIndex = 0
        } else {
            currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
    }

    func cycleRepeatMode() {
        guard !isFMMode else { return }
        repeatMode = repeatMode.next
    }

    /// Single-button mode cycle for the iOS minimal transport row:
    /// sequential → loop all → loop one → shuffle → sequential.
    func cyclePlaybackMode() {
        guard !isFMMode else { return }
        if shuffleEnabled {
            toggleShuffle()
            repeatMode = .off
        } else {
            switch repeatMode {
            case .off:
                repeatMode = .all
            case .all:
                repeatMode = .one
            case .one:
                repeatMode = .off
                toggleShuffle()
            }
        }
    }

    /// Jump to a track in the upcoming list (queue panel click).
    func jumpTo(_ track: Track) {
        if let nextIdx = playNextList.firstIndex(where: { $0.id == track.id }) {
            playNextList.removeSubrange(0...nextIdx)
            startPlaying(track)
            return
        }
        if let idx = activeQueue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            startPlaying(track)
        }
    }

    func removeFromUpcoming(_ track: Track) {
        if let idx = playNextList.firstIndex(where: { $0.id == track.id }) {
            playNextList.remove(at: idx)
            return
        }
        if let idx = queue.firstIndex(where: { $0.id == track.id }), idx != currentIndex || shuffleEnabled {
            queue.remove(at: idx)
        }
        if let idx = shuffledQueue.firstIndex(where: { $0.id == track.id }) {
            shuffledQueue.remove(at: idx)
        }
    }

    /// Queue rows carry their occurrence, so a repeated song selects the row
    /// the listener clicked rather than its first occurrence.
    func jumpToUpcoming(at index: Int, matching trackID: Int) {
        guard let selected = upcomingCandidate(at: index, matching: trackID) else { return }
        switch selected.origin {
        case .inserted(let offset):
            playNextList.removeSubrange(0...offset)
        case .queue(let offset):
            if !playNextList.isEmpty { playNextList.removeAll() }
            currentIndex = offset
        case .fm: return
        }
        startPlaying(selected.track)
    }

    /// Removes the row itself: a repeated song leaves the occurrence the
    /// listener chose, not its first one, so the current index stays put.
    func removeUpcoming(at index: Int, matching trackID: Int) {
        guard let selected = upcomingCandidate(at: index, matching: trackID) else { return }
        switch selected.origin {
        case .inserted(let offset): playNextList.remove(at: offset)
        case .queue(let offset): removeQueueRow(at: offset, trackID: selected.track.id)
        case .fm: return
        }
    }

    /// The row sits after the current index in the active order; the other
    /// order drops one copy of the same song so both stay the same length.
    private func removeQueueRow(at offset: Int, trackID: Int) {
        if shuffleEnabled {
            shuffledQueue.remove(at: offset)
            if let idx = queue.firstIndex(where: { $0.id == trackID }) { queue.remove(at: idx) }
        } else {
            queue.remove(at: offset)
            if let idx = shuffledQueue.firstIndex(where: { $0.id == trackID }) { shuffledQueue.remove(at: idx) }
        }
    }

    /// The row at `index` of `upcomingTracks`, if it still shows `trackID`.
    private func upcomingCandidate(at index: Int, matching trackID: Int) -> PlaybackQueueCandidate? {
        let candidates = PlaybackQueuePlan.next(queue: activeQueue, currentIndex: currentIndex, inserted: playNextList,
                                                fm: [], isFM: false, repeatAll: false, limit: max(0, index + 1))
        guard candidates.indices.contains(index), candidates[index].track.id == trackID else { return nil }
        return candidates[index]
    }

    // MARK: - Personal FM

    /// Roaming source/mode currently feeding FM (Beta10: NetEase or
    /// Soda, each with its own native mode; see Roaming.swift).
    private(set) var fmPreferences = RoamingPreferences.load()

    func startFM() {
        guard !isFMMode || !isPlaying else { return }
        recordRecent(.fm)
        fmPreferences = RoamingPreferences.load()
        // Soda tracks must keep their platform link; NetEase tracks
        // follow the normal playback-source routing.
        preserveTrackSources = fmPreferences.source == .soda
        isFMMode = true
        shuffleEnabled = false
        repeatMode = .off
        queue = []
        shuffledQueue = []
        playNextList = []
        currentIndex = -1
        source = .none
        stopCurrentItemImmediately()
        Task { await fmAdvance() }
    }

    func fmNext() {
        guard isFMMode else { return }
        stopCurrentItemImmediately()
        Task { await fmAdvance() }
    }

    func fmTrash() {
        guard isFMMode, let track = currentTrack else { return }
        let isNetease = fmPreferences.source == .netease
        stopCurrentItemImmediately()
        Task {
            await fmAdvance()
            // Only NetEase has a trash endpoint; Soda roaming just
            // moves on to the next song.
            if isNetease {
                try? await NeteaseAPI.fmTrash(id: track.id)
            }
        }
    }

    /// Re-read the persisted roaming source/mode (the roaming page
    /// changed it). While roaming is playing, the upcoming batch is
    /// dropped and the next song comes from the new source/mode;
    /// when not roaming this only updates the remembered state.
    func applyRoamingPreferences() {
        fmPreferences = RoamingPreferences.load()
        preserveTrackSources = fmPreferences.source == .soda
        guard isFMMode else { return }
        fmUpcoming = []
        stopCurrentItemImmediately()
        Task { await fmAdvance() }
    }

    /// One roaming batch from the current source in its own mode.
    private func fetchFMBatch() async throws -> [Track] {
        switch fmPreferences.source {
        case .netease:
            return try await NeteaseAPI.personalFM(
                mode: fmPreferences.neteaseMode.rawValue)
        case .soda:
            return try await SodaMusicClient.roamingTracks(
                mode: fmPreferences.sodaMode)
        }
    }

    private func fmAdvance() async {
        let ticket = fmAdvanceGate.begin()
        if usesOfflineQueue {
            advanceOffline()
            return
        }
        if fmUpcoming.isEmpty {
            for attempt in 0..<3 {
                if let tracks = try? await fetchFMBatch(), !tracks.isEmpty {
                    // A newer advance (or source switch) superseded
                    // this fetch; its batch may be from the old
                    // source/mode and must not be queued or played.
                    guard fmAdvanceGate.isCurrent(ticket) else { return }
                    fmUpcoming = tracks
                    break
                }
                if attempt == 2 {
                    ToastCenter.shared.show(String(localized: "获取私人漫游数据失败"))
                    return
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        guard fmAdvanceGate.isCurrent(ticket), !fmUpcoming.isEmpty else { return }
        let track = fmUpcoming.removeFirst()
        pendingAutoAdvance = true
        startPlaying(track)
        if fmUpcoming.count < 1 {
            if let more = try? await fetchFMBatch(),
               fmAdvanceGate.isCurrent(ticket) {
                fmUpcoming.append(contentsOf: more)
            }
        }
    }

    // MARK: - Advancing

    private func advanceToNext(userInitiated: Bool) {
        if usesOfflineQueue, !nextCandidates().isEmpty {
            pendingAutoAdvance = !userInitiated
            advanceOffline()
            return
        }
        if isFMMode {
            Task { await fmAdvance() }
            return
        }
        if !playNextList.isEmpty {
            let track = playNextList.removeFirst()
            pendingAutoAdvance = !userInitiated
            startPlaying(track)
            return
        }
        guard !activeQueue.isEmpty else { return }
        var idx = currentIndex + 1
        if idx >= activeQueue.count {
            guard repeatMode == .all else {
                if userInitiated {
                    ToastCenter.shared.show(String(localized: "已经是最后一首了"))
                } else {
                    isPlaying = false
                    NowPlayingManager.shared.updateElapsed(progress, rate: 0)
                }
                return
            }
            idx = 0
        }
        currentIndex = idx
        pendingAutoAdvance = !userInitiated
        startPlaying(activeQueue[idx])
    }

    private func handleItemEnded() {
        scrobbleIfNeeded(completed: true)

        if sleepTimer.consumeEndOfCurrentTrack() {
            progress = duration
            updateLyricsCursor(at: duration)
            pause()
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            return
        }

        guard isPlaying else { return }

        if repeatMode == .one, !isFMMode {
            scrobbled = false
            seek(to: 0)
            Self.activateAudioSession()
            engine.play()
            isPlaying = true
            return
        }
        advanceToNext(userInitiated: false)
    }

    // MARK: - Source resolution

    /// Silence the outgoing song *now*, before the incoming song's
    /// source is resolved. Resolution is async (playback-source
    /// matching alone can take seconds), and leaving the old item
    /// in the player meant the previous song kept audibly playing
    /// under the new song's UI until the new item was installed —
    /// and its end-of-item notification could even fire meanwhile
    /// and advance past the song the user just picked.
    private func stopCurrentItemImmediately() {
        engine.pause()
        if let old = endObserver {
            NotificationCenter.default.removeObserver(old)
            endObserver = nil
        }
        if let old = stallObserver {
            NotificationCenter.default.removeObserver(old)
            stallObserver = nil
        }
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
    }

    private func startPlaying(_ track: Track,
                              localLease: OfflinePlaybackLease? = nil, resumeAt: TimeInterval = 0) {
        offlineScan?.cancel()
        offlineScan = nil
        offlineScanID = UUID()
        offlineIssue = nil
        currentWasAdvanced = pendingAutoAdvance
        pendingAutoAdvance = false
        pendingAudioResourceLoader?.cancel()
        pendingAudioResourceLoader = nil
        scrobbleIfNeeded(completed: false)
        stopCurrentItemImmediately()
        currentTrack = track
        currentPlaybackSource = PlaybackSourceID.of(track)
        playbackAccountID = AccountStore.shared.profile?.userId
        progress = resumeAt
        duration = track.duration
        servedQuality = nil
        unblockSource = nil
        currentUnblockSourceID = nil
        currentPluginSourceID = nil
        attemptedUnblockSources.removeAll()
        attemptedPluginSourceIDs.removeAll()
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        isTrial = false
        lyrics = nil
        scrobbled = false
        startScrobbled = false
        isPlaying = true
        lyricsCursor.activeIndex = nil
        // Before the URL is even resolved: holds the bars still rather than
        // letting them fall back to the decorative animation for the moment it
        // takes to find out whether this source can be tapped.
        AudioSpectrum.shared.beginPreparing()
        let generation = switchGate.begin()
        if advancingAfterFailure {
            advancingAfterFailure = false
        } else {
            consecutiveFailures = 0
        }

        NowPlayingManager.shared.updateMetadata(for: track, duration: track.duration)
        persistState()

        resolveTask?.cancel()
        lyricsTask?.cancel()
        prefetchTask?.cancel()
        resolveTask = Task {
            await resolveAndLoad(track, generation: generation, localLease: localLease, resumeAt: resumeAt)
        }
        lyricsTask = Task {
            await loadLyrics(for: track, generation: generation)
        }
    }

    /// - Parameter skipsLocalCopies: set when the downloaded or cached copy
    ///   just failed to play, so the reload fetches the song again instead
    ///   of the same file.
    private func resolveAndLoad(_ track: Track, generation: Int,
                                localLease: OfflinePlaybackLease? = nil,
                                skipsLocalCopies: Bool = false,
                                resumeAt: TimeInterval = 0) async {
        // Imported local files play straight from disk: no URL resolution,
        // no cache, no unblock. A missing file is simply unplayable.
        if track.isLocal {
            guard let fileURL = LocalMusicStore.shared.fileURL(forTrack: track) else {
                handleUnplayable(track)
                return
            }
            let asset = AVURLAsset(url: fileURL)
            var durationMS: Int? = track.durationMS > 0 ? track.durationMS : nil
            if durationMS == nil,
               let duration = try? await asset.load(.duration), duration.isNumeric {
                durationMS = Int(duration.seconds * 1000)
            }
            guard generation == resolveGeneration else { return }
            _ = await installResolvedAsset(asset, for: track, generation: generation,
                                           durationMS: durationMS, resumeAt: resumeAt)
            return
        }

        // Beta18 原平台音源优先不跳（用户原话：「我在哪个音乐
        // 软件歌单收藏的歌就优先用那个音乐软件的音源，不要
        // 跳」）：the Beta8 chain used to reroute a track to
        // whichever source sat ahead of its own in the manual
        // pin / 播放源顺序 before its own platform was even
        // asked — that is why 汽水歌单的歌老跳 QQ音乐音源.
        // Now the track's own platform always resolves first
        // and is stuck with: own-platform retry and same-name
        // fallback happen inside `resolveAndLoadPlatform`
        // (QQ音乐/汽水音乐） and the NetEase leg below. Other
        // platforms are only a last resort via
        // `fallbackToOtherPlatform`, after the own platform
        // truly has no corresponding version. The manual pin
        // / 播放源顺序 now only order that last-resort
        // fallback; a manual source switch still plays the
        // matched track it was tapped on (its own source is
        // the chosen one).

        // Stage 5: QQ / plugin-platform tracks resolve through their own
        // platform, never NetEase. No offline/cache/unblock legs.
        if let ref = track.platformRef {
            await resolveAndLoadPlatform(track, ref: ref,
                                         generation: generation, resumeAt: resumeAt)
            return
        }

        let quality = SettingsManager.shared.audioQuality.rawValue
        let allowsUnblock = SettingsManager.shared.canResolveUnblockedTracks
        let cacheEnabled = SettingsManager.shared.enableAudioCache && !skipsLocalCopies

        // A downloaded copy beats the network, and is all there is without one.
        if !skipsLocalCopies, let lease = await acquireOfflineLease(for: track, generation: generation, reusing: localLease) {
            await playOfflineFile(lease, for: track, generation: generation, resumeAt: resumeAt)
            return
        }
        guard generation == resolveGeneration else { return }

        if cacheEnabled {
            do {
                if let cached = try await AudioCache.shared.entry(
                    for: track.id,
                    requestedQuality: quality,
                    allowsUnblock: allowsUnblock
                ) {
                    guard generation == resolveGeneration else { return }
                    let lease = await AudioCache.shared.retain(cached)
                    guard generation == resolveGeneration else {
                        releaseAudioCacheLease(lease)
                        return
                    }
                    servedQuality = cached.metadata.servedQuality
                    if case .unblock(let source) = cached.metadata.source {
                        unblockSource = source
                    }
                    _ = await installResolvedAsset(
                        AVURLAsset(url: cached.fileURL),
                        for: track,
                        generation: generation,
                        durationMS: nil,
                        cacheLease: lease,
                        resumeAt: resumeAt
                    )
                    return
                }
            } catch {
                print("Audio cache lookup failed: \(error)")
            }
        }

        // Without a network, the cache is the last place to look.
        if usesOfflineQueue {
            if cacheEnabled, await loadFallbackCache(for: track, generation: generation, allowsUnblock: allowsUnblock, resumeAt: resumeAt) { return }
            guard generation == resolveGeneration else { return }
            unavailableOffline(track, generation: generation)
            return
        }

        var data: SongURLData?
        // Beta9: a URL prefetched while the previous song played
        // skips the songURL round trip entirely on a sequential
        // next. Only full (non-trial) URLs are ever prefetched.
        let prefetched = prefetchedURL(forKey: Self.prefetchKey(
            trackID: track.id, quality: quality))
        if prefetched == nil {
        do {
            data = try await NeteaseAPI.songURL(ids: [track.id], level: SettingsManager.shared.audioQuality.neteaseLevel).first
            if data?.url == nil, quality != AudioQuality.standard.rawValue {
                data = try await NeteaseAPI.songURL(ids: [track.id], level: AudioQuality.standard.rawValue).first
            }
        } catch {
            guard generation == resolveGeneration else { return }
            // A download covers a request that died on the network. Anything
            // else keeps upstream's path: third-party sources, then the cache.
            if ConnectivityFailure.matches(error) {
                if let lease = await acquireOfflineLease(for: track, generation: generation, anyQuality: true) {
                    await playOfflineFile(lease, for: track, generation: generation, resumeAt: resumeAt)
                    return
                }
                guard generation == resolveGeneration else { return }
                if usesOfflineQueue {
                    if cacheEnabled, await loadFallbackCache(for: track, generation: generation, allowsUnblock: allowsUnblock, resumeAt: resumeAt) { return }
                    guard generation == resolveGeneration else { return }
                    unavailableOffline(track, generation: generation)
                    return
                }
            }
        }
        }
        guard generation == resolveGeneration else { return }

        var resolvedURL: URL? = prefetched?.url
        if let urlString = data?.url {
            resolvedURL = URL(string: urlString.replacingOccurrences(of: "http://", with: "https://"))
        }
        // Beta32 灰度不试听（用户原话：「点击音乐软件的歌如果
        // 没有vip听不了哪怕是试听也直接不要试听，就是别为灰度
        // 歌曲，然后开始试音乐源里的，不要直接跳过，除非那些
        // 音源也播放不了」）：a trial clip is not a playable
        // version — drop it and treat the track as gray, so
        // the 查看音源 chain below gets its turn in order and
        // the track is only skipped when every source fails.
        let isTrialOnly = data?.freeTrialInfo != nil
        if isTrialOnly {
            RunLogStore.shared.log(
                "网易云只有试听片段，按灰度歌曲试音源，不播试听：《\(track.name)》",
                level: .warning, category: "netease")
            resolvedURL = nil
        }

        // NetEase refused / trial-only — try the audio
        // sources in 查看音源 order (UnblockNeteaseMusic-style).
        if resolvedURL == nil, allowsUnblock {
            if await resolveAndLoadUnblocked(track, generation: generation, resumeAt: resumeAt) { return }
        }
        guard generation == resolveGeneration else { return }

        guard let url = resolvedURL else {
            if cacheEnabled, await loadFallbackCache(
                for: track,
                generation: generation,
                allowsUnblock: allowsUnblock,
                resumeAt: resumeAt
            ) {
                return
            }
            guard generation == resolveGeneration else { return }
            // Beta18 原平台优先：网易云官方取链（含标准音质
            // 重试）和第三方解灰都失败后，先在网易云内按
            // 歌名+歌手搜同名版本，实在没有才兜底其他平台
            // 音源（QQ音乐/汽水音乐/插件，按播放源顺序）。
            if await loadNetEaseSameNameFallback(
                track, generation: generation, resumeAt: resumeAt) {
                return
            }
            guard generation == resolveGeneration else { return }
            // Trial-only is a confirmed gray track (no full
            // version for this account), so after the audio
            // sources the cross-platform last resort may run
            // too; only then is the track skipped.
            if await fallbackToOtherPlatform(
                track, generation: generation, resumeAt: resumeAt,
                ownHasNoVersion: isTrialOnly) {
                return
            }
            guard generation == resolveGeneration else { return }
            handleUnplayable(track)
            return
        }

        servedQuality = data?.level ?? prefetched?.servedQuality
        isTrial = false
        _ = await loadResolvedURL(track, url: url,
                                  durationMS: data?.time ?? prefetched?.durationMS,
                                  generation: generation, resumeAt: resumeAt)
    }

    /// Stage 5 platform resolution, Beta18 原平台优先不跳：
    /// the track's own platform is stuck with first — QQ音乐
    /// retries vkey once, then searches QQ音乐 itself for a
    /// same-name version; 汽水音乐 resolves by the entity's
    /// real media_type and searches 汽水音乐 itself for a
    /// same-name version (inside `SodaMusicClient`), and a
    /// preview-only answer counts as no full version, never
    /// as something to play. Beta32: when the own platform
    /// cannot serve the full track （没 VIP/灰度）, the track
    /// is gray — the 查看音源 chain is tried in the user's
    /// order before anything is skipped, then the
    /// cross-platform last resort; only when every source
    /// fails is the track unplayable, with the own-platform
    /// reason toasted and logged.
    private func resolveAndLoadPlatform(_ track: Track, ref: PlatformTrackRef,
                                        generation: Int,
                                        resumeAt: TimeInterval) async {
        var own = await resolveOwnPlatformURL(
            track, ref: ref, allowPrefetch: true)
        guard generation == resolveGeneration else { return }
        if let url = own.url {
            isTrial = false
            let loadResult = await loadResolvedURL(
                track, url: url, durationMS: nil,
                generation: generation, resumeAt: resumeAt)
            if case .loaded = loadResult { return }
            guard generation == resolveGeneration else { return }
            // The stream itself failed (expired signature,
            // CDN hiccup): re-resolve on the own platform
            // once before even considering another source.
            RunLogStore.shared.log(
                "原平台音源加载失败，重新取链重试：《\(track.name)》",
                level: .warning, category: "platforms")
            prefetchedURLs[Self.prefetchKey(
                ref: ref,
                quality: SettingsManager.shared.audioQuality
                    .rawValue)] = nil
            own = await resolveOwnPlatformURL(
                track, ref: ref, allowPrefetch: false)
            guard generation == resolveGeneration else { return }
            if let retryURL = own.url {
                let retryResult = await loadResolvedURL(
                    track, url: retryURL, durationMS: nil,
                    generation: generation, resumeAt: resumeAt)
                if case .loaded = retryResult { return }
                guard generation == resolveGeneration else { return }
            }
        }
        // Beta32 灰度试音源不跳过：own platform exhausted
        // (no VIP / preview-only / no version) — walk the
        // 查看音源 list in order; the track is skipped only
        // when those sources cannot play it either.
        if SettingsManager.shared.canResolveUnblockedTracks {
            RunLogStore.shared.log(
                "原平台听不了整曲，按灰度歌曲试音源：《\(track.name)》",
                level: .warning, category: "platforms")
            if await resolveAndLoadUnblocked(
                track, generation: generation,
                resumeAt: resumeAt) {
                return
            }
            guard generation == resolveGeneration else { return }
        }
        if await fallbackToOtherPlatform(
            track, generation: generation, resumeAt: resumeAt,
            ownHasNoVersion: own.hasNoVersion) {
            return
        }
        guard generation == resolveGeneration else { return }
        if let message = own.failureMessage {
            ToastCenter.shared.show(message)
        }
        handleUnplayable(track)
    }

    /// One own-platform resolution attempt. `hasNoVersion`
    /// marks the Beta18「原平台无对应版本」case （汽水音乐
    /// same-name search found nothing) so the cross-platform
    /// fallback and the final toast can say exactly that.
    private func resolveOwnPlatformURL(
        _ track: Track, ref: PlatformTrackRef, allowPrefetch: Bool
    ) async -> (url: URL?, failureMessage: String?,
                hasNoVersion: Bool) {
        let quality = SettingsManager.shared.audioQuality
        // Beta9: prefetched QQ/汽水 stream URL (see prefetchNextTrack).
        if allowPrefetch,
           let prefetched = prefetchedURL(forKey: Self.prefetchKey(
               ref: ref, quality: quality.rawValue)) {
            unblockSource = ref.platformID == QQMusicClient.platformID
                ? QQMusicClient.displayName
                : SodaMusicClient.displayName
            return (prefetched.url, nil, false)
        }
        if ref.platformID == QQMusicClient.platformID {
            // QQ音乐内走完：vkey 顺序降档取链，失败重试一次，
            // 还失败就在 QQ音乐内搜同名版本；不直接跳其他源。
            for attempt in 1...2 {
                if Task.isCancelled { return (nil, nil, false) }
                do {
                    let url = try await QQMusicClient.playbackURL(
                        ref: ref, quality: quality.rawValue)
                    unblockSource = QQMusicClient.displayName
                    return (url, nil, false)
                } catch {
                    RunLogStore.shared.log(
                        "QQ音乐取链失败（第\(attempt)次）："
                        + error.localizedDescription,
                        level: .warning, category: "qqmusic")
                }
            }
            if let url = await qqSameNameFallbackURL(
                track, ref: ref, quality: quality.rawValue) {
                unblockSource = QQMusicClient.displayName
                return (url, nil, false)
            }
            return (nil,
                    String(localized:
                        "QQ音乐未能提供播放地址，且 QQ音乐内无同名版本可兜底"),
                    false)
        }
        if ref.platformID == SodaMusicClient.platformID {
            do {
                // Media_type-true resolution + same-name
                // fallback inside 汽水音乐 live in the client.
                let url = try await SodaMusicClient.playbackURL(ref: ref)
                unblockSource = SodaMusicClient.displayName
                return (url, nil, false)
            } catch let error as SodaMusicClient.ClientError {
                RunLogStore.shared.log(
                    "汽水曲目无法播放：\(error.localizedDescription)",
                    level: .warning, category: "qishui")
                if case .noCorrespondingVersion = error {
                    return (nil, error.localizedDescription, true)
                }
                return (nil, error.localizedDescription, false)
            } catch {
                RunLogStore.shared.log(
                    "汽水曲目无法播放：\(error.localizedDescription)",
                    level: .warning, category: "qishui")
                return (nil, error.localizedDescription, false)
            }
        }
        if let plugin = PluginManager.shared.plugin(id: ref.platformID),
           plugin.isEnabled {
            let resolved = await PluginRuntime.shared.resolveAudioSource(
                plugin: plugin, track: track, quality: quality)
            if let resolved {
                unblockSource = resolved.displayName
                return (resolved.url, nil, false)
            }
            return (nil, nil, false)
        }
        RunLogStore.shared.log(
            "平台曲目无法播放：插件未启用或不存在（\(ref.platformID)）",
            level: .warning, category: "platforms")
        return (nil, nil, false)
    }

    /// Same title+artist version inside QQ音乐 itself,
    /// duration-close preferred (the matcher's scoring),
    /// resolved through QQ音乐 vkey. Nil when QQ音乐 has no
    /// match or the match will not resolve either.
    private func qqSameNameFallbackURL(
        _ track: Track, ref: PlatformTrackRef, quality: String
    ) async -> URL? {
        let keyword = track.artistNames.isEmpty
            ? track.name : "\(track.name) \(track.artistNames)"
        guard let result = try? await QQMusicClient.searchSongs(
            keyword: keyword, pageSize: 10) else { return nil }
        let candidates = result.tracks.filter {
            $0.trackID != ref.trackID
        }
        let wanted = PlaybackSourceMatcher.Candidate(
            title: track.name, artist: track.artistNames,
            durationMS: track.durationMS)
        let shapes = candidates.map {
            PlaybackSourceMatcher.Candidate(
                title: $0.title, artist: $0.artist,
                durationMS: $0.durationMS ?? 0)
        }
        guard let index = PlaybackSourceMatcher.bestIndex(
            wanted: wanted, candidates: shapes) else {
            RunLogStore.shared.log(
                "QQ音乐内无同名版本：《\(track.name)》",
                level: .warning, category: "qqmusic")
            return nil
        }
        let candidate = candidates[index]
        RunLogStore.shared.log(
            "QQ音乐原曲取链失败，改用 QQ音乐同名版本 track="
            + candidate.trackID,
            level: .warning, category: "qqmusic")
        return try? await QQMusicClient.playbackURL(
            ref: candidate, quality: quality)
    }

    /// Same title+artist version inside 网易云 itself,
    /// loaded in place (queue identity stays the original
    /// track). False when 网易云 has no match or it will
    /// not resolve/load either.
    private func loadNetEaseSameNameFallback(
        _ track: Track, generation: Int,
        resumeAt: TimeInterval
    ) async -> Bool {
        let keyword = track.artistNames.isEmpty
            ? track.name : "\(track.name) \(track.artistNames)"
        guard let result = try? await NeteaseAPI.search(
            keyword, type: .songs, limit: 10),
              let songs = result.songs else { return false }
        let candidates = songs.filter { $0.id != track.id }
        let wanted = PlaybackSourceMatcher.Candidate(
            title: track.name, artist: track.artistNames,
            durationMS: track.durationMS)
        let shapes = candidates.map {
            PlaybackSourceMatcher.Candidate(
                title: $0.name, artist: $0.artistNames,
                durationMS: $0.durationMS)
        }
        guard let index = PlaybackSourceMatcher.bestIndex(
            wanted: wanted, candidates: shapes) else {
            RunLogStore.shared.log(
                "网易云内无同名版本：《\(track.name)》",
                level: .warning, category: "netease")
            return false
        }
        let candidate = candidates[index]
        guard generation == resolveGeneration else { return false }
        var data = try? await NeteaseAPI.songURL(
            ids: [candidate.id],
            level: SettingsManager.shared.audioQuality.neteaseLevel
        ).first
        if data?.url == nil {
            data = try? await NeteaseAPI.songURL(
                ids: [candidate.id],
                level: AudioQuality.standard.rawValue).first
        }
        guard generation == resolveGeneration,
              let urlString = data?.url,
              data?.freeTrialInfo == nil,
              let url = URL(string: urlString.replacingOccurrences(
                  of: "http://", with: "https://")) else {
            return false
        }
        RunLogStore.shared.log(
            "网易云原曲取链失败，改用网易云同名版本 id=\(candidate.id)",
            level: .warning, category: "netease")
        isTrial = false
        let loadResult = await loadResolvedURL(
            track, url: url, durationMS: data?.time,
            generation: generation, resumeAt: resumeAt)
        if case .loaded = loadResult { return true }
        return false
    }

    /// Beta18 last resort, and the only place playback may
    /// leave the track's own platform: the own platform has
    /// been tried, retried and same-name-searched already.
    /// Other sources are walked in manual-pin / 查看音源-derived
    /// order; the first whose match actually resolves and
    /// loads serves the song, with a toast naming both
    /// platforms in full. False when no other platform has
    /// a playable corresponding version either.
    private func fallbackToOtherPlatform(
        _ track: Track, generation: Int, resumeAt: TimeInterval,
        ownHasNoVersion: Bool
    ) async -> Bool {
        // 不要跳：只有原平台确认无对应版本才允许跨平台；
        // 网络/登录/签名等失败一律留在原平台报错跳下一首。
        guard ownHasNoVersion, !usesOfflineQueue,
              let own = PlaybackSourceID.of(track) else {
            return false
        }
        let settings = SettingsManager.shared
        let chain = PlaybackSourceID.fallbackChain(
            manual: settings.preferredPlaybackSource,
            order: settings.playbackSourceOrder)
        for source in chain where source != own {
            guard generation == resolveGeneration else { return false }
            if source == .plugin,
               !PlaybackSourceMatcher.pluginSourceAvailable {
                continue
            }
            guard let matched = await PlaybackSourceMatcher.match(
                track, on: source) else { continue }
            guard generation == resolveGeneration else { return false }
            RunLogStore.shared.log(
                "原平台（\(own.displayName)）无可用音源，兜底"
                + "\(source.displayName)同名版本：《\(track.name)》",
                level: .warning, category: "platforms")
            if await loadMatchedFallback(
                matched, source: source, generation: generation,
                resumeAt: resumeAt) {
                // 队列身份保持原平台，只换本次音频流来源。
                currentPlaybackSource = source
                ToastCenter.shared.show(ownHasNoVersion
                    ? String(localized:
                        "\(own.displayName)里没有这首歌的对应版本，已改用\(source.displayName)音源")
                    : String(localized:
                        "\(own.displayName)音源不可用，已改用\(source.displayName)音源"))
                return true
            }
        }
        RunLogStore.shared.log(
            "其他平台也无对应版本：《\(track.name)》"
            + "（原平台 \(own.displayName)）",
            level: .warning, category: "platforms")
        return false
    }

    /// Resolves and loads one cross-platform matched track
    /// without recursing into `resolveAndLoad` (whose failure
    /// path would advance the queue before the next fallback
    /// source was tried). Own-platform legs of the matched
    /// track still apply: QQ音乐/汽水音乐 same-name fallback
    /// inside `resolveOwnPlatformURL`, 网易云 standard-quality
    /// retry plus the unblock chain.
    private func loadMatchedFallback(
        _ matched: Track, source: PlaybackSourceID,
        generation: Int, resumeAt: TimeInterval
    ) async -> Bool {
        if let ref = matched.platformRef {
            let own = await resolveOwnPlatformURL(
                matched, ref: ref, allowPrefetch: false)
            guard generation == resolveGeneration,
                  let url = own.url else { return false }
            isTrial = false
            let loadResult = await loadResolvedURL(
                matched, url: url, durationMS: nil,
                generation: generation, resumeAt: resumeAt)
            if case .loaded = loadResult { return true }
            return false
        }
        var data = try? await NeteaseAPI.songURL(
            ids: [matched.id],
            level: SettingsManager.shared.audioQuality.neteaseLevel
        ).first
        if data?.url == nil {
            data = try? await NeteaseAPI.songURL(
                ids: [matched.id],
                level: AudioQuality.standard.rawValue).first
        }
        guard generation == resolveGeneration else { return false }
        if let urlString = data?.url,
           data?.freeTrialInfo == nil,
           let url = URL(string: urlString.replacingOccurrences(
               of: "http://", with: "https://")) {
            isTrial = false
            servedQuality = data?.level
            let loadResult = await loadResolvedURL(
                matched, url: url, durationMS: data?.time,
                generation: generation, resumeAt: resumeAt)
            if case .loaded = loadResult { return true }
            guard generation == resolveGeneration else { return false }
        }
        if SettingsManager.shared.canResolveUnblockedTracks {
            return await resolveAndLoadUnblocked(
                matched, generation: generation, resumeAt: resumeAt)
        }
        return false
    }

    /// Gray-track fallback chain after the official URL
    /// fails. Beta31: enabled sources are tried one by
    /// one in the user's 查看音源 order — locked built-ins,
    /// bundled plugin sources and 酷狗/酷我 in a single
    /// list. Plugin sources additionally require their
    /// own opt-in switch and per-plugin enablement.
    /// Beta32: platform tracks enter the chain too, but
    /// only after their own platform has been exhausted
    /// （原平台优先不跳 still holds — callers run this
    /// last), and the track's own platform source is
    /// skipped in the list since it just failed.
    private func resolveAndLoadUnblocked(
        _ track: Track,
        generation: Int,
        requiresActivePlayback: Bool = false,
        resumeAt: TimeInterval = 0
    ) async -> Bool {
        guard generation == resolveGeneration,
              !requiresActivePlayback || isPlaying
        else { return false }
        // The source that is the track's own platform (or
        // its own plugin) already had its turn.
        let ownBuiltinID: AudioSourceID? =
            track.platformRef.flatMap { ref -> AudioSourceID? in
                if ref.platformID == QQMusicClient.platformID {
                    return AudioSourceID.qqmusic
                }
                if ref.platformID == SodaMusicClient.platformID {
                    return AudioSourceID.qishui
                }
                return nil
            }

        let settings = SettingsManager.shared
        for token in settings.audioSourceOrder {
            guard generation == resolveGeneration,
                  !requiresActivePlayback || isPlaying
            else { return false }
            if token == "builtin:kugouKuwo" {
                for id in [AudioSourceID.kugou, .kuwo]
                where settings.enabledAudioSourceIDs.contains(id)
                    && !attemptedUnblockSources.contains(id) {
                    if await loadFromBuiltinUnblock(
                        track, sources: [id],
                        generation: generation,
                        requiresActivePlayback:
                            requiresActivePlayback,
                        resumeAt: resumeAt) {
                        return true
                    }
                }
            } else if token.hasPrefix("builtin:"),
                      let id = AudioSourceID(rawValue: String(
                        token.dropFirst("builtin:".count))),
                      id != ownBuiltinID,
                      settings.enabledAudioSourceIDs.contains(id),
                      !attemptedUnblockSources.contains(id) {
                if await loadFromBuiltinUnblock(
                    track, sources: [id],
                    generation: generation,
                    requiresActivePlayback: requiresActivePlayback,
                    resumeAt: resumeAt) {
                    return true
                }
            } else if token.hasPrefix("plugin:"),
                      settings.enablePluginAudioSources,
                      let plugin = PluginManager.shared.plugin(
                        id: String(token.dropFirst("plugin:".count))),
                      plugin.id != track.platformRef?.platformID,
                      plugin.isEnabled,
                      plugin.manifest.capabilities
                        .contains(.audioSource),
                      !attemptedPluginSourceIDs.contains(plugin.id) {
                if await loadFromPluginSources(
                    track, plugins: [plugin],
                    generation: generation,
                    requiresActivePlayback: requiresActivePlayback,
                    resumeAt: resumeAt) {
                    return true
                }
            }
        }
        // Beta32: imported plugin sources sync into
        // 查看音源 and are tried in the loop above; this
        // only catches any enabled plugin source that
        // somehow is not in the ordered list yet.
        if settings.enablePluginAudioSources {
            let orderedIDs = Set(settings.audioSourceOrder
                .filter { $0.hasPrefix("plugin:") }
                .map { String($0.dropFirst("plugin:".count)) })
            let rest = PluginManager.shared
                .enabledAudioSourcePlugins
                .filter {
                    !orderedIDs.contains($0.id)
                        && $0.id != track.platformRef?.platformID
                }
            if !rest.isEmpty,
               await loadFromPluginSources(
                track, plugins: rest,
                generation: generation,
                requiresActivePlayback: requiresActivePlayback,
                resumeAt: resumeAt) {
                return true
            }
        }
        return false
    }

    private func loadFromBuiltinUnblock(
        _ track: Track,
        sources: Set<AudioSourceID>,
        generation: Int,
        requiresActivePlayback: Bool,
        resumeAt: TimeInterval
    ) async -> Bool {
        guard !sources.isEmpty else { return false }

        let resolution = await UnblockService.resolve(
            track,
            enabledSources: sources,
            excluding: attemptedUnblockSources,
            orderedSources: AudioSourceID.priorityOrder
                .filter { sources.contains($0) }
        )
        attemptedUnblockSources.formUnion(resolution.attemptedSources)
        guard let unblocked = resolution.source else { return false }
        guard generation == resolveGeneration,
              !requiresActivePlayback || isPlaying
        else { return false }

        currentUnblockSourceID = unblocked.id
        currentPluginSourceID = nil
        unblockSource = unblocked.displayName
        servedQuality = nil
        isTrial = false

        let loadResult = await loadResolvedURL(
            track,
            url: unblocked.url,
            durationMS: nil,
            generation: generation,
            resumeAt: resumeAt
        )
        guard case .loaded = loadResult else { return false }

        ToastCenter.shared.show(String(localized: "已使用第三方音源：\(unblocked.displayName)"))
        return true
    }

    private func loadFromPluginSources(
        _ track: Track,
        plugins: [InstalledPlugin],
        generation: Int,
        requiresActivePlayback: Bool,
        resumeAt: TimeInterval
    ) async -> Bool {
        let quality = SettingsManager.shared.audioQuality
        for plugin in plugins
        where !attemptedPluginSourceIDs.contains(plugin.id) {
            attemptedPluginSourceIDs.insert(plugin.id)
            guard let resolved = await PluginRuntime.shared.resolveAudioSource(
                plugin: plugin, track: track, quality: quality) else {
                continue
            }
            guard generation == resolveGeneration,
                  !requiresActivePlayback || isPlaying
            else { return false }

            currentUnblockSourceID = nil
            currentPluginSourceID = resolved.pluginID
            unblockSource = resolved.displayName
            servedQuality = nil
            isTrial = false

            let loadResult = await loadResolvedURL(
                track,
                url: resolved.url,
                durationMS: nil,
                generation: generation,
                resumeAt: resumeAt
            )
            guard case .loaded = loadResult else {
                currentPluginSourceID = nil
                unblockSource = nil
                continue
            }
            ToastCenter.shared.show(
                String(localized: "已使用第三方音源：\(resolved.displayName)"))
            return true
        }
        return false
    }

    private func handleUnplayable(_ track: Track) {
        consecutiveFailures += 1
        let reason = track.playability(privilege: nil,
                                       isLoggedIn: AccountStore.shared.isLoggedIn,
                                       vipType: AccountStore.shared.vipType).reason
        ToastCenter.shared.show(String(localized: "《\(track.name)》无法播放\(reason.map { "：\($0)" } ?? "")"))
        guard isPlaying else {
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            return
        }
        if consecutiveFailures < 5 {
            advancingAfterFailure = true
            advanceToNext(userInitiated: false)
        } else {
            isPlaying = false
        }
    }

    private func loadResolvedURL(
        _ track: Track,
        url: URL,
        durationMS: Int?,
        generation: Int,
        resumeAt: TimeInterval = 0
    ) async -> ResolvedURLLoadResult {
        // Skip a CDN host that just failed to connect (see NeteaseCDNHost).
        let remote = NeteaseCDNHost.preferred(for: url)

        var asset = AVURLAsset(url: remote)
        var resourceLoader: CachingAudioResourceLoader?
        // Beta32: Soda full tracks arrive as a local decrypted
        // file; the caching loader is for remote streams only.
        if SettingsManager.shared.enableAudioCache, !isTrial,
           !remote.isFileURL {
            let cacheLimitMB = await SettingsManager.shared.effectiveAudioCacheSizeMB()
            guard generation == resolveGeneration else { return .superseded }
            let source: AudioCacheSource = unblockSource.map(AudioCacheSource.unblock) ?? .netease
            do {
                let loader = try CachingAudioResourceLoader(
                    remoteURL: remote,
                    trackID: track.id,
                    requestedQuality: SettingsManager.shared.audioQuality.rawValue,
                    servedQuality: servedQuality,
                    source: source,
                    maximumCacheSizeMB: cacheLimitMB
                )
                guard generation == resolveGeneration else {
                    loader.cancel()
                    return .superseded
                }
                let cachedAsset = AVURLAsset(url: loader.assetURL)
                loader.attach(to: cachedAsset)
                pendingAudioResourceLoader = loader
                resourceLoader = loader
                asset = cachedAsset
            } catch {
                print("Audio source will play without caching: \(error)")
            }
        }

        return await installResolvedAsset(
            asset,
            for: track,
            generation: generation,
            durationMS: durationMS,
            remoteURL: remote,
            resourceLoader: resourceLoader,
            resumeAt: resumeAt
        )
    }

    private func loadFallbackCache(
        for track: Track,
        generation: Int,
        allowsUnblock: Bool,
        resumeAt: TimeInterval = 0
    ) async -> Bool {
        do {
            guard let cached = try await AudioCache.shared.fallbackEntry(
                for: track.id,
                allowsUnblock: allowsUnblock
            ) else { return false }
            guard generation == resolveGeneration else { return true }
            let lease = await AudioCache.shared.retain(cached)
            guard generation == resolveGeneration else {
                releaseAudioCacheLease(lease)
                return true
            }
            servedQuality = cached.metadata.servedQuality
            if case .unblock(let source) = cached.metadata.source {
                unblockSource = source
            }
            _ = await installResolvedAsset(
                AVURLAsset(url: cached.fileURL),
                for: track,
                generation: generation,
                durationMS: nil,
                cacheLease: lease,
                resumeAt: resumeAt
            )
            return true
        } catch {
            print("Audio cache fallback lookup failed: \(error)")
            return false
        }
    }

    private func installResolvedAsset(
        _ asset: AVURLAsset,
        for track: Track,
        generation: Int,
        durationMS: Int?,
        remoteURL: URL? = nil,
        resourceLoader: CachingAudioResourceLoader? = nil,
        cacheLease: UUID? = nil,
        offlineLease: OfflinePlaybackLease? = nil,
        resumeAt: TimeInterval = 0
    ) async -> ResolvedURLLoadResult {
        // Resolve the asset's audio track before the item goes live: an audio mix
        // attached after playback starts is silently ignored, so the spectrum tap
        // has to be spliced in here or not at all. Unsupported sources and iOS
        // cache hits play untapped and use the decorative UI fallback.
        #if os(iOS)
        // Cached files already have a complete local media source. Keeping their
        // playback path free of a MediaToolbox processing tap avoids rebuilding
        // the custom render pipeline on every rapid cache-to-cache switch.
        // Beta9: the spectrum tap is decorative; waiting up to 2s for
        // the asset's track list before installing the item delayed
        // audible playback on every switch to a slow CDN. 0.4s is
        // enough for a healthy source to answer, and a miss simply
        // plays untapped with the decorative fallback.
        let assetTrack = asset.url.isFileURL
            ? nil
            : await loadAudioTrack(from: asset, timeout: 0.4)
        #else
        let assetTrack = await loadAudioTrack(from: asset, timeout: 2)
        #endif
        guard generation == resolveGeneration,
              resourceLoader.map({ pendingAudioResourceLoader === $0 }) ?? true else {
            resourceLoader?.cancel()
            if let cacheLease {
                releaseAudioCacheLease(cacheLease)
            }
            if let offlineLease { Task { try? await OfflineStore.shared.release(offlineLease) } }
            return .superseded
        }

        let item = AVPlayerItem(asset: asset)
        // Start audible playback after ~2s of buffer instead of the
        // system's larger default pre-roll; the stream keeps filling
        // behind playback either way.
        item.preferredForwardBufferDuration = 2
        if let assetTrack,
           let mix = AudioSpectrum.shared.makeAudioMix(for: assetTrack) {
            item.audioMix = mix
        } else {
            AudioSpectrum.shared.markUntappable()
        }

        itemStatusObservation?.invalidate()
        let sourceID = currentUnblockSourceID
        let pluginSourceID = currentPluginSourceID
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            switch item.status {
            case .readyToPlay:
                Task { @MainActor in
                    self?.itemBecameReady(generation: generation)
                }
            case .failed:
                let error = item.error
                Task { @MainActor in
                    if let sourceID {
                        self?.handleUnblockItemFailure(track: track, generation: generation, sourceID: sourceID)
                    } else if let pluginSourceID {
                        self?.handlePluginItemFailure(track: track, generation: generation, pluginID: pluginSourceID)
                    } else {
                        self?.handleItemFailure(
                            track: track,
                            generation: generation,
                            remoteURL: remoteURL,
                            durationMS: durationMS,
                            error: error
                        )
                    }
                }
            default:
                break
            }
        }

        if let old = endObserver {
            NotificationCenter.default.removeObserver(old)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleItemEnded()
            }
        }
        let previousResourceLoader = audioResourceLoader
        let previousCacheLease = audioCacheLease
        let previousOfflineLease = offlinePlaybackLease
        if resourceLoader != nil {
            pendingAudioResourceLoader = nil
        }
        audioResourceLoader = resourceLoader
        audioCacheLease = cacheLease
        offlinePlaybackLease = offlineLease
        engine.replaceCurrentItem(with: item)
        previousResourceLoader?.cancel()
        if let previousCacheLease {
            releaseAudioCacheLease(previousCacheLease)
        }
        if let previousOfflineLease { Task { try? await OfflineStore.shared.release(previousOfflineLease) } }
        if resumeAt > 0 {
            // The item's own length when known; the published duration may
            // still belong to the previous song or be unknown.
            let length = durationMS.map { TimeInterval($0) / 1000 } ?? duration
            let time = CMTime(seconds: length > 0.1 ? min(resumeAt, length - 0.1) : resumeAt, preferredTimescale: 600)
            _ = await engine.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard generation == resolveGeneration else { return .superseded }
        }
        // Beta22 后台没声：后台缓冲跟不上时 item 会 stall，
        // 此前没人管，回来一直静音。stall 时重激活会话并
        // 立即续播。
        if let old = stallObserver {
            NotificationCenter.default.removeObserver(old)
        }
        stallObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.playbackStalledNotification,
            object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                Self.activateAudioSession()
                self.engine.playImmediately(atRate: 1)
                RunLogStore.shared.log(
                    "播放缓冲中断，已重激活音频会话续播",
                    level: .warning, category: "player")
            }
        }
        if isPlaying {
            Self.activateAudioSession()
            engine.playImmediately(atRate: 1)
            scrobbleStartIfNeeded()
        }

        if let durationMS, durationMS > 0 {
            duration = TimeInterval(durationMS) / 1000
            NowPlayingManager.shared.updateMetadata(for: track, duration: duration)
        }
        return .loaded
    }

    private func handleUnblockItemFailure(
        track: Track,
        generation: Int,
        sourceID: AudioSourceID
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentUnblockSourceID == sourceID
        else { return }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        currentUnblockSourceID = nil
        unblockSource = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        AudioSpectrum.shared.beginPreparing()

        guard isPlaying else {
            return
        }

        Task {
            let loaded = await resolveAndLoadUnblocked(
                track,
                generation: generation,
                requiresActivePlayback: true
            )
            guard isPlaying else { return }
            guard loaded else {
                guard generation == resolveGeneration else { return }
                // Beta18: own platform + unblock exhausted —
                // other platforms are the last resort.
                if await fallbackToOtherPlatform(
                    track, generation: generation,
                    resumeAt: progress > 1 ? progress : 0,
                    ownHasNoVersion: false) {
                    return
                }
                guard generation == resolveGeneration else { return }
                handleUnplayable(track)
                return
            }
        }
    }

    /// A plugin-served stream failed: drop that plugin for this track
    /// (already in `attemptedPluginSourceIDs`) and walk the rest of the
    /// fallback chain, mirroring `handleUnblockItemFailure`.
    private func handlePluginItemFailure(
        track: Track,
        generation: Int,
        pluginID: String
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentPluginSourceID == pluginID
        else { return }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        currentPluginSourceID = nil
        unblockSource = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        AudioSpectrum.shared.beginPreparing()
        RunLogStore.shared.log(
            "插件音源播放失败，尝试下一音源", level: .warning, category: "plugin")

        guard isPlaying else { return }
        Task {
            let loaded = await resolveAndLoadUnblocked(
                track,
                generation: generation,
                requiresActivePlayback: true
            )
            guard isPlaying else { return }
            guard loaded else {
                guard generation == resolveGeneration else { return }
                if await fallbackToOtherPlatform(
                    track, generation: generation,
                    resumeAt: progress > 1 ? progress : 0,
                    ownHasNoVersion: false) {
                    return
                }
                guard generation == resolveGeneration else { return }
                handleUnplayable(track)
                return
            }
        }
    }

    /// The song is playing for real: the failure streak is over.
    private func itemBecameReady(generation: Int) {
        guard generation == resolveGeneration else { return }
        consecutiveFailures = 0
        prefetchNextTrack()
    }

    // MARK: - Next-track prefetch (Beta9 切歌加速）

    private static func prefetchKey(trackID: Int, quality: String) -> String {
        "netease|\(trackID)|\(quality)"
    }

    private static func prefetchKey(ref: PlatformTrackRef,
                                    quality: String) -> String {
        "\(ref.platformID)|\(ref.trackID)|\(quality)"
    }

    private func prefetchedURL(forKey key: String)
        -> (url: URL, servedQuality: String?, durationMS: Int?)? {
        guard let entry = prefetchedURLs[key] else { return nil }
        guard Date().timeIntervalSince(entry.at) < 600 else {
            prefetchedURLs[key] = nil
            return nil
        }
        return (entry.url, entry.servedQuality, entry.durationMS)
    }

    private func storePrefetchedURL(_ url: URL, servedQuality: String?,
                                    durationMS: Int?, forKey key: String) {
        if prefetchedURLs.count > 50 { prefetchedURLs.removeAll() }
        prefetchedURLs[key] = (url, servedQuality, durationMS, Date())
    }

    /// Resolves the next song's match + stream URL while the current
    /// one plays, so a sequential 切歌 starts from a ready URL
    /// instead of paying search + 取链 latency after the tap. This
    /// is only the small API requests — the audio itself still
    /// streams (or comes from QueuePrefetcher's cache on Wi-Fi).
    /// Runs once the current item is ready, never competing with
    /// the current track's own resolution.
    private func prefetchNextTrack() {
        guard isPlaying, !usesOfflineQueue,
              let next = nextCandidates(limit: 1).first?.track,
              !next.isLocal
        else { return }
        prefetchTask?.cancel()
        prefetchTask = Task { [weak self] in
            // Let the current stream's first seconds settle.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.prefetchResolution(for: next)
        }
    }

    private func prefetchResolution(for track: Track) async {
        // Beta18 原平台优先：prefetch the track's own platform
        // only — the old reroute mirror prefetched whichever
        // earlier-chain source matched first, priming the
        // jump to QQ音乐 before playback even started.
        let target = track
        guard !Task.isCancelled else { return }
        let quality = SettingsManager.shared.audioQuality.rawValue
        if let ref = target.platformRef {
            // Plugin platforms resolve through JS; leave those to
            // playback rather than spending it speculatively.
            guard ref.platformID == QQMusicClient.platformID
                    || ref.platformID == SodaMusicClient.platformID
            else { return }
            let key = Self.prefetchKey(ref: ref, quality: quality)
            guard prefetchedURL(forKey: key) == nil else { return }
            let url: URL?
            if ref.platformID == QQMusicClient.platformID {
                url = try? await QQMusicClient.playbackURL(
                    ref: ref, quality: quality)
            } else {
                url = try? await SodaMusicClient.playbackURL(ref: ref)
            }
            if let url, !Task.isCancelled {
                storePrefetchedURL(url, servedQuality: nil,
                                   durationMS: nil, forKey: key)
            }
            return
        }
        // Downloaded / audio-cached copies already start instantly.
        guard !DownloadManager.shared.isDownloaded(trackID: target.id)
        else { return }
        let key = Self.prefetchKey(trackID: target.id, quality: quality)
        guard prefetchedURL(forKey: key) == nil else { return }
        var data = try? await NeteaseAPI.songURL(
            ids: [target.id],
            level: SettingsManager.shared.audioQuality.neteaseLevel).first
        if data?.url == nil, quality != AudioQuality.standard.rawValue,
           !Task.isCancelled {
            data = try? await NeteaseAPI.songURL(
                ids: [target.id],
                level: AudioQuality.standard.rawValue).first
        }
        guard let data, data.freeTrialInfo == nil,
              let urlString = data.url,
              let url = URL(string: urlString.replacingOccurrences(
                of: "http://", with: "https://")),
              !Task.isCancelled
        else { return }
        storePrefetchedURL(url, servedQuality: data.level,
                           durationMS: data.time, forKey: key)
    }

    /// A NetEase stream or a cached file failed. The song gets one reload,
    /// resuming where it stopped: on the CDN twin when the host could not be
    /// reached (the caching loader already swaps hosts itself, so this covers
    /// streams that bypass it), otherwise from a freshly resolved URL, since a
    /// signature may have expired, the network changed, or the local file
    /// was bad. With no network at all, or when the reload fails for lack of
    /// one, a downloaded copy takes over; any other second failure goes to the
    /// third-party sources, then skips.
    private func handleItemFailure(
        track: Track,
        generation: Int,
        remoteURL: URL?,
        durationMS: Int?,
        error: Error?
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentUnblockSourceID == nil
        else { return }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        let connectivity = error.map(ConnectivityFailure.matches) ?? false

        guard itemRetryGeneration != generation else {
            if connectivity {
                handleConnectivityItemFailure(track: track, generation: generation)
                return
            }
            Task {
                if SettingsManager.shared.canResolveUnblockedTracks,
                   await resolveAndLoadUnblocked(track, generation: generation) {
                    return
                }
                guard generation == resolveGeneration else { return }
                // Beta18: own platform reload + unblock both
                // exhausted — cross-platform last resort.
                if await fallbackToOtherPlatform(
                    track, generation: generation,
                    resumeAt: progress > 1 ? progress : 0,
                    ownHasNoVersion: false) {
                    return
                }
                guard generation == resolveGeneration else { return }
                handleUnplayable(track)
            }
            return
        }
        itemRetryGeneration = generation
        let twin = remoteURL.flatMap { url in
            error.flatMap { NeteaseCDNHost.failover(from: url, after: $0) }
        }
        // No network at all: the downloaded copy is the only way on.
        if twin == nil, connectivity, usesOfflineQueue {
            handleConnectivityItemFailure(track: track, generation: generation)
            return
        }
        AudioSpectrum.shared.beginPreparing()
        let resumeAt = progress > 1 ? progress : 0
        Task {
            if let twin {
                _ = await loadResolvedURL(track, url: twin, durationMS: durationMS, generation: generation, resumeAt: resumeAt)
            } else {
                await resolveAndLoad(track, generation: generation, skipsLocalCopies: remoteURL == nil, resumeAt: resumeAt)
            }
        }
    }

    private func releaseAudioCacheLease(_ leaseID: UUID) {
        Task {
            do {
                try await AudioCache.shared.release(leaseID)
            } catch {
                print("Audio cache could not release its playback lease: \(error)")
            }
        }
    }

    private func releaseCurrentPlaybackResources() {
        let resourceLoader = audioResourceLoader
        let cacheLease = audioCacheLease
        audioResourceLoader = nil
        audioCacheLease = nil
        resourceLoader?.cancel()
        if let cacheLease {
            releaseAudioCacheLease(cacheLease)
        }
        releaseOfflineLease()
    }

    /// Resolves the asset's audio track, giving up after `timeout` so a slow or
    /// uncooperative source delays playback no longer than it would today.
    private func loadAudioTrack(from asset: AVURLAsset, timeout: TimeInterval) async -> AVAssetTrack? {
        await withTaskGroup(of: AVAssetTrack?.self) { group in
            group.addTask {
                try? await asset.loadTracks(withMediaType: .audio).first
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    private func loadLyrics(for track: Track, generation: Int) async {
        // No NetEase lyrics for imported local files (sidecar .lrc is a
        // later stage).
        guard !track.isLocal else { return }
        // Stage 5: platform tracks take lyrics from their own platform,
        // then the multi-platform fallback (plugins → QQ).
        if let ref = track.platformRef {
            if let result = await AggregatePlatformService.platformLyrics(ref: ref),
               let parsed = AggregatePlatformService.parsedLyrics(from: result) {
                guard generation == resolveGeneration else { return }
                lyrics = parsed
                updateLyricsCursor(at: progress)
                return
            }
            if let parsed = await AggregatePlatformService.fallbackLyrics(
                title: track.name, artist: track.artistNames) {
                guard generation == resolveGeneration else { return }
                lyrics = parsed
                updateLyricsCursor(at: progress)
            }
            return
        }
        let scope = offlineAccountScope
        if let scope, let saved = await OfflineMetadataStore.shared.lyrics(trackID: track.id, scope: scope) {
            guard generation == resolveGeneration else { return }
            lyrics = LyricsParser.parse(saved)
            updateLyricsCursor(at: progress)
        }
        guard !usesOfflineQueue else { return }
        let response = try? await NeteaseAPI.lyric(id: track.id)
        guard generation == resolveGeneration else { return }
        if let response {
            lyrics = LyricsParser.parse(response)
            updateLyricsCursor(at: progress)
        }
        // Stage 5 lyrics preference: NetEase has none → plugins → QQ.
        if lyrics?.isEmpty != false, lyrics?.isInstrumental != true,
           let parsed = await AggregatePlatformService.fallbackLyrics(
               title: track.name, artist: track.artistNames) {
            guard generation == resolveGeneration else { return }
            lyrics = parsed
            updateLyricsCursor(at: progress)
            return
        }
        guard let response else { return }
        if let scope, SettingsManager.shared.enableAudioCache || DownloadManager.shared.isDownloaded(trackID: track.id) {
            await OfflineMetadataStore.shared.keepPlaybackData(track: track, lyrics: response, scope: scope)
        }
    }

    // MARK: - Offline playback

    /// Downloads belong to one account; see `activateAccount`.
    private var offlineAccountScope: String? { AccountStore.shared.offlineScope }
    private var usesOfflineQueue: Bool { networkState.isKnown && !networkState.connected }

    private func nextCandidates(limit: Int = .max) -> [PlaybackQueueCandidate] {
        PlaybackQueuePlan.next(queue: activeQueue, currentIndex: currentIndex, inserted: playNextList,
                               fm: fmUpcoming, isFM: isFMMode, repeatAll: repeatMode == .all,
                               limit: limit)
    }

    /// Everything the prefetch window depends on. `@Published` fires before
    /// the value lands, so the update itself waits for the next turn.
    private func observePrefetchInputs() {
        let player: [AnyPublisher<Void, Never>] = [
            $queue.map { _ in }.eraseToAnyPublisher(), $shuffledQueue.map { _ in }.eraseToAnyPublisher(),
            $shuffleEnabled.map { _ in }.eraseToAnyPublisher(), $playNextList.map { _ in }.eraseToAnyPublisher(),
            $currentIndex.map { _ in }.eraseToAnyPublisher(), $currentTrack.map { _ in }.eraseToAnyPublisher(),
            $fmUpcoming.map { _ in }.eraseToAnyPublisher(), $isFMMode.map { _ in }.eraseToAnyPublisher(),
            $repeatMode.map { _ in }.eraseToAnyPublisher(), $isPlaying.map { _ in }.eraseToAnyPublisher(),
            $isBuffering.map { _ in }.eraseToAnyPublisher(),
        ]
        let environment: [AnyPublisher<Void, Never>] = [
            DownloadManager.shared.$network.map { _ in }.eraseToAnyPublisher(),
            DownloadManager.shared.$jobs.map { _ in }.eraseToAnyPublisher(),
            SettingsManager.shared.$enableAudioCache.map { _ in }.eraseToAnyPublisher(),
            SettingsManager.shared.$audioQuality.map { _ in }.eraseToAnyPublisher(),
            NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).map { _ in }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(player + environment)
            .sink { [weak self] _ in self?.scheduleUpdatePrefetch() }
            .store(in: &prefetchObservations)
    }

    private func scheduleUpdatePrefetch() {
        guard !prefetchUpdateScheduled else { return }
        prefetchUpdateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.prefetchUpdateScheduled = false
            self.updatePrefetch()
        }
    }

    private func updatePrefetch() {
        guard isPlaying, !isBuffering, SettingsManager.shared.enableAudioCache, let current = currentTrack,
              QueuePrefetcher.permits(network: networkState, lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
        else { queuePrefetcher.update(nil); return }
        // Local files need no prefetch; keep them out of the cache window.
        let upcoming = PrefetchLimits().window(nextCandidates().map(\.track).filter { !$0.isLocal && !$0.isPlatform })
        guard !upcoming.isEmpty else { queuePrefetcher.update(nil); return }
        let scope = offlineAccountScope
        let pending = Set(DownloadManager.shared.pendingJobs.filter { $0.accountScope == scope }.map(\.track.id))
        queuePrefetcher.update(.init(scope: scope, currentTrackID: current.id, tracks: upcoming,
                                     quality: SettingsManager.shared.audioQuality.rawValue,
                                     allowsUnblock: SettingsManager.shared.canResolveUnblockedTracks,
                                     pendingDownloadTrackIDs: pending))
    }

    /// A downloaded copy of the track. Online it must match the chosen quality
    /// or better; offline, any quality will do.
    private func acquireOfflineLease(for track: Track, generation: Int, reusing lease: OfflinePlaybackLease? = nil,
                                     anyQuality: Bool = false) async -> OfflinePlaybackLease? {
        let scope = offlineAccountScope
        var lease = lease
        if lease == nil, let scope {
            lease = try? await OfflineStore.shared.acquire(accountScope: scope, trackID: track.id,
                preferredQuality: SettingsManager.shared.audioQuality.rawValue,
                allowLowerQuality: anyQuality || !networkState.connected)
        }
        guard let lease else { return nil }
        guard generation == resolveGeneration, scope == offlineAccountScope,
              lease.descriptor.identity.accountScope == scope else {
            try? await OfflineStore.shared.release(lease)
            return nil
        }
        return lease
    }

    private func playOfflineFile(_ lease: OfflinePlaybackLease, for track: Track, generation: Int,
                                 resumeAt: TimeInterval = 0) async {
        servedQuality = lease.descriptor.identity.quality
        _ = await installResolvedAsset(AVURLAsset(url: lease.url), for: track, generation: generation,
                                       durationMS: Int(lease.descriptor.duration * 1000),
                                       offlineLease: lease, resumeAt: resumeAt)
    }

    /// The stream died for lack of network. A download of the same song picks
    /// up where it stopped; otherwise the song is reported or skipped.
    private func handleConnectivityItemFailure(track: Track, generation: Int) {
        guard generation == resolveGeneration, currentTrack?.id == track.id else { return }
        let position = max(progress, livePlaybackTime)
        let recovery = switchGate.begin()
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        Task {
            if let lease = await acquireOfflineLease(for: track, generation: recovery, anyQuality: true) {
                await playOfflineFile(lease, for: track, generation: recovery, resumeAt: position)
                return
            }
            guard recovery == resolveGeneration else { return }
            unavailableOffline(track, generation: recovery, autoAdvance: currentWasAdvanced && position < 0.5)
        }
    }

    private func releaseOfflineLease() {
        guard let lease = offlinePlaybackLease else { return }
        offlinePlaybackLease = nil
        Task { try? await OfflineStore.shared.release(lease) }
    }

    private func unavailableOffline(_ track: Track, generation: Int, autoAdvance: Bool? = nil) {
        guard generation == resolveGeneration else { return }
        if autoAdvance ?? currentWasAdvanced {
            advanceOffline(initialSkipped: 1, excludingFailedCurrent: true)
            return
        }
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        isBuffering = false
        offlineIssue = .init(kind: .missingTrack, trackName: track.name)
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
    }

    func playNextAvailableOffline() {
        offlineIssue = nil
        advanceOffline()
    }

    /// Walks the upcoming list for the first song that is on this device.
    private func advanceOffline(initialSkipped: Int = 0, excludingFailedCurrent: Bool = false) {
        offlineScan?.cancel()
        let requestID = UUID()
        offlineScanID = requestID
        let generation = switchGate.begin()
        let scope = offlineAccountScope
        var candidates = nextCandidates()
        if excludingFailedCurrent { candidates.removeAll { $0.origin == .queue(currentIndex) } }
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        offlineScan = Task { [weak self] in
            guard let self, !Task.isCancelled, self.offlineScanID == requestID else { return }
            let selected = try? await OfflineQueueSelector.firstAvailable(candidates, scope: scope,
                quality: SettingsManager.shared.audioQuality.rawValue, store: .shared,
                isCached: { await self.isCachedForOffline($0) })
            guard !Task.isCancelled, self.offlineScanID == requestID, self.resolveGeneration == generation,
                  self.offlineAccountScope == scope else {
                if let lease = selected?.lease { try? await OfflineStore.shared.release(lease) }
                return
            }
            self.offlineScan = nil
            guard let selected else {
                self.pendingAutoAdvance = false
                self.offlineIssue = .init(kind: .emptyQueue, trackName: nil)
                self.isBuffering = false
                NowPlayingManager.shared.updateElapsed(self.progress, rate: 0)
                return
            }
            // The queue may have been edited while the scan ran.
            guard self.stillHolds(selected.candidate) else {
                if let lease = selected.lease { try? await OfflineStore.shared.release(lease) }
                self.advanceOffline(initialSkipped: initialSkipped, excludingFailedCurrent: excludingFailedCurrent)
                return
            }
            switch selected.candidate.origin {
            case .inserted(let index): self.playNextList.removeSubrange(0...index)
            case .queue(let index):
                if !self.playNextList.isEmpty { self.playNextList.removeAll() }
                self.currentIndex = index
            case .fm(let index): self.fmUpcoming.removeSubrange(0...index)
            }
            let skipped = initialSkipped + selected.skipped
            self.pendingAutoAdvance = true
            self.startPlaying(selected.candidate.track, localLease: selected.lease)
            if skipped > 0 { ToastCenter.shared.show(String(localized: "已跳过 \(skipped) 首未下载歌曲")) }
        }
    }

    /// Whether the song cache can play the track without the network.
    private func isCachedForOffline(_ trackID: Int) async -> Bool {
        guard SettingsManager.shared.enableAudioCache else { return false }
        let allowsUnblock = SettingsManager.shared.canResolveUnblockedTracks
        return (try? await AudioCache.shared.fallbackEntry(for: trackID, allowsUnblock: allowsUnblock)) != nil
    }

    private func stillHolds(_ candidate: PlaybackQueueCandidate) -> Bool {
        switch candidate.origin {
        case .inserted(let index): return playNextList.indices.contains(index) && playNextList[index].id == candidate.track.id
        case .queue(let index): return activeQueue.indices.contains(index) && activeQueue[index].id == candidate.track.id
        case .fm(let index): return fmUpcoming.indices.contains(index) && fmUpcoming[index].id == candidate.track.id
        }
    }

    /// Downloads belong to one account. Audio leased under the previous
    /// account stops, and the offline queue scan starts over.
    func activateAccount(scope: String?) {
        guard offlineActivatedScope != scope else { return }
        offlineActivatedScope = scope
        offlineScan?.cancel()
        offlineScan = nil
        offlineScanID = UUID()
        offlineIssue = nil
        scheduleUpdatePrefetch()
        guard offlinePlaybackLease != nil else { return }
        switchGate.begin()
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
    }

    // MARK: - Scrobble

    private func scrobbleStartIfNeeded() {
        // Routed by platform (NetEase / QQ / Soda); local files and
        // plugin tracks report nowhere. Once per play session.
        guard let track = currentTrack, !startScrobbled,
              PlaybackReporter.target(for: track) != .none else { return }
        startScrobbled = true
        PlaybackReporter.reportStart(track: track,
                                     neteaseSourceID: source.sourceID)
    }

    private func scrobbleIfNeeded(completed: Bool) {
        guard let track = currentTrack, !scrobbled, progress > 1 else { return }
        scrobbled = true
        let seconds = PlaybackReporter.reportSeconds(
            progress: progress, duration: duration, completed: completed)
        // Listening report (stage 2): same once-per-play hook as the
        // NetEase scrobble, but local files count here too.
        let stats = ListeningStatsStore.shared
        stats.activate(scope: AccountStore.shared.offlineScope)
        stats.record(track: track, seconds: seconds)
        PlaybackReporter.reportFinish(track: track,
                                      neteaseSourceID: source.sourceID,
                                      seconds: seconds)
    }

    // MARK: - Shuffle helpers

    private func reshuffle(keeping first: Track) {
        var rest = queue
        if let index = rest.firstIndex(where: { $0.id == first.id }) { rest.remove(at: index) }
        rest.shuffle()
        shuffledQueue = [first] + rest
    }

    // MARK: - Persistence

    private static let recentContextsLimit = 6

    private func recordRecent(_ context: PlayContext) {
        recentContexts.removeAll { $0 == context }
        recentContexts.insert(context, at: 0)
        if recentContexts.count > Self.recentContextsLimit {
            recentContexts.removeLast(recentContexts.count - Self.recentContextsLimit)
        }
    }

    /// Reloads a place from the recents list and starts playing it again.
    func play(context: PlayContext) {
        // Personal FM is a stream, not a fixed list — restart it in place.
        guard context.kind != .fm else { return startFM() }
        Task {
            do {
                guard let resolved = try await resolve(context) else { return }
                play(tracks: resolved.tracks, source: resolved.source, context: context)
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    func resolve(_ context: PlayContext) async throws -> (tracks: [Track], source: PlaySource)? {
        try await OfflineContextResolver.resolve(context, offline: usesOfflineQueue) { try await resolveOnline(context) }
    }

    private func resolveOnline(_ context: PlayContext) async throws -> (tracks: [Track], source: PlaySource)? {
        switch context.kind {
        case .fm:
            return nil
        case .album:
            return (try await NeteaseAPI.album(id: context.id).songs, .album(context.id))
        case .artist:
            return (try await NeteaseAPI.artist(id: context.id).hotSongs, .artist(context.id))
        case .daily:
            return (try await NeteaseAPI.dailyRecommendSongs(), .daily)
        case .cloud:
            let songs = try await NeteaseAPI.cloudSongs().data?.compactMap(\.simpleSong) ?? []
            return (songs, .cloud)
        case .recents:
            guard let uid = AccountStore.shared.profile?.userId else { return nil }
            return (try await NeteaseAPI.playRecords(uid: uid, week: false).map(\.song), .none)
        case .heartbeat:
            // Regenerated from a fresh seed, the same way the Home card does it.
            guard let liked = AccountStore.shared.likedSongsPlaylist,
                  let seed = AccountStore.shared.likedTrackIDs.randomElement() else { return nil }
            let tracks = try await NeteaseAPI.intelligenceList(songID: seed, playlistID: liked.id)
            return (tracks, .playlist(liked.id))
        case .playlist:
            let response = try await NeteaseAPI.playlistDetail(id: context.id)
            var tracks = response.playlist.tracks
            // /v6/playlist/detail only carries the first page of tracks.
            let remaining = response.playlist.trackIds.map(\.id).dropFirst(tracks.count)
            for chunk in stride(from: 0, to: remaining.count, by: 500)
                .map({ Array(remaining.dropFirst($0).prefix(500)) }) {
                guard let more = try? await NeteaseAPI.songDetails(ids: chunk) else { break }
                tracks += more.songs
            }
            return (tracks, .playlist(context.id))
        }
    }

    var playbackSession: PlaybackSession? {
        guard let currentTrack else { return nil }
        return PlaybackSession(accountID: playbackAccountID, queue: queue, orderedQueue: activeQueue,
                               currentIndex: currentIndex, currentTrack: currentTrack, playNext: playNextList,
                               source: source, repeatMode: repeatMode.rawValue, shuffled: shuffleEnabled,
                               automaticOrder: false, isFM: isFMMode, progress: progress)
    }

    func resume(_ session: PlaybackSession) throws {
        let accountID = AccountStore.shared.authenticatedAccountID
        try session.validateAccess(accountID: accountID)
        scrobbleIfNeeded(completed: false)
        pause()
        applyPlaybackSession(session)
        startPlaying(session.currentTrack, resumeAt: session.progress)
    }

    private func applyPlaybackSession(_ session: PlaybackSession) {
        // Materialize a Mac AutoMix order on iOS, which has no AutoMix engine.
        queue = session.automaticOrder ? session.orderedQueue : session.queue
        shuffledQueue = session.shuffled ? session.orderedQueue : []
        shuffleEnabled = session.shuffled
        currentIndex = session.currentIndex
        currentTrack = session.currentTrack
        playbackAccountID = session.accountID
        playNextList = session.playNext
        source = session.source
        if let mode = RepeatMode(rawValue: session.repeatMode) { repeatMode = mode }
        isFMMode = session.isFM
        fmUpcoming = []
        progress = session.progress
        duration = session.currentTrack.duration
        scrobbled = true
    }

    func checkpointPlayback() { persistState() }

    func suspendForAccountChange() {
        switchGate.begin()
        scrobbled = true
        pause()
        pendingAudioResourceLoader?.cancel()
        pendingAudioResourceLoader = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
    }

    private func persistState() {
        lastPlaybackCheckpoint = .now
        let state = PlaybackState(session: playbackSession, recentContexts: recentContexts)
        PlaybackStateStorage.save(state, to: Self.stateFileURL)
    }

    private func restoreState() {
        guard let data = try? Data(contentsOf: Self.stateFileURL),
              let state = try? JSONDecoder().decode(PlaybackState.self, from: data)
        else { return }
        // Recents outlive the queue: restore them before bailing out on an
        // empty queue, or the next played track persists an empty list over
        // them and the Dock menu loses its history for good.
        recentContexts = Array((state.recentContexts ?? []).prefix(Self.recentContextsLimit))
        if let session = state.session {
            do {
                try session.validate()
                applyPlaybackSession(session)
                NowPlayingManager.shared.updateMetadata(for: session.currentTrack, duration: duration)
            } catch { ToastCenter.shared.show(error.localizedDescription) }
            return
        }
        guard let legacy = state.legacy, !legacy.queue.isEmpty else { return }
        queue = legacy.queue
        shuffleEnabled = legacy.shuffle
        if shuffleEnabled {
            shuffledQueue = queue.shuffled()
        }
        if let id = legacy.currentID,
           let idx = activeQueue.firstIndex(where: { $0.id == id }) {
            currentIndex = idx
            currentTrack = activeQueue[idx]
            duration = activeQueue[idx].duration
            NowPlayingManager.shared.updateMetadata(for: activeQueue[idx], duration: duration)
            Task {
                await loadLyrics(for: activeQueue[idx], generation: resolveGeneration)
            }
        }
    }

    private static var stateFileURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Kite", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("player-state.json")
    }
}
#endif
