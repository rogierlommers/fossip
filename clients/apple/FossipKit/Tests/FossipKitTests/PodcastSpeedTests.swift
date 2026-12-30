import Foundation
import os
import XCTest
@testable import FossipKit

/// The speed set on a podcast's page, with and without one of its episodes in the player.
@MainActor
final class PodcastSpeedTests: XCTestCase {
    private let speedWrites = OSAllocatedUnfairLock<[String]>(initialState: [])

    override func tearDown() async throws {
        TestURLProtocol.responseDelivery = nil
        TestURLProtocol.requestHandler = nil
    }

    private func serve(speedStatus: Int = 204, episodeSpeed: Double = 2) {
        let speedWrites = speedWrites
        TestURLProtocol.requestHandler = { request in
            let path = request.url!.path
            var status = 200
            var body = "{}"
            if path.hasSuffix("/playback-options") {
                status = speedStatus
                let sent = try JSONDecoder().decode([String: Double].self, from: requestBody(request))
                speedWrites.withLock { $0.append("\(path) \(sent["playbackSpeed"] ?? 0)") }
            } else if path == "/api/home" {
                body = #"{"inbox":[],"upNext":[]}"#
            } else if path == "/api/episodes/1" {
                body = episodeJSON(speed: episodeSpeed)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
    }

    private func makeModel(loadingEpisode: Bool) async throws -> AppModel {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: nil, client: client, player: player)
        player.cachedMediaURL = nil
        if loadingEpisode { await player.load(try makeEpisode(), client: client) }
        return model
    }

    func testSpeedIsSavedWithoutALoadedEpisode() async throws {
        serve()
        let model = try await makeModel(loadingEpisode: false)

        let saved = await model.setPlaybackSpeed(2, feedID: 2)

        XCTAssertTrue(saved)
        XCTAssertEqual(speedWrites.withLock { $0 }, ["/api/feeds/2/playback-options 2.0"])
    }

    func testSpeedAppliesToTheLoadedEpisodeOfThePodcast() async throws {
        serve()
        let model = try await makeModel(loadingEpisode: true)

        let saved = await model.setPlaybackSpeed(2, feedID: 2)

        XCTAssertTrue(saved)
        XCTAssertEqual(model.player.playbackRate, 2)
        XCTAssertEqual(speedWrites.withLock { $0 }, ["/api/feeds/2/playback-options 2.0"])
        model.player.stop()
    }

    func testSpeedOfAnotherPodcastLeavesThePlayerAlone() async throws {
        serve(episodeSpeed: 1.5)
        let model = try await makeModel(loadingEpisode: true)

        let saved = await model.setPlaybackSpeed(3, feedID: 7)

        XCTAssertTrue(saved)
        XCTAssertEqual(model.player.playbackRate, 1.5)
        XCTAssertEqual(speedWrites.withLock { $0 }, ["/api/feeds/7/playback-options 3.0"])
        model.player.stop()
    }

    func testRefusedSpeedIsReportedAndUndone() async throws {
        serve(speedStatus: 500)
        let model = try await makeModel(loadingEpisode: true)

        let savedLoaded = await model.setPlaybackSpeed(2, feedID: 2)
        let savedOther = await model.setPlaybackSpeed(2, feedID: 7)

        XCTAssertFalse(savedLoaded)
        XCTAssertFalse(savedOther)
        XCTAssertEqual(model.player.playbackRate, 1.5)
        model.player.stop()
    }

    func testEpisodeLoadedWhileTheSpeedIsSavedGetsTheNewSpeed() async throws {
        serve()
        let model = try await makeModel(loadingEpisode: false)
        let requested = expectation(description: "The speed write is in flight")
        let held = OSAllocatedUnfairLock<(@Sendable () -> Void)?>(initialState: nil)
        TestURLProtocol.responseDelivery = { request, deliver in
            if request.url?.path.hasSuffix("/playback-options") == true {
                held.withLock { $0 = deliver }
                requested.fulfill()
            } else if request.url?.path == "/api/home" {
                deliver()
            }
            // The episode is never answered: only the save itself may bring the player up to date.
        }

        let save = Task { await model.setPlaybackSpeed(2, feedID: 2) }
        await fulfillment(of: [requested], timeout: 2)
        await model.player.load(try makeEpisode(), client: try makeClient())
        XCTAssertEqual(model.player.playbackRate, 1.5)
        try XCTUnwrap(held.withLock { $0 })()

        try await waitUntil { model.player.playbackRate == 2 }
        save.cancel()
        model.player.stop()
    }

    func testAnUnlistedCurrentSpeedIsOfferedInOrder() {
        XCTAssertEqual(PlayerController.playbackRates(including: 1.5), PlayerController.availablePlaybackRates)
        XCTAssertEqual(PlayerController.playbackRates(including: 1.1).prefix(5), [0.5, 0.75, 1, 1.1, 1.25])
    }
}
