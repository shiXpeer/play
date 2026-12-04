import Carbon
import IOKit.hidsystem
import OSLog

/// Maps the keyboard's Consumer usages to reserved global hotkeys before macOS routes media events.
final class MediaKeys {
    private struct Binding {
        let action: MediaAction
        let keyCode: Int
        let keyboardUsage: UInt64
        let consumerUsages: [UInt64]
    }

    // F18–F20 leave the regular function keys alone on Apple keyboards.
    // Consumer usages include both rewind/fast-forward and previous/next track.
    private static let playPauseUsage: UInt64 = 0xCD
    private static let consumerUsagePage: UInt64 = 0x0C
    private static let keyboardUsagePage: UInt64 = 0x07
    private static let bindings = [
        Binding(action: .previous, keyCode: kVK_F18, keyboardUsage: 0x6D, consumerUsages: [0xB4, 0xB6]),
        Binding(action: .next, keyCode: kVK_F19, keyboardUsage: 0x6E, consumerUsages: [0xB3, 0xB5]),
        Binding(action: .toggle, keyCode: kVK_F20, keyboardUsage: 0x6F, consumerUsages: [playPauseUsage]),
    ]
    private typealias Mapping = [String: UInt64]
    private static let mappingKey = "UserKeyMapping" as CFString
    private static let sourceKey = "HIDKeyboardModifierMappingSrc"
    private static let destinationKey = "HIDKeyboardModifierMappingDst"
    private static let signature: OSType = 0x53505850 // SPXP
    private static let ownershipKey = "ownedHIDMappings"

    private let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private let log = Logger(subsystem: "shixpeer.play", category: "MediaKeys")
    private let onAction: (MediaAction) -> Void
    private var handler: EventHandlerRef?
    private var hotkeys: [EventHotKeyRef] = []
    private var owned: [UInt64: [Mapping]] = [:]

    private(set) var isEnabled = false

    init(onAction: @escaping (MediaAction) -> Void) {
        self.onAction = onAction
        // The journal used decimal registry IDs before they became numeric in memory.
        let saved = UserDefaults.standard.dictionary(forKey: Self.ownershipKey) as? [String: [Mapping]] ?? [:]
        for (key, mappings) in saved {
            if let id = UInt64(key) { owned[id] = mappings }
        }
    }

    func start() {
        guard installHotkeys() else {
            log.error("Global hotkey registration failed")
            return
        }

        let services = keyboardServices()
        var installed = false
        for service in services {
            guard let id = registryID(of: service) else { continue }
            let existing = mappings(on: service)
            let additions = Self.bindings.flatMap { binding in
                binding.consumerUsages.compactMap { usage -> Mapping? in
                    let source = Self.mappingCode(page: Self.consumerUsagePage, usage: usage)
                    let destination = Self.mappingCode(page: Self.keyboardUsagePage, usage: binding.keyboardUsage)
                    // Keep mappings written by the user or another app.
                    guard !existing.contains(where: { $0[Self.sourceKey] == source }) else { return nil }
                    return [Self.sourceKey: source, Self.destinationKey: destination]
                }
            }
            let stillOwned = (owned[id] ?? []).filter(existing.contains)
            if !additions.isEmpty {
                // Journal before writing so a subsequent launch can recover a mapping after a crash.
                owned[id] = stillOwned + additions
                persistOwnership()
                if !set(existing + additions, on: service) {
                    owned[id] = stillOwned
                    persistOwnership()
                }
            }
            // Play/Pause is the minimum usable mapping for the app.
            let playPauseSource = Self.mappingCode(page: Self.consumerUsagePage, usage: Self.playPauseUsage)
            let current = additions.isEmpty ? stillOwned : owned[id] ?? []
            installed = installed || current.contains { $0[Self.sourceKey] == playPauseSource }
        }
        if installed != isEnabled {
            log.notice("HID Play/Pause mapping active: \(installed)")
        }
        isEnabled = installed
    }

    func stop() {
        for service in keyboardServices() {
            guard let id = registryID(of: service) else { continue }
            guard let additions = owned[id], !additions.isEmpty else { continue }
            let current = mappings(on: service)
            if set(current.filter { !additions.contains($0) }, on: service) {
                owned.removeValue(forKey: id)
            }
        }
        persistOwnership()
        hotkeys.forEach { UnregisterEventHotKey($0) }
        hotkeys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        isEnabled = false
    }

    private func keyboardServices() -> [IOHIDServiceClient] {
        let services = IOHIDEventSystemClientCopyServices(client) as? [IOHIDServiceClient] ?? []
        return services.filter {
            let page = IOHIDServiceClientCopyProperty($0, "PrimaryUsagePage" as CFString) as? Int
            let usage = IOHIDServiceClientCopyProperty($0, "PrimaryUsage" as CFString) as? Int
            return (page == 1 && usage == 6) || (page == 0x0C && usage == 1)
        }
    }

    private func mappings(on service: IOHIDServiceClient) -> [Mapping] {
        IOHIDServiceClientCopyProperty(service, Self.mappingKey) as? [Mapping] ?? []
    }

    private func set(_ mappings: [Mapping], on service: IOHIDServiceClient) -> Bool {
        guard IOHIDServiceClientSetProperty(service, Self.mappingKey, mappings as CFArray) else { return false }
        return self.mappings(on: service) == mappings
    }

    private func registryID(of service: IOHIDServiceClient) -> UInt64? {
        (IOHIDServiceClientGetRegistryID(service) as? NSNumber)?.uint64Value
    }

    private static func mappingCode(page: UInt64, usage: UInt64) -> UInt64 {
        // UserKeyMapping stores the usage page above the 32-bit usage.
        (page << 32) | usage
    }

    private func persistOwnership() {
        // Property list dictionary keys are strings; keep the existing on-disk format.
        let journal = Dictionary(uniqueKeysWithValues: owned.map { (String($0.key), $0.value) })
        UserDefaults.standard.set(journal, forKey: Self.ownershipKey)
    }

    private func installHotkeys() -> Bool {
        if handler != nil { return true }

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetEventDispatcherTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let keys = Unmanaged<MediaKeys>.fromOpaque(context).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == MediaKeys.signature,
                  MediaKeys.bindings.indices.contains(Int(id.id)) else {
                return OSStatus(eventNotHandledErr)
            }
            let action = MediaKeys.bindings[Int(id.id)].action
            DispatchQueue.main.async { keys.onAction(action) }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return false }

        for (index, binding) in Self.bindings.enumerated() {
            var hotkey: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
            let status = RegisterEventHotKey(UInt32(binding.keyCode), 0, id, GetApplicationEventTarget(), 0, &hotkey)
            guard status == noErr, let hotkey else {
                stop()
                return false
            }
            hotkeys.append(hotkey)
        }
        return true
    }
}
