import AppKit
import SwiftUI

@MainActor
final class TrackBanner {
    struct Content {
        let selectedPlayer: Player
        let players: [Player]
        let track: Track?
        let artwork: NSImage?
        let message: String?
        let updating: Bool
        let playing: Bool
        let canSkip: Bool
        let airPlay: MusicAirPlayController?
    }

    private let onAction: (MediaAction) -> Void
    private let onSettings: () -> Void
    private let onAirPlay: () -> Void
    private let onAirPlayBack: () -> Void
    private let onSelectPlayer: (Player.ID) -> Void
    private let onDismissOutside: () -> Void
    private var panel: NSPanel?
    private var view: BannerHostingView?
    private var dismissal: Task<Void, Never>?
    private weak var anchor: NSStatusBarButton?
    private var localClicks: Any?
    private var outsideClicks: Any?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var focusDismissal: Task<Void, Never>?
    private var lastSpaceChange: ContinuousClock.Instant?
    private var fadeOutID: UUID?
    private var canKeepOpenOnHover = false
    private var pickerClosedOnMouseDown = false
    private var pickerPanel: NSPanel?
    private var pickerView: PanelHostingView<PlayerPickerView>?

    fileprivate static let panelPadding: CGFloat = 13
    private static let menuBarAnchorTolerance: CGFloat = 26
    private static let pickerTopOffset: CGFloat = 43
    // Leave enough time to read a track title before the banner closes.
    private static let bannerReadingTime: Duration = .seconds(4)
    // Let Spaces and the foreground application settle before dismissing the banner.
    private static let spaceChangeGrace: Duration = .milliseconds(500)
    private static let focusDismissalDelay: Duration = .milliseconds(300)

