import MediaPlayer
import os
import XCTest
@testable import FossipKit

final class NowPlayingChaptersTests: XCTestCase {
    @MainActor
    func testChaptersAreRequestedOnceWhenFollowedAndNeverByLoading() async throws {
        let requests = OSAllocatedUnfairLock(initialState: 0)
        TestURLProtocol.requestHandler = { request in
            requests.withLock { $0 += 1 }
            XCTAssertEqual(request.url?.path, "/api/episodes/1/chapters")
            let body = #"{"status":"fetched","chapters":[{"startSeconds":0,"title":"A","hidden":false},{"startSeconds":20,"title":"Ad","hidden":true},{"startSeconds":40,"title":"B","hidden":false}]}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let (model, chapters) = try await loadedModel()
        defer { chapters.stop(); model.player.stop(); TestURLProtocol.requestHandler = nil }
        XCTAssertEqual(requests.withLock { $0 }, 0)

        chapters.follow()
        chapters.follow()
        try await waitUntil { !chapters.isEmpty }
        XCTAssertTrue(chapters.hasNext)
        chapters.skipToNext()
        XCTAssertEqual(model.player.currentTime, 40, "Hidden chapters are skipped.")
        XCTAssertFalse(chapters.hasNext)
        chapters.follow()
        chapters.retryIfNeeded()
        XCTAssertEqual(requests.withLock { $0 }, 1)

        model.player.stop()
        chapters.follow()
        XCTAssertTrue(chapters.isEmpty)
    }

    @MainActor
    func testAFailedLookupIsTriedAgainOnRequest() async throws {
        let offline = OSAllocatedUnfairLock(initialState: true)
        let failed = expectation(description: "The first lookup fails")
        TestURLProtocol.requestHandler = { request in
            if offline.withLock({ $0 }) { failed.fulfill(); throw URLError(.notConnectedToInternet) }
            let body = #"{"status":"fetched","chapters":[{"startSeconds":0,"title":"A","hidden":false}]}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let (model, chapters) = try await loadedModel()
        defer { chapters.stop(); model.player.stop(); TestURLProtocol.requestHandler = nil }
        chapters.follow()
        await fulfillment(of: [failed], timeout: 2)
        offline.withLock { $0 = false }
        try await waitUntil {
            chapters.retryIfNeeded()
            return !chapters.isEmpty
        }
    }

    @MainActor
    func testThePlayerOffersItsSpeedsToTheSystem() {
        let player = PlayerController(player: StubAVPlayer())
        defer { player.stop() }
        let command = MPRemoteCommandCenter.shared().changePlaybackRateCommand
        XCTAssertTrue(command.isEnabled)
        XCTAssertEqual(command.supportedPlaybackRates.map(\.doubleValue), PlayerController.availablePlaybackRates)
    }

    @MainActor
    private func loadedModel() async throws -> (AppModel, NowPlayingChapters) {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        await player.load(try makeEpisode(), client: client)
        return (model, NowPlayingChapters(model: model))
    }
}
