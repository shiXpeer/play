import ServiceManagement
import SwiftUI

struct PlayerAppIcon: View {
    let icon: NSImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct PlayerSettings: View {
    @ObservedObject var model: AppController
    let onContentHeightChange: (CGFloat) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !model.mediaKeysActive { mappingStatus }
                general
                playback
                players
                if let discovered = model.discovered {
                    discoveredPlayers(discovered)
                }
                footer
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 22)
            .frame(maxWidth: 650)
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height.rounded(.up) } action: {
                onContentHeightChange($0)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(nsImage: PlayMark.image(playing: nil))
                .renderingMode(.template)
                .foregroundStyle(PlayMark.gold)
                .frame(width: 38, height: 38)
                .background(PlayMark.gold.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                .accessibilityHidden(true)
            Text("Shixpeer Play")
                .font(.title2.weight(.semibold))
        }
        .accessibilityAddTraits(.isHeader)
    }

    private var mappingStatus: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "keyboard")
                .foregroundStyle(PlayMark.gold)
            VStack(alignment: .leading, spacing: 4) {
                Text("Media key mapping unavailable").font(.callout.weight(.semibold))
                Text("Connect a keyboard or check for conflicting key mappings.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Check Again", action: model.refreshMediaKeys)
        }
        .padding(12)
        .settingsCard()
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("General")
            VStack(alignment: .leading, spacing: 0) {
                toggleRow("Launch at Login", icon: "power",
                          value: Binding(get: { model.launchesAtLogin }, set: model.setLaunchAtLogin))
                if model.loginItemStatus == .requiresApproval {
                    Button("Open Login Items", action: SMAppService.openSystemSettingsLoginItems)
                        .buttonStyle(.link)
                        .help("Approve Shixpeer Play in macOS Login Items.")
                        .padding(.horizontal, 12)
                        .padding(.bottom, 9)
                }
                if let error = model.loginItemError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 9)
                }
            }
            .settingsCard()
        }
    }

    private var footer: some View {
        VStack(alignment: .trailing, spacing: 10) {
            Divider()
            Button(action: model.quit) {
                Label("Exit", systemImage: "rectangle.portrait.and.arrow.right")
            }
            .help("Quit Shixpeer Play")
        }
    }

    private var playback: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Playback")
            VStack(spacing: 0) {
                toggleRow("Show mini player on media key presses", icon: "rectangle.on.rectangle",
                          value: $model.showBanner)
                if model.players.first(where: { $0.id == model.selectedID })?.supportsVolumeFade == true {
                    Divider().padding(.horizontal, 12)
                    toggleRow("Fade audio on play and pause", icon: "waveform", value: $model.fadeAudio)
                }
            }
            .settingsCard()
        }
    }

    private var players: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Players")
            Text("Choose which app receives media keys.")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(model.players) { player in
                    playerRow(player)
                }

                Capsule().fill(.primary.opacity(0.09)).frame(height: 1)
                    .padding(.horizontal, 16)
                HStack(spacing: 8) {
                    Button(action: model.scan) { Label("Find Installed Players", systemImage: "magnifyingglass") }
                    Spacer(minLength: 8)
                    Button(action: model.chooseApplication) { Label("Add App…", systemImage: "plus") }
                }
                .padding(12)
            }
            .settingsCard()
        }
    }

    private func discoveredPlayers(_ players: [Player]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Installed Players")
            if players.isEmpty {
                Text("No other known players found.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(players) { player in
                        if player.id != players.first?.id { Divider().padding(.horizontal, 12) }
                        HStack(spacing: 10) {
                            PlayerAppIcon(icon: player.appIcon, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(player.name)
                                if let detail = playbackSupportDetail(for: player) {
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Add") { model.add(player) }
                                .accessibilityLabel("Add \(player.name)")
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }
                .settingsCard()
            }
        }
    }

    private func playerRow(_ player: Player) -> some View {
        let selected = model.selectedID == player.id
        return HStack(spacing: 10) {
            Button {
                model.selectedID = player.id
            } label: {
                HStack(spacing: 10) {
                    PlayerAppIcon(icon: player.appIcon, size: 29)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.name).font(.callout.weight(selected ? .semibold : .regular))
                        if let detail = playbackSupportDetail(for: player) {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(selected ? PlayMark.gold : Color.secondary.opacity(0.55))
                        .frame(width: 20)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.name)
            .accessibilityValue([selected ? "Selected player" : nil, playbackSupportDetail(for: player)]
                .compactMap { $0 }.joined(separator: ", "))
            Group {
                if player.id == Player.music.id {
                    Color.clear.accessibilityHidden(true)
                } else {
                    Button { model.remove(player) } label: {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Remove \(player.name)")
                    .help("Remove \(player.name)")
                }
            }
            .frame(width: 24, height: 24)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 9)
                    .fill(PlayMark.gold.opacity(0.10))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
            }
        }
    }

    private func toggleRow(_ title: String, icon: String, value: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 12)
            Toggle(title, isOn: value)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func playbackSupportDetail(for player: Player) -> String? {
        if player.usesSafariMediaRemote { return "Requires Safari to be the current Now Playing app." }
        return player.supportsPlaybackControl ? nil : "Playback control unavailable"
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    func settingsCard() -> some View {
        background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.primary.opacity(0.08))
                    .allowsHitTesting(false)
            }
    }
}