    var isVisible: Bool { panel?.isVisible == true && fadeOutID == nil }
    private var animateOpacity: Bool { !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(onAction: @escaping (MediaAction) -> Void, onSettings: @escaping () -> Void,
         onAirPlay: @escaping () -> Void, onAirPlayBack: @escaping () -> Void,
         onSelectPlayer: @escaping (Player.ID) -> Void, onDismissOutside: @escaping () -> Void) {
        self.onAction = onAction
        self.onSettings = onSettings
        self.onAirPlay = onAirPlay
        self.onAirPlayBack = onAirPlayBack
        self.onSelectPlayer = onSelectPlayer
        self.onDismissOutside = onDismissOutside
    }

    func show(_ content: Content, anchor: NSStatusBarButton?, restartTimer: Bool = true) {
        guard let anchor, anchor.window?.screen != nil else { return }
        self.anchor = anchor
        let involvesAirPlay = content.airPlay != nil || view?.rootView.content.airPlay != nil
        if content.players.count < 2 || content.airPlay != nil { closePlayerPicker() }
        let root = BannerView(
            content: content, choosingPlayer: pickerPanel != nil,
            onAction: { [weak self] action in
                self?.dismissPlayerPicker()
                self?.onAction(action)
            },
            onSettings: onSettings, onAirPlay: onAirPlay, onAirPlayBack: onAirPlayBack,
            togglePlayerPicker: { [weak self] in self?.togglePlayerPicker() },
            onAirPlaySizeChange: { [weak self] size in
                DispatchQueue.main.async { self?.resizeAirPlay(to: size) }
            }
        )
        let hostingView: BannerHostingView
        if let view {
            view.rootView = root
            hostingView = view
        } else {
            hostingView = BannerHostingView(rootView: root)
            hostingView.hoverChanged = { [weak self] hovering in
                guard let self else { return }
                if hovering {
                    self.dismissal?.cancel()
                    self.dismissal = nil
                    if self.canKeepOpenOnHover, let panel = self.panel {
                        self.fadeOutID = nil
                        self.canKeepOpenOnHover = false
                        self.setOpacity(1, of: panel, duration: 0.13)
                    }
                } else {
                    self.scheduleDismissal(afterMouseExit: true)
                }
            }
        }

        let size = hostingView.fittingSize
        guard let frame = bannerFrame(for: size) else { return }
        if let panel {
            if fadeOutID != nil {
                fadeOutID = nil
                canKeepOpenOnHover = false
                setOpacity(1, of: panel, duration: 0.13)
            }
            resize(panel, to: frame, animateHeight: involvesAirPlay)
        } else {
            let panel = MiniPlayerPanel(contentRect: frame,
                                        styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.becomesKeyOnlyIfNeeded = true
            panel.level = .popUpMenu
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            panel.contentView = GlassSurface(content: hostingView, size: size, cornerRadius: 19)
            hostingView.setAccessibilityLabel("Shixpeer Play mini player")
            self.view = hostingView
            self.panel = panel
            panel.alphaValue = animateOpacity ? 0 : 1
            panel.orderFrontRegardless()
            beginObservingDismissal()
            setOpacity(1, of: panel, duration: 0.13)
        }
        if pickerPanel != nil { showPlayerPicker(for: content) }
        if restartTimer { scheduleDismissal() }
    }

    private func resizeAirPlay(to size: CGSize) {
        guard isVisible, view?.rootView.content.airPlay != nil, let panel,
              size.width > 0, size.height > 0, let frame = bannerFrame(for: size) else { return }
        resize(panel, to: frame, animateHeight: true)
    }

    private func resize(_ panel: NSPanel, to frame: NSRect, animateHeight: Bool) {
        guard panel.frame != frame else { return }
        let shouldAnimate = animateHeight && panel.isVisible &&
            abs(panel.frame.height - frame.height) >= 1 &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.setFrame(frame, display: true, animate: shouldAnimate)
    }

    private func bannerFrame(for size: CGSize) -> NSRect? {
        guard let anchor, let window = anchor.window, let screen = window.screen else { return nil }
        let button = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let visible = screen.visibleFrame
        // The status button's bottom edge can overlap the top of the visible frame
        // by this much and still count as a menu bar anchor.
        let anchorInMenuBar = button.minY >= visible.maxY - Self.menuBarAnchorTolerance && button.midY <= screen.frame.maxY + 2
        let center = anchorInMenuBar ? button.midX : visible.maxX - size.width / 2 - 8
        let top = anchorInMenuBar ? min(button.minY, visible.maxY) : visible.maxY
        let x = min(max(center - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let y = max(visible.minY + 8, top - size.height - 6)
        return NSRect(origin: NSPoint(x: x, y: y), size: size)
    }

    private func togglePlayerPicker() {
        // The mouse-down already closes an open picker, including clicks on its trigger.
        if pickerClosedOnMouseDown, NSApp.currentEvent?.type == .leftMouseUp { return }
        guard isVisible, let content = view?.rootView.content, content.players.count > 1 else { return }
        if pickerPanel == nil {
            showPlayerPicker(for: content)
            show(content, anchor: anchor)
        } else {
            dismissPlayerPicker()
        }
    }

    private func dismissPlayerPicker() {
        guard pickerPanel != nil, let content = view?.rootView.content else { return }
        closePlayerPicker()
        show(content, anchor: anchor)
    }

    private func showPlayerPicker(for content: Content) {
        guard let panel, let screen = panel.screen ?? anchor?.window?.screen else { return }
        let root = PlayerPickerView(players: content.players, selectedID: content.selectedPlayer.id) {
            [weak self] id in self?.selectPlayer(id)
        }

        let hostingView: PanelHostingView<PlayerPickerView>
        if let pickerView {
            pickerView.rootView = root
            hostingView = pickerView
        } else {
            hostingView = PanelHostingView(rootView: root)
        }
        let size = hostingView.fittingSize
        let visible = screen.visibleFrame
        // Align with the picker button below the padded header.
        let x = min(panel.frame.minX + Self.panelPadding, visible.maxX - size.width - 8)
        let top = panel.frame.maxY - Self.pickerTopOffset
        let y = top - size.height
        let above = panel.frame.maxY - 8
        let fittedY = y >= visible.minY + 8
            ? y : min(max(above, visible.minY + 8), visible.maxY - size.height - 8)
        let frame = NSRect(origin: NSPoint(x: x, y: fittedY), size: size)

        if let pickerPanel {
            if pickerPanel.frame != frame { pickerPanel.setFrame(frame, display: true) }
        } else {
            let picker = MiniPlayerPanel(contentRect: frame,
                                         styleMask: [.borderless, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
            picker.isOpaque = false
            picker.backgroundColor = .clear
            picker.hasShadow = true
            picker.becomesKeyOnlyIfNeeded = true
            picker.level = panel.level
            picker.collectionBehavior = panel.collectionBehavior
            picker.contentView = GlassSurface(content: hostingView, size: size, cornerRadius: 12)
            self.pickerPanel = picker
            self.pickerView = hostingView
            panel.addChildWindow(picker, ordered: .above)
            picker.orderFrontRegardless()
        }
        dismissal?.cancel()
        dismissal = nil
    }

    private func selectPlayer(_ id: Player.ID) {
        guard pickerPanel != nil, let content = view?.rootView.content,
              content.players.contains(where: { $0.id == id }) else { return }
        closePlayerPicker()
        if id == content.selectedPlayer.id {
            show(content, anchor: anchor)
        } else {
            onSelectPlayer(id)
        }
    }

    private func closePlayerPicker() {
        guard let pickerPanel else { return }
        panel?.removeChildWindow(pickerPanel)
        pickerPanel.orderOut(nil)
        self.pickerPanel = nil
        pickerView = nil
    }

    private func beginObservingDismissal() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localClicks = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53, self.pickerPanel != nil {
                    self.dismissPlayerPicker()
                    return nil
                }
            } else {
                self.dismissForClick(event)
            }
            return event
        }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.dismissForClick(event)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lastSpaceChange = .now
                self?.focusDismissal?.cancel()
            }
        })
        workspaceObservers.append(workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, self.isVisible, let app,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
                self.scheduleFocusDismissal()
            }
        })
    }

    private func scheduleFocusDismissal() {
        focusDismissal?.cancel()
        // Switching Spaces can activate another app before or after the Space notification.
        if let lastSpaceChange, lastSpaceChange.duration(to: .now) < Self.spaceChangeGrace { return }
        focusDismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.focusDismissalDelay)
            guard !Task.isCancelled, let self, self.isVisible else { return }
            self.dismissOutside()
        }
    }

    private func dismissForClick(_ event: NSEvent) {
        pickerClosedOnMouseDown = false
        guard isVisible, let panel else { return }
        let location = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
        if let pickerPanel {
            if event.window === pickerPanel || pickerPanel.frame.contains(location) { return }
            pickerClosedOnMouseDown = event.window === panel && event.type == .leftMouseDown
            dismissPlayerPicker()
        }

        if event.window === panel || panel.frame.contains(location) { return }
        if let anchor, let window = anchor.window {
            let statusButton = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
            if statusButton.contains(location) { return }
        }
        dismissOutside()
    }

    private func dismissOutside() {
        onDismissOutside()
        hide()
    }

    private func scheduleDismissal(afterMouseExit: Bool = false) {
        dismissal?.cancel()
        dismissal = nil
        guard pickerPanel == nil, view?.rootView.content.airPlay == nil, let panel,
              afterMouseExit || !panel.frame.contains(NSEvent.mouseLocation) else { return }
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: Self.bannerReadingTime)
            guard !Task.isCancelled, let self, let panel = self.panel,
                  !panel.frame.contains(NSEvent.mouseLocation) else { return }
            self.hide(allowHover: true)
        }
    }

    func hide(animated: Bool = true, allowHover: Bool = false) {
        dismissal?.cancel()
        dismissal = nil
        guard let panel else { return }
        closePlayerPicker()
        guard animated, animateOpacity else {
            removePanel()
            return
        }

        let id = UUID()
        fadeOutID = id
        canKeepOpenOnHover = allowHover
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.fadeOutID == id else { return }
                self.removePanel()
            }
        })
    }

    private func setOpacity(_ opacity: CGFloat, of panel: NSPanel, duration: TimeInterval) {
        guard animateOpacity else {
            panel.alphaValue = opacity
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            panel.animator().alphaValue = opacity
        }
    }

    private func removePanel() {
        fadeOutID = nil
        canKeepOpenOnHover = false
        closePlayerPicker()
        if let localClicks { NSEvent.removeMonitor(localClicks) }
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
        workspaceObservers.removeAll()
        focusDismissal?.cancel()
        focusDismissal = nil
        lastSpaceChange = nil
        localClicks = nil
        outsideClicks = nil
        panel?.orderOut(nil)
        panel = nil
        view = nil
    }

}

