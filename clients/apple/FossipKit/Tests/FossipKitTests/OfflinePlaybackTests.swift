import Foundation
import os
import XCTest
@testable import FossipKit

/// Listening without the server: downloaded episodes start, and what was heard is not lost.
@MainActor
final class OfflinePlaybackTests: XCTestCase {
    private var directory: URL!
    /// One store for every model of a test, so what one writes is on disk before the next one reads it.
    private var offline: OfflineLibrary!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "FossipTests-\(UUID().uuidString)")
        offline = OfflineLibrary(directory: directory)
    }

    override func tearDown() async throws {
        TestURLProtocol.requestHandler = nil
        TestURLProtocol.responseDelivery = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// A model as after a launch: a second one sees what the first left on disk.
    private func makeModel(downloaded: Set<Int64> = [1, 2], server: String = "https://fossip.example") throws -> AppModel {
        let player = PlayerController(player: StubAVPlayer())
        player.completionRetryDelays = []
        let model = AppModel.isolated(
            configuration: try ServerConfiguration.make(url: server, username: "", password: ""),
            client: try makeClient(), player: player, offline: offline
        )
        player.cachedMediaURL = { downloaded.contains($0.id) ? URL(fileURLWithPath: "/nonexistent/\($0.id).mp3") : nil }
        return model
    }

    private func goOffline() {
        TestURLProtocol.requestHandler = { _ in throw URLError(.notConnectedToInternet) }
    }

    /// Answers like a server whose Up Next is episodes 1 and 2, and records the saves it receives.
    private func goOnline(position: Double = 12, playbackUpdatedAt: String? = nil) -> OSAllocatedUnfairLock<[RecordedSave]> {
        let saves = OSAllocatedUnfairLock(initialState: [RecordedSave]())
        let first = episodeJSON(id: 1, position: position, playbackUpdatedAt: playbackUpdatedAt)
        let second = episodeJSON(id: 2, position: 0)
        TestURLProtocol.requestHandler = { request in
            if let save = recordedSave(request) { saves.withLock { $0.append(save) } }
            switch request.url?.path {
            case "/api/home": return ok(request, #"{"inbox":[],"upNext":[\#(first),\#(second)]}"#)
            case "/api/episodes/1": return ok(request, first)
            case "/api/episodes/2": return ok(request, second)
            default: return ok(request)
            }
        }
        return saves
    }

    func testADownloadedEpisodeStartsAfterALaunchWithoutTheServer() async throws {
        let earlier = try makeModel()
        _ = goOnline()
        await earlier.refresh()

        goOffline()
        let model = try makeModel()
        defer { model.player.stop() }
        await model.refresh()
        XCTAssertEqual(model.upNext.map(\.id), [1, 2])
        XCTAssertNotNil(model.errorMessage, "The listener is still told that the server is out of reach.")

        let started = await model.playNow(try XCTUnwrap(model.upNext.first))

        XCTAssertTrue(started)
        XCTAssertEqual(model.player.currentTime, 12)
        XCTAssertNil(model.errorMessage)
    }

    func testAnEpisodeThatIsNotDownloadedStillReportsTheError() async throws {
        let model = try makeModel(downloaded: [])
        goOffline()

        let started = await model.playNow(try makeEpisode())

        XCTAssertFalse(started)
        XCTAssertNil(model.player.episode)
        XCTAssertNotNil(model.errorMessage)
    }

    func testAnEpisodeTheServerNoLongerHasIsNotPlayedFromTheDownload() async throws {
        let model = try makeModel()
        TestURLProtocol.requestHandler = { ok($0, status: 404) }

        let started = await model.playNow(try makeEpisode())

        XCTAssertFalse(started)
        XCTAssertNil(model.player.episode)
    }

    func testAServerThatNeverAnswersHoldsUpNeitherTheListsNorPlayback() async throws {
        let earlier = try makeModel()
        _ = goOnline()
        await earlier.refresh()

        TestURLProtocol.responseDelivery = { _, _ in }
        let model = try makeModel()
        model.offlineAfter = .milliseconds(50)
        let refresh = Task { await model.refresh() }
        defer { refresh.cancel(); model.player.stop() }
        try await waitUntil { model.hasLoadedHome }

        let started = await model.playNow(try XCTUnwrap(model.upNext.first))

        XCTAssertTrue(started)
    }

    func testProgressOfEveryEpisodeHeardOfflineIsSentLater() async throws {
        let model = try makeModel()
        let episode = try makeEpisode()
        let second = try JSONDecoder().decode(Episode.self, from: Data(episodeJSON(id: 2, position: 0).utf8))
        goOffline()
        await model.playNow(episode)
        model.player.playbackTimeDidChange(to: 40)
        await model.playNow(second)
        XCTAssertEqual(model.player.episode?.id, 2)

        // Back to the first one, still offline: it continues where it was left.
        await model.playNow(episode)
        XCTAssertEqual(model.player.currentTime, 40)
        model.player.stop()

        // The app was quit before the server came back.
        let relaunched = try makeModel()
        let saves = goOnline()
        await relaunched.refresh()

        XCTAssertEqual(saves.withLock { $0 }.filter { $0.episodeID == "1" }, [RecordedSave(episodeID: "1", position: 40, playing: false, completed: false)])

        let after = goOnline()
        await relaunched.refresh()
        XCTAssertEqual(after.withLock { $0 }, [], "Accepted progress is sent once.")
    }

    func testNewerProgressOnTheServerWins() async throws {
        let model = try makeModel()
        goOffline()
        await model.playNow(try makeEpisode())
        model.player.playbackTimeDidChange(to: 40)
        await model.player.sync()
        model.player.stop()

        let later = Date().addingTimeInterval(60).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let saves = goOnline(position: 55, playbackUpdatedAt: later)
        await model.refresh()

        XCTAssertEqual(saves.withLock { $0 }, [])
    }

    func testAnEpisodeFinishedOfflineLeavesTheListsAndIsCompletedAfterARelaunch() async throws {
        let model = try makeModel()
        _ = goOnline()
        await model.refresh()
        goOffline()
        await model.playNow(try XCTUnwrap(model.upNext.first))
        model.player.playbackTimeDidChange(to: 60)
        await model.player.playbackDidReachEnd()

        await model.playNow(try XCTUnwrap(model.upNext.first))
        XCTAssertEqual(model.player.episode?.id, 2)
        XCTAssertEqual(model.upNext.map(\.id), [])
        model.player.stop()

        let relaunched = try makeModel()
        await relaunched.refresh()
        XCTAssertEqual(relaunched.upNext.map(\.id), [2])

        let saves = goOnline()
        await relaunched.refresh()
        XCTAssertEqual(saves.withLock { $0 }.filter { $0.episodeID == "1" }.map(\.completed), [true])
    }

    func testNothingIsKeptForAnotherServerOrAfterDisconnecting() async throws {
        let model = try makeModel()
        _ = goOnline()
        await model.refresh()
        goOffline()

        let other = try makeModel(server: "https://other.example")
        await other.refresh()
        XCTAssertFalse(other.hasLoadedHome)

        await model.disconnect()
        let relaunched = try makeModel()
        await relaunched.refresh()
        XCTAssertFalse(relaunched.hasLoadedHome)
    }
}
