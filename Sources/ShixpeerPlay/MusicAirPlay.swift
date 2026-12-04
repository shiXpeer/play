import AppKit
import CoreAudio
import CoreServices
import OSLog
import SwiftUI

struct MusicAirPlayOutput: Identifiable, Sendable {
    let id: Data
    let name: String
    let available: Bool
    let selected: Bool
    let followsSystemOutput: Bool
    let volume: Int32?
}

enum MusicAirPlayError: LocalizedError {
    case deviceUnavailable, noOutputSelected, musicUnavailable

    var errorDescription: String? {
        switch self {
        case .deviceUnavailable: "This output is no longer available. Refresh the list and try again."
        case .noOutputSelected: "Select another output before disconnecting this one."
        case .musicUnavailable: "Apple Music could not be opened."
        }
    }
}

@MainActor
final class MusicAirPlayController: ObservableObject {
    @Published private(set) var outputs: [MusicAirPlayOutput] = []
    @Published private(set) var volumes: [MusicAirPlayOutput.ID: Double] = [:]
    @Published private(set) var isLoading = false
    @Published private(set) var error: String?
    @Published private(set) var systemOutput: String?

    private static let audioSystem = AudioObjectID(kAudioObjectSystemObject)
    private var defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    private var outputListener: AudioObjectPropertyListenerBlock?

    private let log = Logger(subsystem: "shixpeer.play", category: "AirPlay")
    private let queue: DispatchQueue
    private var volumeTasks: [MusicAirPlayOutput.ID: Task<Void, Never>] = [:]

    init(queue: DispatchQueue) {
        self.queue = queue
    }

    func observeSystemOutput() {
        readSystemOutput()
        guard outputListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.readSystemOutput() }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            Self.audioSystem, &defaultOutputAddress, .main, listener
        )
        if status == noErr { outputListener = listener }
    }

    func stopObservingSystemOutput() {
        guard let outputListener else { return }
        AudioObjectRemovePropertyListenerBlock(Self.audioSystem, &defaultOutputAddress, .main, outputListener)
        self.outputListener = nil
    }

    private func readSystemOutput() {
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(Self.audioSystem, &defaultOutputAddress, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else {
            systemOutput = nil
            return
        }

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: name))
        let nameStatus = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name)
        systemOutput = nameStatus == noErr ? name?.takeRetainedValue() as String? : nil
    }

    func refresh() {
        readSystemOutput()
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            do {
                update(try await withMusic(launch: true) { try $0.airPlayOutputs(requestAccess: true) })
            } catch {
                show(error)
            }
        }
    }

    func select(_ output: MusicAirPlayOutput, selected: Bool) {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        Task {
            defer { isLoading = false }
            do {
                update(try await withMusic { try $0.selectAirPlayOutput(output.id, selected: selected) })
            } catch {
                show(error)
            }
        }
    }

    func setVolume(_ value: Double, for output: MusicAirPlayOutput) {
        guard value.isFinite else { return }
        let level = Int32(min(100, max(0, value.rounded())))
        guard volumes[output.id] != Double(level) else { return }
        volumes[output.id] = Double(level)
        volumeTasks[output.id]?.cancel()
        volumeTasks[output.id] = Task {
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled { volumeTasks[output.id] = nil }
            }
            do {
                let actual = try await withMusic { try $0.setAirPlayVolume(level, output: output.id) }
                if !Task.isCancelled { volumes[output.id] = Double(actual) }
            } catch {
                guard !Task.isCancelled else { return }
                volumeTasks[output.id] = nil
                if let current = try? await withMusic({ try $0.airPlayOutputs() }) { update(current) }
                show(error)
            }
        }
    }

    private func update(_ outputs: [MusicAirPlayOutput]) {
        self.outputs = outputs
        log.notice("Music returned \(outputs.count) outputs")
        var levels: [MusicAirPlayOutput.ID: Double] = [:]
        for output in outputs {
            if let pending = volumes[output.id], volumeTasks[output.id] != nil {
                levels[output.id] = pending
            } else if let volume = output.volume {
                levels[output.id] = Double(volume)
            }
        }
        volumes = levels
    }

    private func withMusic<Value: Sendable>(
        launch: Bool = false, _ operation: @escaping @Sendable (PlayerConnection) throws -> Value
    ) async throws -> Value {
        let app: NSRunningApplication
        if let running = Player.music.runningApplication {
            app = running
        } else {
            guard launch, let url = Player.music.url else { throw MusicAirPlayError.musicUnavailable }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }

        let connection = PlayerConnection(player: .music, pid: app.processIdentifier)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                continuation.resume(with: Result { try operation(connection) })
            }
        }
    }

    private func show(_ error: Error) {
        log.error("AirPlay command failed with code \((error as NSError).code)")
        self.error = automationDeniedMessage(for: error, player: .music) ?? error.localizedDescription
    }
}