private final class MiniPlayerPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    override func animationResizeTime(_ newFrame: NSRect) -> TimeInterval { 0.18 }
}

private class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class GlassSurface: NSVisualEffectView {
    init(content: NSView, size: NSSize, cornerRadius: CGFloat) {
        super.init(frame: NSRect(origin: .zero, size: size))
        // Keep the backdrop at full view opacity so WindowServer composites its blur.
        // The system material supplies the translucency and adapts to Reduce Transparency.
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active

        let diameter = 2 * cornerRadius + 1
        let mask = NSImage(size: NSSize(width: diameter, height: diameter), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius,
                                      bottom: cornerRadius, right: cornerRadius)
        mask.resizingMode = .stretch
        maskImage = mask

        content.frame = bounds
        content.autoresizingMask = [.width, .height]
        addSubview(content)
    }

    required init?(coder: NSCoder) { nil }
}

private final class BannerHostingView: PanelHostingView<BannerView> {
    var hoverChanged: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { hoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged?(false) }
}

private struct BannerView: View {
    let content: TrackBanner.Content
    let choosingPlayer: Bool
    let onAction: (MediaAction) -> Void
    let onSettings: () -> Void
    let onAirPlay: () -> Void
    let onAirPlayBack: () -> Void
    let togglePlayerPicker: () -> Void
    let onAirPlaySizeChange: (CGSize) -> Void

