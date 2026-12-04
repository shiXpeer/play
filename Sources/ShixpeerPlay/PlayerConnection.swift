import AppKit
import CoreServices
import OSLog
import SafariMediaRemote
import os

enum AppleEventCode {
    // Suites and commands from the Music, Spotify and VLC scripting dictionaries.
    static let musicSuite = "hook"
    static let spotifySuite = "spfy"
    static let vlcSuite = "VLC#"
    static let playPause = "PlPs"
    static let play = "Play"
    static let pause = "Paus"
    static let previousTrack = "Prev"
    static let nextTrack = "Next"
    static let vlcPlayPause = "VLC1"
    static let vlcPrevious = "VLC3"
    static let vlcNext = "VLC4"

    // Music and Spotify share these properties. Sound volume is an integer 0–100.
    static let playerState = "pPlS"
    static let playingState = "kPSP"
    static let volumeProperty = "pVol"
    static let currentTrack = "pTrk"
    static let nameProperty = "pnam"
    static let artistProperty = "pArt"
    static let durationProperty = "pDur"
    static let artworkClass = "cArt"
    static let rawArtwork = "pRaw"
    static let artworkURL = "aUrl"

    static let vlcIsPlaying = "AAPL"
    static let vlcAudioName = "AANA"
    static let vlcAudioDuration = "AADU"

    // Standard Apple Event suite, commands, reply fields and object specifiers.
    static let coreSuite = "core"
    static let getData = "getd"
    static let setData = "setd"
    static let directObject = "----"
    static let data = "data"
    static let errorNumber = "errn"
    static let errorMessage = "errs"
    static let property = "prop"
    static let index = "indx"
    static let desiredClass = "want"
    static let keyForm = "form"
    static let keyData = "seld"
    static let container = "from"
    static let objectSpecifier = "obj "
}

func automationDeniedMessage(for error: Error, player: Player) -> String? {
    guard (error as NSError).code == Int(errAEEventNotPermitted) else { return nil }
    return "Allow Shixpeer Play to control \(player.name) in System Settings → Privacy & Security → Automation."
}

private extension MediaAction {
    var command: String {
        switch self {
        case .toggle: AppleEventCode.playPause
        case .play: AppleEventCode.play
        case .previous: AppleEventCode.previousTrack
        case .next: AppleEventCode.nextTrack
        }
    }

    var vlcCommand: String {
        switch self {
        case .toggle, .play: AppleEventCode.vlcPlayPause
        case .previous: AppleEventCode.vlcPrevious
        case .next: AppleEventCode.vlcNext
        }
    }
}

func fourCharCode(_ string: String) -> OSType {
    precondition(string.utf8.count == 4)
    return string.utf8.reduce(0) { ($0 << 8) | OSType($1) }
}

// Owned by the serial player queue. Keep the pre-fade level across pause/resume,
// since a player can accept a volume write before its audio output uses it.
final class FadeVolumeMemory: Sendable {
    private struct Entry {
        let pid: pid_t
        let target: Int32
        let floor: Int32
    }

    private let entries = OSAllocatedUnfairLock(initialState: [String: Entry]())

    func target(for player: Player, pid: pid_t, current: Int32) -> Int32 {
        guard let entry = entries.withLock({ $0.removeValue(forKey: player.id) }), entry.pid == pid,
              current == entry.floor else { return current }
        return entry.target
    }

    func remember(_ target: Int32, floor: Int32, player: Player, pid: pid_t) {
        entries.withLock { $0[player.id] = Entry(pid: pid, target: target, floor: floor) }
    }
}

struct PlayerConnection {
    let player: Player
    let pid: pid_t

