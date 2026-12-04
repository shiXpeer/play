import AppKit
import OSLog

@MainActor
final class PlaybackController {
    struct Context {
        let player: Player
        let players: [Player]
        let anchor: NSStatusBarButton?
        let showBanner: Bool
        let fadeAudio: Bool
    }

    private let playerQueue: DispatchQueue
    private let context: () -> Context?
    private let canHandleKey: () -> Bool
    private let onIconChange: (Bool?) -> Void
    private let cancelIconRefresh: () -> Void
    private let refreshIcon: () -> Void
    private let openSettings: () -> Void
    private let selectPlayer: (Player.ID) -> Void
    private let log = Logger(subsystem: "shixpeer.play", category: "Playback")
    private let volumeMemory = FadeVolumeMemory()

    private lazy var banner = TrackBanner(
        onAction: { [weak self] action in self?.handle(action) },
        onSettings: openSettings,
        onAirPlay: { [weak self] in self?.openAirPlay() },
        onAirPlayBack: { [weak self] in self?.closeAirPlay() },
        onSelectPlayer: selectPlayer,
        onDismissOutside: { [weak self] in self?.dismissMiniPlayer() }
    )
    private lazy var airPlay = MusicAirPlayController(queue: playerQueue)
    private var showingAirPlay = false
    private var currentTrack: Track?
    private var currentArtwork: NSImage?
    private var playbackError: String?

    // A new request invalidates earlier polls. A pending command is still on the
    // player queue; a dismissed request cannot reopen the banner when Play arrives.
    private var requestID = UUID()
    private var pendingCommand: UUID?
    private var dismissedRequest: UUID?
    private var bannerTask: Task<Void, Never>?

    // The icon can move ahead of the player. A failure restores the last confirmed state.
    // The banner's loading indicator can outlast the command while waiting for track data.
    private var playbackIconState: Bool?
    private var confirmedPlaybackState: Bool?
    private var updatingBanner = false

    // Ignore more keys for a player until its application launch returns.
    private var launchInProgress: Set<Player.ID> = []

    var hasPendingCommand: Bool { pendingCommand != nil }

    init(playerQueue: DispatchQueue, context: @escaping () -> Context?,
         canHandleKey: @escaping () -> Bool, onIconChange: @escaping (Bool?) -> Void,
         cancelIconRefresh: @escaping () -> Void, refreshIcon: @escaping () -> Void,
         openSettings: @escaping () -> Void, selectPlayer: @escaping (Player.ID) -> Void) {
        self.playerQueue = playerQueue
        self.context = context
        self.canHandleKey = canHandleKey
        self.onIconChange = onIconChange
        self.cancelIconRefresh = cancelIconRefresh
        self.refreshIcon = refreshIcon
        self.openSettings = openSettings
        self.selectPlayer = selectPlayer
    }

    func selectionDidChange() {
        let keepBanner = banner.isVisible
        cancelBanner(hide: !keepBanner)
        currentTrack = nil
        currentArtwork = nil
        confirmedPlaybackState = nil
        playbackError = nil
        showingAirPlay = false
        setPlaybackIcon(nil)
        if keepBanner { openMiniPlayer() }
    }

    func confirmPlaybackState(_ playing: Bool?) {
        confirmedPlaybackState = playing
        setPlaybackIcon(playing)
        if banner.isVisible { renderBanner(restartTimer: false) }
    }

    private func setPlaybackIcon(_ playing: Bool?) {
        playbackIconState = playing
        onIconChange(playing)
    }

    func suspend() {
        cancelBanner(hide: false)
        showingAirPlay = false
        banner.hide(animated: false)
    }

    func hideBanner() { banner.hide() }

    func closeMiniPlayer() {
        dismissMiniPlayer()
        hideBanner()
    }

    func toggleMiniPlayer() {
        if banner.isVisible {
            closeMiniPlayer()
        } else {
            openMiniPlayer()
        }
    }

    private func openMiniPlayer() {
        if !banner.isVisible { showingAirPlay = false }
        dismissedRequest = nil
        guard let player = context()?.player else { return }
        let running = player.runningApplication
        let alreadyUpdating = updatingBanner || pendingCommand != nil
        updatingBanner = alreadyUpdating || (running != nil && player.eventSuite != nil)
        renderBanner()
        guard !alreadyUpdating, let running, player.eventSuite != nil else { return }
        bannerTask?.cancel()
        readBanner(for: PlayerConnection(player: player, pid: running.processIdentifier),
                   action: nil, request: requestID)
    }

    private func openAirPlay() {
        guard banner.isVisible, context()?.player.id == Player.music.id else { return }
        showingAirPlay = true
        renderBanner()
        airPlay.refresh()
    }

    private func closeAirPlay() {
        showingAirPlay = false
        if banner.isVisible { renderBanner() }
    }