    var body: some View {
        if let airPlay = content.airPlay {
            MusicAirPlaySettings(model: airPlay, onBack: onAirPlayBack)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { onAirPlaySizeChange($0) }
        } else {
            miniPlayer
        }
    }

    private var miniPlayer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                playerPicker
                Spacer(minLength: 10)
                if content.selectedPlayer.id == Player.music.id {
                    control("airplay.audio", label: "AirPlay", action: onAirPlay)
                }
                control("gearshape", label: "Settings", action: onSettings)
            }

            if content.selectedPlayer.supportsPlaybackControl {
                HStack(spacing: 11) {
                    artwork
                    VStack(alignment: .leading, spacing: 4) {
                        Text(content.track?.title ?? (content.updating ? "Loading track…" : "No track available"))
                            .font(.headline)
                            .lineLimit(2)
                        if let artist = content.track?.artist, !artist.isEmpty {
                            Text(artist).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if let duration = content.track?.duration, let time = formattedDuration(duration) {
                            Text(time)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Duration \(time)")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
    
                    HStack(spacing: 4) {
                        control("backward.end.fill", label: "Previous",
                                enabled: content.canSkip) { onAction(.previous) }
                        control(content.playing ? "pause.fill" : "play.fill",
                                label: content.playing ? "Pause" : "Play", prominent: true,
                                loading: content.updating) { onAction(.toggle) }
                        control("forward.end.fill", label: "Next",
                                enabled: content.canSkip) { onAction(.next) }
                    }
                    .fixedSize()
                }
                .frame(minHeight: 58)
            } else {
                Label("Playback control unavailable for this app", systemImage: "play.slash")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            }

            if let message = content.message {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(TrackBanner.panelPadding)
        .frame(width: 394)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.52),
                    in: RoundedRectangle(cornerRadius: 19))
    }

    @ViewBuilder private var playerPicker: some View {
        if content.players.count > 1 {
            Button(action: togglePlayerPicker) {
                HStack(spacing: 7) {
                    playerLabel(content.selectedPlayer, size: 17)
                    Image(systemName: choosingPlayer ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 27)
                .background(.primary.opacity(choosingPlayer ? 0.13 : 0.07), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Choose player")
            .accessibilityValue(content.selectedPlayer.name)
            .help("Choose player")
        } else {
            playerLabel(content.selectedPlayer, size: 17)
        }
    }

    private func playerLabel(_ player: Player, size: CGFloat) -> some View {
        HStack(spacing: 7) {
            PlayerAppIcon(icon: player.appIcon, size: size)
            Text(player.name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
    }

    private var artwork: some View {
        Group {
            if let artwork = content.artwork {
                Image(nsImage: artwork).resizable().scaledToFit()
            } else {
                RoundedRectangle(cornerRadius: 9)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 25, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 9)
                            .strokeBorder(.primary.opacity(0.08))
                    }
            }
        }
        .frame(width: 58, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .accessibilityHidden(true)
    }

    private func control(_ symbol: String, label: String, enabled: Bool = true,
                         prominent: Bool = false, loading: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                if loading {
                    ProgressView().controlSize(.small).tint(.black.opacity(0.85))
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: prominent ? 14 : 12, weight: .semibold))
                        .foregroundStyle(prominent ? Color.black.opacity(0.85) : .primary)
                }
            }
            .frame(width: prominent ? 36 : 28, height: prominent ? 34 : 27)
            .background(prominent ? PlayMark.gold : Color.primary.opacity(0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(loading ? "Updating playback" : label)
        .help(label)
    }

    private func formattedDuration(_ value: Double) -> String? {
        guard value.isFinite, value > 0, value < Double(Int.max) else { return nil }
        let seconds = Int(value)
        if seconds >= 3600 {
            return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
        }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct PlayerPickerView: View {
    let players: [Player]
    let selectedID: Player.ID
    let selectPlayer: (Player.ID) -> Void
    @State private var hoveredPlayerID: Player.ID?

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(players) { player in
                    let selected = player.id == selectedID
                    Button { selectPlayer(player.id) } label: {
                        HStack(spacing: 8) {
                            PlayerAppIcon(icon: player.appIcon, size: 18)
                            Text(player.name).font(.caption.weight(selected ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 8)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(PlayMark.gold)
                            }
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 27)
                        .background(
                            selected ? PlayMark.gold.opacity(0.13) : Color.primary.opacity(hoveredPlayerID == player.id ? 0.09 : 0),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveredPlayerID = $0 ? player.id : nil }
                    .accessibilityLabel(player.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .frame(height: CGFloat(min(players.count, 5) * 29 - 2))
        .padding(5)
        .frame(width: 188)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.63),
                    in: RoundedRectangle(cornerRadius: 12))
    }
}