    func send(_ action: MediaAction, fade: Bool = false, volumeMemory: FadeVolumeMemory? = nil) throws {
        if player.usesSafariMediaRemote {
            let command: SafariMediaCommand = switch action {
            case .toggle: .toggle
            case .play: .play
            case .previous: .previous
            case .next: .next
            }
            switch SendSafariMediaCommand(command) {
            case .submitted: return
            case .noSession: throw MediaEventError.noSafariMediaSession
            case .timedOut: throw MediaEventError.safariMediaRemoteTimedOut
            default: throw MediaEventError.safariMediaRemoteUnavailable
            }
        }
        if let suite = player.eventSuite {
            let command = suite == AppleEventCode.vlcSuite ? action.vlcCommand : action.command
            try authorize(suite, command)
            if action == .toggle, player.supportsVolumeFade, let volumeMemory,
               let current = volume(), (0...100).contains(current) {
                let target = volumeMemory.target(for: player, pid: pid, current: current)
                if fade, target > 1, let playing = playbackState(), playing || hasCurrentTrack() {
                    // The next toggle restores the saved level only if the player is still
                    // at this floor. Leave zero for a manual mute.
                    let floor = max(1, target / 14)
                    volumeMemory.remember(target, floor: floor, player: player, pid: pid)
                    try fadePlayback(suite: suite, playing: playing, current: current,
                                     target: target, floor: floor)
                    return
                }
                if target != current { restoreVolume(target) }
            }
            if player.id == Player.vlcID, action == .play, isPlaying() { return }
            _ = try request(suite, command)
            return
        }

        throw MediaEventError.unsupportedPlayer
    }

    func isPlaying() -> Bool {
        playbackState() == true
    }

    // Only a failed or unsupported query returns nil. Every non-playing state is false.
    func playbackState() -> Bool? {
        guard player.eventSuite != nil else { return nil }
        if player.id == Player.vlcID {
            return (try? get(property(AppleEventCode.vlcIsPlaying)))?.booleanValue
        }
        guard let state = (try? get(property(AppleEventCode.playerState)))?.enumCodeValue else { return nil }
        return state == fourCharCode(AppleEventCode.playingState)
    }

    private func volume() -> Int32? {
        (try? get(property(AppleEventCode.volumeProperty)))?.int32Value
    }

    private func setVolume(_ value: Int32) throws {
        let data = NSAppleEventDescriptor(int32: value)
        _ = try request(AppleEventCode.coreSuite, AppleEventCode.setData, object: property(AppleEventCode.volumeProperty), data: data)
    }

    private func fadePlayback(suite: String, playing: Bool, current: Int32,
                              target: Int32, floor: Int32) throws {
        defer { restoreVolume(target) }

        if playing {
            rampVolume(from: current, to: floor)
            _ = try request(suite, AppleEventCode.pause)
            waitForPlaybackState(false)
        } else {
            let atFloor = (try? setVolume(floor)) != nil
            _ = try request(suite, AppleEventCode.play)
            waitForPlaybackState(true)
            if atFloor { rampVolume(from: floor, to: target) }
        }
    }

    // Waits stay on the serial player queue so Play, fade and AirPlay writes keep their order.
    // If the process crashes mid-fade, the player can stay quiet until its volume is changed.
    private func rampVolume(from start: Int32, to end: Int32) {
        let steps = 18
        var last = start
        for step in 1...steps {
            Thread.sleep(forTimeInterval: 0.025)
            let progress = Double(step) / Double(steps)
            // Smoothstep reduces the slope at both ends of the fade.
            let eased = progress * progress * (3 - 2 * progress)
            let level = start + Int32((Double(end - start) * eased).rounded())
            guard level != last else { continue }
            guard (try? setVolume(level)) != nil else { return }
            last = level
        }
    }

    // Keep the command on that same queue until the player reports the requested state.
    private func waitForPlaybackState(_ playing: Bool) {
        for _ in 0..<6 {
            Thread.sleep(forTimeInterval: 0.035)
            if playbackState() == playing { return }
        }
    }

    private func restoreVolume(_ target: Int32) {
        let log = Logger(subsystem: "shixpeer.play", category: "Playback")
        for _ in 0..<3 {
            _ = try? setVolume(target)
            Thread.sleep(forTimeInterval: 0.05)
            if volume() == target {
                log.notice("Verified player volume after fade: \(target)")
                return
            }
        }
        log.error("Could not verify the player's original volume after fade")
    }

    func hasCurrentTrack() -> Bool {
        guard let title = (try? get(property(AppleEventCode.nameProperty, of: property(AppleEventCode.currentTrack))))?.stringValue else {
            return false
        }
        return !title.isEmpty
    }

