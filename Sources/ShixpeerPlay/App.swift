import AppKit
import CoreGraphics
import OSLog
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@main
struct ShixpeerPlay {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppController()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
final class AppController: NSObject, NSApplicationDelegate, ObservableObject {
    @Published private(set) var players: [Player]
    @Published var selectedID: String {
        didSet {
            guard selectedID != oldValue else { return }
            defaults.set(selectedID, forKey: "selectedPlayer")
            playback.selectionDidChange()
            refreshPlaybackIcon()
        }
    }
    @Published var showBanner: Bool {
        didSet {
            defaults.set(showBanner, forKey: "showTrackBanner")
            if !showBanner { playback.hideBanner() }
        }
    }
    @Published var fadeAudio: Bool {
        didSet { defaults.set(fadeAudio, forKey: "fadeAudio") }
    }
    @Published private(set) var loginItemStatus = SMAppService.mainApp.status
    @Published private(set) var loginItemError: String?
    @Published private(set) var mediaKeysActive = false
    @Published private(set) var discovered: [Player]? = nil

    private let log = Logger(subsystem: "shixpeer.play", category: "Playback")
    private var screenLocked = false
    private var quitting = false
    private var workspaceObservers: [NSObjectProtocol] = []

    private static let screenDidLock = Notification.Name("com.apple.screenIsLocked")
    private static let screenDidUnlock = Notification.Name("com.apple.screenIsUnlocked")
    private let defaults = UserDefaults.standard
    private let playerQueue = DispatchQueue(label: "shixpeer.play.apple-events", qos: .userInitiated)
    private lazy var keys = MediaKeys { [weak self] action in self?.playback.handle(action) }
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var playbackIconState: Bool?
    private var iconTask: Task<Void, Never>?
    private var settings: NSWindow?
    private var settingsContentHeight: CGFloat?

    private lazy var playback = PlaybackController(
        playerQueue: playerQueue,
        context: { [weak self] in
            guard let self, let player = self.players.first(where: { $0.id == self.selectedID }) else { return nil }
            return PlaybackController.Context(
                player: player, players: self.players, anchor: self.statusItem?.button,
                showBanner: self.showBanner, fadeAudio: self.fadeAudio
            )
        },
        canHandleKey: { [weak self] in self?.canMapMediaKeys == true },
        onIconChange: { [weak self] playing in self?.setPlaybackIcon(playing) },
        cancelIconRefresh: { [weak self] in self?.iconTask?.cancel() },
        refreshIcon: { [weak self] in self?.refreshPlaybackIcon() },
        openSettings: { [weak self] in self?.openSettings() },
        selectPlayer: { [weak self] id in self?.selectedID = id }
    )

    override init() {
        var stored: [Player] = [.music]
        if let data = defaults.data(forKey: "players") {
            do {
                stored = try JSONDecoder().decode([Player].self, from: data)
            } catch {
                log.error("Could not decode saved players: \(error.localizedDescription, privacy: .public)")
            }
        }
        let initialPlayers = stored.contains(where: { $0.id == Player.music.id })
            ? stored : [.music] + stored
        players = initialPlayers
        let saved = defaults.string(forKey: "selectedPlayer")
        selectedID = initialPlayers.first(where: { $0.id == saved })?.id ?? Player.music.id
        showBanner = defaults.object(forKey: "showTrackBanner") as? Bool ?? true
        fadeAudio = defaults.object(forKey: "fadeAudio") as? Bool ?? true
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Shixpeer Play", action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q")
        statusMenu = menu
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item
        observeSession()
        refreshMediaKeys()
        setPlaybackIcon(nil)
        refreshPlaybackIcon()
    }

