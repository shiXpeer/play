import AppKit

enum MediaAction {
    case toggle, play, previous, next

}

// Stored as JSON in UserDefaults. Add optional fields or migrate older entries
// before adding a required field, otherwise decoding falls back to Apple Music.
struct Player: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let path: String?

    static let music = Player(id: "com.apple.Music", name: "Apple Music", path: nil)
    static let spotifyID = "com.spotify.client"
    static let safariID = "com.apple.Safari"
    static let vlcID = "org.videolan.vlc"
    // Discovery includes installed apps even when we have no playback integration for them.
    static let popular = [
        music,
        Player(id: spotifyID, name: "Spotify", path: nil),
        Player(id: vlcID, name: "VLC", path: nil),
        Player(id: safariID, name: "Safari", path: nil),
        Player(id: "com.colliderli.iina", name: "IINA", path: nil),
        Player(id: "io.brushedtype.doppler-macos", name: "Doppler", path: nil),
        Player(id: "com.coppertino.Vox", name: "VOX", path: nil),
        Player(id: "com.apple.podcasts", name: "Podcasts", path: nil),
    ]

    init(id: String, name: String, path: String?) {
        self.id = id
        self.name = name
        self.path = path
    }

    init?(url: URL) {
        guard url.pathExtension.lowercased() == "app",
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              id != Bundle.main.bundleIdentifier else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        self.init(id: id, name: name, path: url.path)
    }

    var runningApplication: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: id).first { !$0.isTerminated }
    }

    var url: URL? {
        // A moved app can be found by bundle ID. A reused path may now point to a different app.
        if let path, Bundle(path: path)?.bundleIdentifier == id {
            return URL(fileURLWithPath: path)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
    }

    private static let icons = NSCache<NSString, NSImage>()

    var appIcon: NSImage? {
        let key = id as NSString
        if let cached = Self.icons.object(forKey: key) { return cached }
        guard let url else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        Self.icons.setObject(icon, forKey: key)
        return icon
    }

    var supportsVolumeFade: Bool {
        id == Self.music.id || id == Self.spotifyID
    }

    var playbackNotification: Notification.Name? {
        switch id {
        case Self.music.id: .init("com.apple.Music.playerInfo")
        case Self.spotifyID: .init("com.spotify.client.PlaybackStateChanged")
        default: nil
        }
    }

    var usesSafariMediaRemote: Bool { id == Self.safariID }

    var supportsPlaybackControl: Bool { eventSuite != nil || usesSafariMediaRemote }

    var eventSuite: String? {
        switch id {
        case Self.music.id: AppleEventCode.musicSuite
        case Self.spotifyID: AppleEventCode.spotifySuite
        case Self.vlcID: AppleEventCode.vlcSuite
        default: nil
        }
    }
}

struct Track {
    let title: String
    let artist: String
    let duration: Double?
    let artwork: Data?
    let artworkURL: URL?
}
