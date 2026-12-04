import XCTest
@testable import ShixpeerPlay

final class PlaybackTests: XCTestCase {
    func testFadeRestoresRememberedVolumeAtTheFloorOnlyOnce() {
        let memory = FadeVolumeMemory()
        memory.remember(70, floor: 5, player: .music, pid: 123)

        XCTAssertEqual(memory.target(for: .music, pid: 123, current: 5), 70)
        XCTAssertEqual(memory.target(for: .music, pid: 123, current: 5), 5)
    }

    func testFadeRespectsManualVolumeChangesAndRelaunches() {
        let memory = FadeVolumeMemory()
        memory.remember(70, floor: 5, player: .music, pid: 123)
        XCTAssertEqual(memory.target(for: .music, pid: 123, current: 0), 0)

        memory.remember(70, floor: 5, player: .music, pid: 123)
        XCTAssertEqual(memory.target(for: .music, pid: 456, current: 5), 5)
    }

    func testDurationUsesEachPlayersUnit() {
        XCTAssertEqual(trackDurationInSeconds(125, playerID: Player.music.id), 125)
        XCTAssertEqual(trackDurationInSeconds(125_000, playerID: Player.spotifyID), 125)
    }

    func testFourCharacterCodePreservesByteOrderAndSpaces() {
        XCTAssertEqual(fourCharCode("PlPs"), 0x506C_5073)
        XCTAssertEqual(fourCharCode("ID  "), 0x4944_2020)
        XCTAssertEqual(fourCharCode("all "), 0x616C_6C20)
    }

    func testColdMusicPlayRetriesOnceOnlyWhenStopped() {
        for index in 0...3 {
            let poll = PlaybackPoll(action: .play, isMusic: true, index: index, isLast: index == 3)
            XCTAssertEqual(poll.shouldRetryPlay(playing: false), index == 1)
            XCTAssertFalse(poll.shouldRetryPlay(playing: true))
            XCTAssertFalse(poll.shouldRetryPlay(playing: nil))
        }

        let toggle = PlaybackPoll(action: .toggle, isMusic: true, index: 1, isLast: false)
        XCTAssertFalse(toggle.shouldRetryPlay(playing: false))
        let spotify = PlaybackPoll(action: .play, isMusic: false, index: 1, isLast: false)
        XCTAssertFalse(spotify.shouldRetryPlay(playing: false))
    }

    func testStartupMessageDistinguishesAnEmptyQueueFromATrackThatDidNotStart() {
        let missingTrack = PlaybackPollResult(playing: false, track: nil, hasCurrentTrack: false)
        let queuedTrack = PlaybackPollResult(playing: false, track: nil, hasCurrentTrack: true)
        let earlyPlay = PlaybackPoll(action: .play, isMusic: true, index: 1, isLast: false)
        let finalPlay = PlaybackPoll(action: .play, isMusic: true, index: 3, isLast: true)
        let finalToggle = PlaybackPoll(action: .toggle, isMusic: true, index: 2, isLast: true)
        let finalSpotifyPlay = PlaybackPoll(action: .play, isMusic: false, index: 3, isLast: true)

        XCTAssertNil(earlyPlay.startupIssue(for: missingTrack))
        XCTAssertEqual(finalPlay.startupIssue(for: missingTrack),
                       "Apple Music has no track to play. Choose a song in Music, then press Play again.")
        XCTAssertEqual(finalPlay.startupIssue(for: queuedTrack),
                       "Apple Music opened, but playback hasn’t started. Try playing the track in Music.")
        XCTAssertEqual(finalToggle.startupIssue(for: missingTrack), finalPlay.startupIssue(for: missingTrack))
        XCTAssertNil(finalToggle.startupIssue(for: queuedTrack))
        XCTAssertNil(finalSpotifyPlay.startupIssue(for: missingTrack))
    }
}