    private func observeSession() {
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenDidLock(_:)),
                                name: Self.screenDidLock, object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(screenDidUnlock(_:)),
                                name: Self.screenDidUnlock, object: nil, suspensionBehavior: .deliverImmediately)

        for name in Player.popular.compactMap(\.playbackNotification) {
            distributed.addObserver(self, selector: #selector(playerStateDidChange(_:)),
                                    name: name, object: nil, suspensionBehavior: .coalesce)
        }

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self, app?.bundleIdentifier == self.selectedID else { return }
                    self.refreshPlaybackIcon()
                }
            })
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMediaKeys() }
            })
        }
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.suspendMediaKeys() }
        })
    }

    @objc private func screenDidLock(_ notification: Notification) {
        screenLocked = true
        suspendMediaKeys()
    }

    @objc private func screenDidUnlock(_ notification: Notification) {
        screenLocked = false
        refreshMediaKeys()
        refreshPlaybackIcon()
    }

    private func suspendMediaKeys() {
        let wasActive = mediaKeysActive
        keys.stop()
        mediaKeysActive = false
        playback.suspend()
        iconTask?.cancel()
        if wasActive { log.notice("HID media keys released for inactive or locked session") }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        refreshMediaKeys()
        loginItemStatus = SMAppService.mainApp.status
    }

    var launchesAtLogin: Bool {
        loginItemStatus == .enabled || loginItemStatus == .requiresApproval
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginItemStatus = service.status
        loginItemError = nil
        guard enabled != launchesAtLogin else { return }
        defer { loginItemStatus = service.status }
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            loginItemError = error.localizedDescription
        }
    }

    func quit() {
        NSApp.terminate(self)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        quitting = true
        suspendMediaKeys()
        // Let an in-flight fade restore the player's volume before exiting.
        playerQueue.async {
            DispatchQueue.main.async { sender.reply(toApplicationShouldTerminate: true) }
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        keys.stop()
        DistributedNotificationCenter.default().removeObserver(self)
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
    }

    private var canMapMediaKeys: Bool {
        guard !quitting, !screenLocked,
              let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        let locked = session["CGSSessionScreenIsLocked"] as? Bool ?? false
        let onConsole = session[kCGSessionOnConsoleKey as String] as? Bool ?? false
        return onConsole && !locked
    }

    func refreshMediaKeys() {
        guard canMapMediaKeys else {
            suspendMediaKeys()
            return
        }
        keys.start()
        mediaKeysActive = keys.isEnabled
    }

    @objc private func playerStateDidChange(_ notification: Notification) {
        guard players.first(where: { $0.id == selectedID })?.playbackNotification == notification.name else {
            return
        }
        refreshPlaybackIcon()
    }

    private func refreshPlaybackIcon() {
        iconTask?.cancel()
        guard canMapMediaKeys, !playback.hasPendingCommand,
              let player = players.first(where: { $0.id == selectedID }) else { return }
        guard let running = player.runningApplication else {
            playback.confirmPlaybackState(false)
            return
        }
        guard player.eventSuite != nil else {
            playback.confirmPlaybackState(nil)
            return
        }

        let connection = PlayerConnection(player: player, pid: running.processIdentifier)
        iconTask = Task { [weak self, playerQueue] in
            // A fade or track change can emit several player notifications close together.
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            let playing = await withCheckedContinuation { continuation in
                playerQueue.async { continuation.resume(returning: connection.playbackState()) }
            }
            guard !Task.isCancelled, let self else { return }
            if let playing { self.playback.confirmPlaybackState(playing) }
        }
    }

    private func setPlaybackIcon(_ playing: Bool?) {
        guard let button = statusItem?.button,
              button.image == nil || playbackIconState != playing else { return }
        playbackIconState = playing
        button.image = PlayMark.image(playing: playing)
        let state = playing.map { $0 ? "playing" : "paused or stopped" } ?? "playback state unavailable"
        button.setAccessibilityLabel("Shixpeer Play, \(state)")
        log.notice("Playback icon updated: \(state, privacy: .public)")
    }

    @objc private func statusItemClicked() {
        guard let button = statusItem?.button else { return }
        let event = NSApp.currentEvent
        let controlClick = event?.type == .leftMouseUp && event?.modifierFlags.contains(.control) == true
        if event?.type == .rightMouseUp || controlClick {
            playback.closeMiniPlayer()
            statusMenu?.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height), in: button)
            return
        }
        playback.toggleMiniPlayer()
    }

    func scan() {
        discovered = Player.popular.filter { candidate in
            !players.contains { $0.id == candidate.id } && candidate.url != nil
        }
    }

    func add(_ player: Player) {
        guard !players.contains(where: { $0.id == player.id }) else { return }
        players.append(player)
        discovered?.removeAll { $0.id == player.id }
        savePlayers()
    }

    func remove(_ player: Player) {
        guard player.id != Player.music.id else { return }
        players.removeAll { $0.id == player.id }
        if selectedID == player.id { selectedID = Player.music.id }
        savePlayers()
    }

    func chooseApplication() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.applicationBundle]
        picker.canChooseDirectories = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard let settings else { return }
        picker.beginSheetModal(for: settings) { [weak self] response in
            guard response == .OK, let url = picker.url, let player = Player(url: url) else { return }
            self?.add(player)
        }
    }

    private func savePlayers() {
        do {
            defaults.set(try JSONEncoder().encode(players), forKey: "players")
        } catch {
            log.error("Could not encode saved players: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func fitSettingsWindow(_ window: NSWindow, to contentHeight: CGFloat) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame.insetBy(dx: 0, dy: 8)
        let contentRect = window.contentRect(forFrameRect: window.frame)
        let chromeHeight = window.frame.height - contentRect.height
        let minHeight = window.contentMinSize.height + chromeHeight
        let height = min(visible.height, max(minHeight, contentHeight + chromeHeight))
        let top = min(window.frame.maxY, visible.maxY)
        var frame = window.frame
        frame.size.height = height
        frame.origin.y = max(visible.minY, top - height)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    @objc private func openSettings() {
        playback.closeMiniPlayer()
        refreshMediaKeys()
        loginItemStatus = SMAppService.mainApp.status
        if settings == nil {
            let root = PlayerSettings(model: self) { [weak self] height in
                DispatchQueue.main.async {
                    guard let self, height.isFinite, height > 0 else { return }
                    self.settingsContentHeight = height
                    if let window = self.settings, window.isVisible {
                        self.fitSettingsWindow(window, to: height)
                    }
                }
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.title = "Shixpeer Play Settings"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 520, height: 470))
            window.contentMinSize = NSSize(width: 450, height: 360)
            window.contentMaxSize.width = 720
            window.isReleasedWhenClosed = false
            window.center()
            settings = window
        }
        NSApp.activate()
        if let settings, let settingsContentHeight {
            fitSettingsWindow(settings, to: settingsContentHeight)
        }
        settings?.makeKeyAndOrderFront(nil)
    }
}