    func handle(_ action: MediaAction) {
        guard canHandleKey() else { return }
        log.notice("Received media hotkey")
        guard let context = context(), !launchInProgress.contains(context.player.id) else { return }
        let player = context.player
        guard player.supportsPlaybackControl else {
            if context.showBanner || banner.isVisible { renderBanner() }
            return
        }
        let running = player.runningApplication
        // Previous/Next act on an existing playback session.
        guard running != nil || action == .toggle else { return }

        let wasPlaying = playbackIconState
        let pausing = action == .toggle && running != nil && wasPlaying == true
        let waitForPlayState = action == .toggle && running != nil && wasPlaying == nil
        cancelBanner(hide: false)
        cancelIconRefresh()
        playbackError = nil
        let id = requestID
        pendingCommand = id
        updatingBanner = !pausing
        if action == .toggle {
            if running == nil {
                setPlaybackIcon(true)
            } else if let wasPlaying {
                setPlaybackIcon(!wasPlaying)
            }
        }
        if banner.isVisible || (context.showBanner && !pausing && !waitForPlayState) {
            renderBanner(restartTimer: !pausing)
        }
        if let running {
            perform(action, player: player, pid: running.processIdentifier, request: id,
                    pausing: pausing, revealOnPlay: waitForPlayState)
            return
        }

        guard let url = player.url else {
            pendingCommand = nil
            setPlaybackIcon(confirmedPlaybackState)
            showPlaybackIssue("\(player.name) could not be found.")
            return
        }
        launchInProgress.insert(player.id)
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [weak self] app, error in
            Task { @MainActor in
                guard let self else { return }
                self.launchInProgress.remove(player.id)
                guard self.context()?.player.id == player.id, self.requestID == id else { return }
                if let app {
                    self.perform(.play, player: player, pid: app.processIdentifier, request: id)
                } else {
                    self.pendingCommand = nil
                    self.setPlaybackIcon(self.confirmedPlaybackState)
                    self.showPlaybackIssue(error?.localizedDescription ?? "Could not open \(player.name).")
                }
            }
        }
    }

    private func perform(_ action: MediaAction, player: Player, pid: pid_t, request: UUID,
                         pausing: Bool = false, revealOnPlay: Bool = false) {
        let connection = PlayerConnection(player: player, pid: pid)
        let fade = context()?.fadeAudio == true
        playerQueue.async { [weak self, log, volumeMemory] in
            do {
                try connection.send(action, fade: fade, volumeMemory: volumeMemory)
                if player.usesSafariMediaRemote {
                    log.notice("Submitted MediaRemote command to Safari’s media session")
                } else {
                    log.notice("Playback command accepted by player")
                }
            } catch {
                let code = (error as NSError).code
                log.error("Playback command failed: \(code)")
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.requestID == request else { return }
                    self.pendingCommand = nil
                    self.setPlaybackIcon(self.confirmedPlaybackState)
                    self.refreshIcon()
                    if let message = automationDeniedMessage(for: error, player: player) {
                        self.showPlaybackIssue(message)
                    } else if let mediaError = error as? MediaEventError {
                        self.showPlaybackIssue(mediaError.localizedDescription)
                    } else {
                        self.showPlaybackIssue("Could not control \(player.name) (error \(code)).")
                    }
                }
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self, self.requestID == request else { return }
                self.pendingCommand = nil
                if pausing {
                    self.updatingBanner = false
                    self.refreshIcon()
                    return
                }
                let playAction = action == .play || action == .toggle
                guard player.eventSuite != nil, self.banner.isVisible || playAction else {
                    self.refreshIcon()
                    self.updatingBanner = false
                    if self.banner.isVisible { self.renderBanner() }
                    return
                }
                self.readBanner(for: connection, action: action, request: request, revealOnPlay: revealOnPlay)
            }
        }
    }

    private func readBanner(for connection: PlayerConnection, action: MediaAction?, request: UUID,
                            revealOnPlay: Bool = false) {
        bannerTask = Task { [weak self, playerQueue] in
            let playAction = action == .toggle || action == .play
            let isMusic = connection.player.id == Player.music.id
            let switchingTrack = action == .previous || action == .next
            let priorTrack = self?.currentTrack

            // These are gaps between polls in milliseconds. Cold Play gets three seconds
            // because Music can report "stopped" before its queue starts.
            let delays = action == .play ? [0, 700, 900, 1_400] : [0, 140, 400]

            for (index, delay) in delays.enumerated() {
                if delay > 0 { try? await Task.sleep(for: .milliseconds(delay)) }
                guard !Task.isCancelled, let self else { return }
                let visible = self.banner.isVisible
                let canReveal = revealOnPlay && self.context()?.showBanner == true && self.dismissedRequest != request
                let lastAttempt = index == delays.count - 1
                let poll = PlaybackPoll(action: action, isMusic: isMusic, index: index, isLast: lastAttempt)

                let result = await withCheckedContinuation { continuation in
                    playerQueue.async {
                        let playing = connection.playbackState()
                        // Music can acknowledge Play before loading the track. Retry once
                        // on the second poll; later polls only read state.
                        if poll.shouldRetryPlay(playing: playing) {
                            try? connection.send(.play)
                        }
                        let shouldReadTrack = visible || (canReveal && playing == true)
                        let track = shouldReadTrack ? connection.track() : nil
                        let shouldCheckQueue = playing == false && lastAttempt && isMusic
                        let hasCurrentTrack = track != nil || (shouldCheckQueue && connection.hasCurrentTrack())
                        continuation.resume(returning: PlaybackPollResult(
                            playing: playing, track: track, hasCurrentTrack: hasCurrentTrack
                        ))
                    }
                }
                guard !Task.isCancelled, request == self.requestID else { return }

                if let playing = result.playing, action != .play || playing || lastAttempt {
                    self.confirmPlaybackState(playing)
                }
                let shouldReveal = canReveal && result.playing == true && !self.banner.isVisible
                    && self.dismissedRequest != request && self.context()?.showBanner == true
                if shouldReveal { self.renderBanner() }

                let canShowTrack = !playAction || result.playing == true || action == .toggle
                if let track = result.track, canShowTrack {
                    let isPriorTrack = priorTrack?.title == track.title && priorTrack?.artist == track.artist
                    if switchingTrack, !lastAttempt, isPriorTrack { continue }
                    self.updatingBanner = false
                    await self.showTrack(track, request: request)
                    return
                }

                let wantsTrack = visible || canReveal
                let enoughState = result.playing == true || (action == .toggle && !isMusic)
                if !wantsTrack && enoughState {
                    self.updatingBanner = false
                    return
                }
                guard lastAttempt else { continue }
                self.updatingBanner = false
                if let message = poll.startupIssue(for: result) {
                    self.showPlaybackIssue(message)
                } else if self.banner.isVisible {
                    self.currentTrack = nil
                    self.currentArtwork = nil
                    self.renderBanner()
                }
            }
        }
    }

    private func showTrack(_ track: Track, request: UUID) async {
        currentTrack = track
        currentArtwork = track.artwork.flatMap(NSImage.init(data:))
        if banner.isVisible {
            renderBanner()
            log.notice("Track banner displayed")
        }
        guard currentArtwork == nil, let url = track.artworkURL, url.scheme == "https",
              let host = url.host, host == "i.scdn.co" || host.hasSuffix(".scdn.co") else { return }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 2
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        if let (data, _) = try? await session.data(from: url),
           !Task.isCancelled, request == requestID, let cover = NSImage(data: data) {
            currentArtwork = cover
            if banner.isVisible { renderBanner(restartTimer: false) }
        }
    }

    private func showPlaybackIssue(_ message: String) {
        updatingBanner = false
        playbackError = message
        guard dismissedRequest != requestID else { return }
        renderBanner()
        log.notice("Playback status banner displayed")
    }

    private func dismissMiniPlayer() {
        dismissedRequest = requestID
        showingAirPlay = false
    }

    private func renderBanner(restartTimer: Bool = true) {
        guard let context = context() else { return }
        let content = TrackBanner.Content(
            selectedPlayer: context.player, players: context.players, track: currentTrack, artwork: currentArtwork,
            message: playbackError, updating: updatingBanner, playing: playbackIconState == true,
            canSkip: context.player.runningApplication != nil, airPlay: showingAirPlay ? airPlay : nil
        )
        banner.show(content, anchor: context.anchor, restartTimer: restartTimer)
    }

    private func cancelBanner(hide: Bool = true) {
        requestID = UUID()
        pendingCommand = nil
        updatingBanner = false
        bannerTask?.cancel()
        bannerTask = nil
        if hide { banner.hide() }
    }
}


struct PlaybackPollResult {
    let playing: Bool?
    let track: Track?
    let hasCurrentTrack: Bool
}

struct PlaybackPoll {
    let action: MediaAction?
    let isMusic: Bool
    let index: Int
    let isLast: Bool

    func shouldRetryPlay(playing: Bool?) -> Bool {
        isMusic && action == .play && index == 1 && playing == false
    }

    func startupIssue(for result: PlaybackPollResult) -> String? {
        let triedToPlay = action == .play || action == .toggle
        let needsMessage = action == .play || !result.hasCurrentTrack
        guard isLast, isMusic, triedToPlay, result.playing == false, needsMessage else { return nil }

        if result.hasCurrentTrack {
            return "Apple Music opened, but playback hasn’t started. Try playing the track in Music."
        }
        return "Apple Music has no track to play. Choose a song in Music, then press Play again."
    }
}