struct MusicAirPlaySettings: View {
    @ObservedObject var model: MusicAirPlayController
    let onBack: () -> Void

    private let rowHeight: CGFloat = 40
    private let maxVisibleOutputs = 5

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Button(action: onBack) { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Back to mini player")
                    .help("Back to mini player")
                Image(systemName: "airplay.audio")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 25, height: 25)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AirPlay").font(.headline)
                    Text("Apple Music").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if model.isLoading {
                    ProgressView().controlSize(.small).accessibilityLabel("Updating outputs")
                }
                Button { model.refresh() } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(model.isLoading)
                .accessibilityLabel("Refresh outputs")
                .help("Refresh outputs")
            }

            if let error = model.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.outputs.isEmpty {
                if !model.isLoading && model.error == nil {
                    Text("Apple Music hasn’t found any outputs.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            } else {
                if model.outputs.count > maxVisibleOutputs {
                    ScrollView { outputList }
                        .frame(height: rowHeight * CGFloat(maxVisibleOutputs))
                } else {
                    outputList
                }
            }
        }
        .padding(13)
        .frame(width: 336, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.52),
                    in: RoundedRectangle(cornerRadius: 19))
        .onAppear { model.observeSystemOutput() }
        .onDisappear { model.stopObservingSystemOutput() }
    }

    private var outputList: some View {
        VStack(spacing: 0) {
            ForEach(model.outputs) { output in
                outputRow(output)
                    .overlay(alignment: .top) {
                        if output.id != model.outputs.first?.id {
                            Divider().padding(.horizontal, 10)
                        }
                    }
            }
        }
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10))
    }

    private func outputRow(_ output: MusicAirPlayOutput) -> some View {
        let isLastOutput = output.selected && model.outputs.filter(\.selected).count == 1
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(
                get: { output.selected },
                set: { model.select(output, selected: $0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(output.followsSystemOutput ? "System Output" : output.name)
                        .lineLimit(1)
                    if output.followsSystemOutput, let name = model.systemOutput {
                        Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    } else if output.name == model.systemOutput {
                        Text("Direct Music output").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .toggleStyle(.checkbox)
            .disabled(!output.available || model.isLoading || isLastOutput)
            .frame(maxWidth: .infinity, alignment: .leading)

            if let volume = model.volumes[output.id], output.available, output.selected {
                HStack(spacing: 5) {
                    Image(systemName: "speaker.wave.1")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Slider(value: Binding(
                        get: { model.volumes[output.id] ?? volume },
                        set: { model.setVolume($0, for: output) }
                    ), in: 0...100)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 76)
                    .accessibilityLabel(output.followsSystemOutput
                                        ? "Music volume on system output" : "Volume for \(output.name)")
                    .accessibilityValue("\(Int(volume)) percent")
                    .help("Volume \(Int(volume))%")
                }
                .fixedSize(horizontal: true, vertical: false)
            } else if !output.available {
                Text("Unavailable")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: rowHeight)
    }
}

// Music’s AirPlay scripting dictionary, including the absolute ordinal for every device.
private enum AirPlayCode {
    static let currentOutputs = "pAPD"
    static let absoluteOrdinal = "abso"
    static let allElements = "all "
    static let deviceClass = "cAPD"
    static let allProperties = "pALL"
    static let deviceID = "ID  "
    static let available = "pAva"
    static let selected = "selc"
    static let kind = "pKnd"
    static let computerOutput = "kAPC"
}

extension PlayerConnection {
    func airPlayOutputs(requestAccess: Bool = false) throws -> [MusicAirPlayOutput] {
        if requestAccess { try authorize(AppleEventCode.coreSuite, AppleEventCode.getData) }
        return try airPlayEntries().map(\.output)
    }

    func selectAirPlayOutput(_ id: Data, selected: Bool) throws -> [MusicAirPlayOutput] {
        let entries = try airPlayEntries()
        guard let entry = entries.first(where: { $0.output.id == id }), entry.output.available else {
            throw MusicAirPlayError.deviceUnavailable
        }
        let targets = entries.filter { $0.output.id == id ? selected : $0.output.selected }
        guard !targets.isEmpty else { throw MusicAirPlayError.noOutputSelected }
        let devices = NSAppleEventDescriptor.list()
        for (index, target) in targets.enumerated() {
            devices.insert(target.object, at: index + 1)
        }
        _ = try request(AppleEventCode.coreSuite, AppleEventCode.setData, object: property(AirPlayCode.currentOutputs), data: devices)
        return try airPlayOutputs()
    }

    func setAirPlayVolume(_ value: Int32, output id: Data) throws -> Int32 {
        guard let entry = try airPlayEntries().first(where: { $0.output.id == id }),
              entry.output.available, entry.output.selected else { throw MusicAirPlayError.deviceUnavailable }
        let volumeProperty = try property(AppleEventCode.volumeProperty, of: entry.object)
        let level = min(100, max(0, value))
        _ = try request(AppleEventCode.coreSuite, AppleEventCode.setData, object: volumeProperty, data: .init(int32: level))
        return try get(volumeProperty)?.int32Value ?? level
    }

    private func airPlayEntries() throws
        -> [(output: MusicAirPlayOutput, object: NSAppleEventDescriptor)] {
        guard let ordinal = NSAppleEventDescriptor(
            descriptorType: fourCharCode(AirPlayCode.absoluteOrdinal), data: NSAppleEventDescriptor(enumCode: fourCharCode(AirPlayCode.allElements)).data
        ) else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAEWrongDataType)) }
        let everyDevice = try specifier(AirPlayCode.deviceClass, form: AppleEventCode.index, key: ordinal, of: .null())
        guard let devices = try get(everyDevice), devices.numberOfItems > 0 else { return [] }
        return (1...devices.numberOfItems).compactMap { index -> (MusicAirPlayOutput, NSAppleEventDescriptor)? in
            guard let object = devices.atIndex(index) else { return nil }
            let properties = try? get(property(AirPlayCode.allProperties, of: object))
            func field(_ key: String) -> NSAppleEventDescriptor? {
                properties?.forKeyword(fourCharCode(key)) ?? (try? get(property(key, of: object)))
            }
            guard let name = field(AppleEventCode.nameProperty)?.stringValue else { return nil }
            let output = MusicAirPlayOutput(
                id: field(AirPlayCode.deviceID)?.data ?? object.data, name: name,
                available: field(AirPlayCode.available)?.booleanValue ?? false,
                selected: field(AirPlayCode.selected)?.booleanValue ?? false,
                followsSystemOutput: field(AirPlayCode.kind)?.enumCodeValue == fourCharCode(AirPlayCode.computerOutput),
                volume: field(AppleEventCode.volumeProperty)?.int32Value
            )
            return (output, object)
        }
    }
}