    func track() -> Track? {
        if player.id == Player.vlcID {
            guard let title = (try? get(property(AppleEventCode.vlcAudioName)))?.stringValue, !title.isEmpty else { return nil }
            return Track(title: title, artist: "",
                         duration: (try? get(property(AppleEventCode.vlcAudioDuration)))?.doubleValue,
                         artwork: nil, artworkURL: nil)
        }

        guard let current = try? property(AppleEventCode.currentTrack) else { return nil }
        guard let title = (try? get(property(AppleEventCode.nameProperty, of: current)))?.stringValue,
              !title.isEmpty else { return nil }
        let artist = (try? get(property(AppleEventCode.artistProperty, of: current)))?.stringValue ?? ""
        let duration = (try? get(property(AppleEventCode.durationProperty, of: current)))?.doubleValue
        let isMusic = player.id == Player.music.id
        let artwork = isMusic
            ? (try? get(property(AppleEventCode.rawArtwork, of: specifier(AppleEventCode.artworkClass, form: AppleEventCode.index,
                                                      key: .init(int32: 1), of: current))))?.data
            : nil
        let artworkURL = isMusic ? nil
            : (try? get(property(AppleEventCode.artworkURL, of: current)))?.stringValue.flatMap { URL(string: $0) }
        // Music reports seconds; Spotify reports milliseconds. New players need their own unit.
        return Track(title: title, artist: artist,
                     duration: duration.map { trackDurationInSeconds($0, playerID: player.id) },
                     artwork: artwork, artworkURL: artworkURL)
    }

    func authorize(_ suite: String, _ command: String) throws {
        let target = NSAppleEventDescriptor(processIdentifier: pid)
        let permission = AEDeterminePermissionToAutomateTarget(
            target.aeDesc, fourCharCode(suite), fourCharCode(command), true
        )
        guard permission == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(permission))
        }
    }

    func request(_ suite: String, _ command: String,
                         object: NSAppleEventDescriptor? = nil,
                         data: NSAppleEventDescriptor? = nil) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: fourCharCode(suite), eventID: fourCharCode(command),
            targetDescriptor: .init(processIdentifier: pid), returnID: -1, transactionID: 0
        )
        if let object { event.setParam(object, forKeyword: fourCharCode(AppleEventCode.directObject)) }
        if let data { event.setParam(data, forKeyword: fourCharCode(AppleEventCode.data)) }
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 2)
        if let failure = reply.paramDescriptor(forKeyword: fourCharCode(AppleEventCode.errorNumber)), failure.int32Value != 0 {
            let message = reply.paramDescriptor(forKeyword: fourCharCode(AppleEventCode.errorMessage))?.stringValue
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(failure.int32Value),
                          userInfo: message.map { [NSLocalizedDescriptionKey: $0] })
        }
        return reply
    }

    func get(_ object: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor? {
        try request(AppleEventCode.coreSuite, AppleEventCode.getData, object: object).paramDescriptor(forKeyword: fourCharCode(AppleEventCode.directObject))
    }

    func property(_ name: String, of container: NSAppleEventDescriptor = .null())
        throws -> NSAppleEventDescriptor {
        try specifier(AppleEventCode.property, form: AppleEventCode.property, key: .init(typeCode: fourCharCode(name)), of: container)
    }

    func specifier(_ type: String, form: String, key: NSAppleEventDescriptor,
                           of container: NSAppleEventDescriptor) throws -> NSAppleEventDescriptor {
        let record = NSAppleEventDescriptor.record()
        record.setDescriptor(.init(typeCode: fourCharCode(type)), forKeyword: fourCharCode(AppleEventCode.desiredClass))
        record.setDescriptor(.init(enumCode: fourCharCode(form)), forKeyword: fourCharCode(AppleEventCode.keyForm))
        record.setDescriptor(key, forKeyword: fourCharCode(AppleEventCode.keyData))
        record.setDescriptor(container, forKeyword: fourCharCode(AppleEventCode.container))
        guard let descriptor = record.coerce(toDescriptorType: fourCharCode(AppleEventCode.objectSpecifier)) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAEWrongDataType))
        }
        return descriptor
    }
}

enum MediaEventError: LocalizedError {
    case unsupportedPlayer
    case noSafariMediaSession, safariMediaRemoteUnavailable, safariMediaRemoteTimedOut

    var errorDescription: String? {
        switch self {
        case .unsupportedPlayer:
            return "Playback control unavailable."
        case .noSafariMediaSession:
            return "Safari is unavailable in Now Playing. Resume the video in Safari and try again."
        case .safariMediaRemoteUnavailable:
            return "Could not reach Safari’s media session."
        case .safariMediaRemoteTimedOut:
            return "Safari’s media session took too long to respond. Try again."
        }
    }
}

func trackDurationInSeconds(_ duration: Double, playerID: Player.ID) -> Double {
    playerID == Player.spotifyID ? duration / 1_000 : duration
}
