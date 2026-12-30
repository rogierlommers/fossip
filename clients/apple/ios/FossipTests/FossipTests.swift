import XCTest
import AVFoundation
import Combine
import CarPlay
import UIKit
import os
@testable import Fossip
@testable import FossipKit

/// The iOS app's own parts: CarPlay and its scene configuration. Everything shared with the Mac app
/// is tested in `clients/apple/FossipKit`, which also provides the helpers used here.
final class FossipTests: XCTestCase {
    @MainActor
    func testCarPlayInstallsRootBeforeFetchingAndLeavesUnchangedPlaybackUnwritten() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        await player.load(try makeEpisode(), client: client)
        let presenter = StubCarPlayPresenter()
        let events = OSAllocatedUnfairLock(initialState: [String]())
        presenter.onSetRoot = { events.withLock { $0.append("root") } }
        let latest = episodeJSON()
        TestURLProtocol.requestHandler = { request in
            events.withLock { $0.append("\(request.httpMethod ?? "GET") \(request.url!.path)") }
            let body = request.url?.path == "/api/home" ? #"{"inbox":[],"upNext":[]}"# : latest
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        let controller = CarPlayController(model: model, presenter: presenter)
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }

        await controller.connect()

        XCTAssertTrue(presenter.root === controller.rootTemplate)
        XCTAssertEqual(controller.rootTemplate.templates.map(\.tabTitle), ["Up Next", "Inbox"])
        // Chapters are asked for beside the refresh, in no fixed order.
        XCTAssertEqual(events.withLock { $0.filter { !$0.hasSuffix("/chapters") } }, ["root", "GET /api/home", "GET /api/episodes/1"])
        XCTAssertNil(model.lastSyncError)
    }

    @MainActor
    func testCarPlayShowsPhoneSetupWithoutFetchingAnUnconfiguredServer() async throws {
        let model = AppModel.isolated(configuration: nil, player: PlayerController(player: StubAVPlayer()))
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        defer { controller.disconnect(); model.player.stop() }

        await controller.connect()

        XCTAssertEqual(controller.inboxTemplate.itemCount, 0)
        XCTAssertEqual(controller.inboxTemplate.emptyViewTitleVariants, ["Set up on iPhone"])
        XCTAssertFalse(controller.inboxTemplate.trailingNavigationBarButtons[0].isEnabled)
        XCTAssertFalse(controller.inboxTemplate.trailingNavigationBarButtons[1].isEnabled)
    }

    @MainActor
    func testCarPlayLoadingErrorsAndRecoveryPreservePreviouslyLoadedEpisodes() async throws {
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), player: PlayerController(player: StubAVPlayer()))
        let controller = CarPlayController(model: model, presenter: StubCarPlayPresenter())
        defer { model.player.stop() }
        model.isLoading = true
        controller.updateTemplates()
        XCTAssertEqual(controller.inboxTemplate.emptyViewTitleVariants, ["Syncing…"])

        model.isLoading = false
        model.errorMessage = "The server is unavailable."
        controller.updateTemplates()
        XCTAssertEqual(controller.inboxTemplate.emptyViewTitleVariants, ["Unable to sync"])
        XCTAssertEqual(controller.inboxTemplate.emptyViewSubtitleVariants.first, model.errorMessage)

        model.inbox = [try makeEpisode()]
        controller.updateTemplates()
        XCTAssertEqual(controller.inboxTemplate.itemCount, 1)
        XCTAssertEqual(controller.inboxTemplate.sections.first?.header, "Sync failed · Showing previously loaded episodes")

        model.errorMessage = nil
        controller.updateTemplates()
        XCTAssertNil(controller.inboxTemplate.sections.first?.header)
        model.inbox = []
        controller.updateTemplates()
        XCTAssertEqual(controller.inboxTemplate.emptyViewTitleVariants, ["Inbox zero"])
        XCTAssertEqual(controller.upNextTemplate.emptyViewTitleVariants, ["Nothing queued"])
    }

    @MainActor
    func testCarPlayPagesWithinTheTemplateItemLimitWithoutChangingQueueOrder() throws {
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), player: PlayerController(player: StubAVPlayer()))
        model.upNext = try (1...7).map { try JSONDecoder().decode(Episode.self, from: Data(episodeJSON(id: Int64($0)).utf8)) }
        let controller = CarPlayController(model: model, presenter: StubCarPlayPresenter(), itemLimit: 3)
        defer { model.player.stop() }
        controller.updateTemplates()

        for expected in [[1, 2], [3, 4], [5, 6], [7]] {
            let items = controller.upNextTemplate.sections[0].items.compactMap { $0 as? CPListItem }
            XCTAssertLessThanOrEqual(items.count, 3)
            XCTAssertEqual(items.compactMap { $0.userInfo as? Int64 }, expected.map { Int64($0) })
            if let more = items.last, more.text == "More episodes" {
                var completions = 0
                more.handler?(more) { completions += 1 }
                XCTAssertEqual(completions, 1)
            }
        }
        XCTAssertEqual(model.upNext.map(\.id), Array(1...7).map { Int64($0) })
        XCTAssertEqual(controller.upNextTemplate.leadingNavigationBarButtons.first?.title, "Previous")
    }

    @MainActor
    func testCarPlaySelectionUsesTheSharedPlayerAndFreshServerPlayback() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        let latest = episodeJSON(position: 42, speed: 2)
        let requests = OSAllocatedUnfairLock(initialState: [String]())
        TestURLProtocol.requestHandler = { request in
            requests.withLock { $0.append("\(request.httpMethod ?? "GET") \(request.url!.path)") }
            let body = request.url?.path == "/api/home" ? #"{"inbox":[],"upNext":[]}"# : latest
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        model.inbox = [try makeEpisode()]
        controller.updateTemplates()
        let item = try XCTUnwrap(controller.inboxTemplate.sections[0].items[0] as? CPListItem)
        let completed = expectation(description: "CarPlay finishes the selection spinner")
        var completionCount = 0

        item.handler?(item) { completionCount += 1; completed.fulfill() }
        await fulfillment(of: [completed], timeout: 2)

        XCTAssertEqual(completionCount, 1)
        XCTAssertTrue(model.player === player)
        XCTAssertEqual(player.episode?.id, 1)
        XCTAssertEqual(player.currentTime, 42)
        XCTAssertEqual(player.playbackRate, 2)
        XCTAssertTrue(player.isPlaying)
        XCTAssertTrue(presenter.shown.last === CPNowPlayingTemplate.shared)
        XCTAssertTrue(presenter.errors.isEmpty)
        XCTAssertEqual(requests.withLock { $0.filter { !$0.hasSuffix("/chapters") } }, ["GET /api/home", "GET /api/episodes/1"])

        controller.disconnect()
        XCTAssertTrue(player.isPlaying, "Disconnecting the car display must not stop the shared phone player.")
    }

    @MainActor
    func testCarPlaySpeedListChangesTheShownSpeedAndSavesItForThePodcast() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        let speedWrites = OSAllocatedUnfairLock(initialState: [String]())
        let offline = OSAllocatedUnfairLock(initialState: false)
        TestURLProtocol.requestHandler = { request in
            let path = request.url!.path
            if request.httpMethod != "GET", path.contains("/feeds/") {
                if offline.withLock({ $0 }) { throw URLError(.notConnectedToInternet) }
                speedWrites.withLock { $0.append(path) }
                return (HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data())
            }
            return ok(request, carPlayBody(for: request))
        }
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        XCTAssertTrue(CPNowPlayingTemplate.shared.nowPlayingButtons.isEmpty, "Without an episode there is nothing to control.")

        await player.load(try makeEpisode(), client: client)
        try await waitUntil { shownSpeed() == speedText(1.5) }
        XCTAssertEqual(checkedSpeeds(controller), [1.5])
        XCTAssertEqual(controller.speedTemplate.sections[0].items.count, PlayerController.availablePlaybackRates.count)

        try chooseSpeed(1.75, in: controller)
        XCTAssertEqual(player.playbackRate, 1.75, "The speed changes before the server answers.")
        try await waitUntil { shownSpeed() == speedText(1.75) && checkedSpeeds(controller) == [1.75] }
        await player.setPlaybackRate(1.75)?.value
        try await waitUntil { presenter.shown.last === CPNowPlayingTemplate.shared }
        XCTAssertEqual(speedWrites.withLock { $0.count }, 1)
        XCTAssertTrue(presenter.errors.isEmpty)

        offline.withLock { $0 = true }
        let reported = expectation(description: "The failed save is reported once")
        presenter.onError = { reported.fulfill() }
        try chooseSpeed(2, in: controller)
        try chooseSpeed(3, in: controller)
        await fulfillment(of: [reported], timeout: 2)
        XCTAssertEqual(presenter.errors, ["The playback speed could not be saved."])
        try await waitUntil { shownSpeed() == speedText(1.75) && checkedSpeeds(controller) == [1.75] }

        controller.disconnect()
        XCTAssertTrue(CPNowPlayingTemplate.shared.nowPlayingButtons.isEmpty)
    }

    @MainActor
    func testCarPlaySpeedFollowsThePhoneAndTheNextEpisode() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        let controller = CarPlayController(model: model, presenter: StubCarPlayPresenter())
        TestURLProtocol.requestHandler = { request in
            // Any other status is a refused save, and the player then returns to the previous speed.
            guard request.url!.path.hasSuffix("/playback-options") else { return ok(request, carPlayBody(for: request)) }
            return (HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        await player.load(try makeEpisode(), client: client)
        try await waitUntil { shownSpeed() == speedText(1.5) }

        await player.setPlaybackRate(2)?.value
        XCTAssertNil(player.playbackRateError)
        try await waitUntil { shownSpeed() == speedText(2) }

        let other = try JSONDecoder().decode(Episode.self, from: Data(episodeJSON(id: 5, speed: 1.1).utf8))
        await player.load(other, client: client)
        try await waitUntil { shownSpeed() == speedText(1.1) }
        XCTAssertEqual(checkedSpeeds(controller), [1.1], "A speed only another client offers is listed too.")
    }

    @MainActor
    func testCarPlaySpeedImagesFitTheButtonAndDiffer() throws {
        let images = PlayerController.availablePlaybackRates.map(CarPlayController.speedImage)
        XCTAssertTrue(images.allSatisfy { $0.size == CPNowPlayingButtonMaximumImageSize && $0.renderingMode == .alwaysTemplate })
        XCTAssertEqual(Set(images.compactMap { $0.pngData() }).count, images.count)
    }

    @MainActor
    func testCarPlayNextChapterButtonFollowsTheEpisodesChapters() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        let controller = CarPlayController(model: model, presenter: StubCarPlayPresenter())
        controller.chapters.pollInterval = .milliseconds(20)
        let found = OSAllocatedUnfairLock(initialState: false)
        TestURLProtocol.requestHandler = { request in
            guard request.url!.path == "/api/episodes/1/chapters" else { return ok(request, carPlayBody(for: request)) }
            return ok(request, found.withLock { $0 } ? twoChapters : #"{"status":"pending","chapters":[]}"#)
        }
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        await player.load(try makeEpisode(), client: client)
        try await waitUntil { nowPlayingLabels().count == 2 }
        XCTAssertEqual(nowPlayingLabels(), [speedText(1.5), "Mark as played"])

        found.withLock { $0 = true }
        try await waitUntil { nowPlayingLabels().last == "Next chapter" }
        XCTAssertEqual(CPNowPlayingTemplate.shared.nowPlayingButtons.last?.isEnabled, true)

        controller.chapters.skipToNext()
        XCTAssertEqual(player.currentTime, 30)
        try await waitUntil { CPNowPlayingTemplate.shared.nowPlayingButtons.last?.isEnabled == false }
        XCTAssertEqual(nowPlayingLabels().last, "Next chapter", "In the last chapter the button is dimmed, not gone.")
        controller.chapters.skipToNext()
        XCTAssertEqual(player.currentTime, 30)

        await player.load(try JSONDecoder().decode(Episode.self, from: Data(episodeJSON(id: 5).utf8)), client: client)
        try await waitUntil { nowPlayingLabels() == [speedText(1.5), "Mark as played"] }
    }

    @MainActor
    func testCarPlayMarksTheEpisodeAsPlayedAfterConfirmationAndReturnsToTheLists() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        let writes = OSAllocatedUnfairLock(initialState: 0)
        let refuses = OSAllocatedUnfairLock(initialState: true)
        TestURLProtocol.requestHandler = { request in
            guard request.url!.path == "/api/episodes/1/played" else { return ok(request, carPlayBody(for: request)) }
            writes.withLock { $0 += 1 }
            let status = refuses.withLock { $0 } ? 500 : 204
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data())
        }
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        await player.load(try makeEpisode(), client: client)

        controller.confirmMarkPlayed()
        try await waitUntil { presenter.confirmations.count == 1 }
        XCTAssertEqual(writes.withLock { $0 }, 0, "Nothing happens before the listener confirms.")
        presenter.confirmations[0]()
        try await waitUntil { presenter.errors == ["The episode could not be marked as played."] }
        XCTAssertEqual(player.episode?.id, 1)
        XCTAssertEqual(presenter.rootReturns, 0)

        refuses.withLock { $0 = false }
        controller.confirmMarkPlayed()
        try await waitUntil { presenter.confirmations.count == 2 }
        presenter.confirmations[1]()
        try await waitUntil { presenter.rootReturns == 1 }
        XCTAssertNil(player.episode)
        XCTAssertEqual(writes.withLock { $0 }, 2)
        XCTAssertTrue(CPNowPlayingTemplate.shared.nowPlayingButtons.isEmpty)

        // An answer to a question about an episode that is no longer loaded does nothing.
        await player.load(try JSONDecoder().decode(Episode.self, from: Data(episodeJSON(id: 5).utf8)), client: client)
        presenter.confirmations[1]()
        XCTAssertFalse(player.episode == nil)
        XCTAssertEqual(writes.withLock { $0 }, 2)
    }

    @MainActor
    func testCarPlayFailedSelectionCompletesAndShowsAnErrorWithoutStartingPlayback() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        TestURLProtocol.requestHandler = { request in
            if request.url?.path == "/api/episodes/1" { throw URLError(.notConnectedToInternet) }
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(#"{"inbox":[],"upNext":[]}"#.utf8))
        }
        defer { controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        model.inbox = [try makeEpisode()]
        controller.updateTemplates()
        let item = try XCTUnwrap(controller.inboxTemplate.sections[0].items[0] as? CPListItem)
        let completed = expectation(description: "A failed selection finishes its spinner")

        item.handler?(item) { completed.fulfill() }
        await fulfillment(of: [completed], timeout: 2)

        XCTAssertFalse(player.isPlaying)
        XCTAssertNil(player.episode)
        XCTAssertEqual(presenter.errors, [URLError(.notConnectedToInternet).localizedDescription])
        XCTAssertTrue(presenter.shown.isEmpty)
    }

    @MainActor
    func testCarPlayDisconnectCancelsAnInFlightSelection() async throws {
        let client = try makeClient()
        let player = PlayerController(player: StubAVPlayer())
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: client, player: player)
        player.cachedMediaURL = nil
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        let latest = episodeJSON()
        TestURLProtocol.requestHandler = { request in
            let body = request.url?.path == "/api/home" ? #"{"inbox":[],"upNext":[]}"# : latest
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        defer {
            controller.disconnect()
            player.stop()
            TestURLProtocol.requestHandler = nil
            TestURLProtocol.responseDelivery = nil
        }
        await controller.connect()
        model.inbox = [try makeEpisode()]
        controller.updateTemplates()
        let item = try XCTUnwrap(controller.inboxTemplate.sections[0].items[0] as? CPListItem)
        let requested = expectation(description: "Episode loading is in flight")
        let completed = expectation(description: "Canceled selection finishes its spinner")
        TestURLProtocol.responseDelivery = { _, _ in requested.fulfill() }

        item.handler?(item) { completed.fulfill() }
        await fulfillment(of: [requested], timeout: 2)
        controller.disconnect()
        await fulfillment(of: [completed], timeout: 2)

        XCTAssertNil(player.episode)
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(presenter.shown.isEmpty)
        XCTAssertTrue(presenter.errors.isEmpty)
        XCTAssertNil(model.errorMessage, "Display cancellation is not a network error.")
    }

    @MainActor
    func testCarPlayDisconnectDuringAudioActivationDoesNotStartTheCanceledSelection() async throws {
        let activating = expectation(description: "The selected episode is activating audio")
        let deactivated = expectation(description: "The canceled request relinquishes audio")
        let release = DispatchSemaphore(value: 0)
        let session = PlaybackAudioSession(
            activate: {
                activating.fulfill()
                guard release.wait(timeout: .now() + 3) == .success else { throw APIError.invalidResponse }
            },
            deactivate: { deactivated.fulfill() }
        )
        let engine = StubAVPlayer()
        let player = PlayerController(player: engine, audioSession: session)
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: try makeClient(), player: player)
        player.cachedMediaURL = nil
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        let latest = episodeJSON()
        TestURLProtocol.requestHandler = { request in
            let body = request.url?.path == "/api/home" ? #"{"inbox":[],"upNext":[]}"# : latest
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        defer { release.signal(); controller.disconnect(); player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()
        model.inbox = [try makeEpisode()]
        controller.updateTemplates()
        let item = try XCTUnwrap(controller.inboxTemplate.sections[0].items[0] as? CPListItem)
        let completed = expectation(description: "The canceled selection completes")

        item.handler?(item) { completed.fulfill() }
        await fulfillment(of: [activating], timeout: 2)
        controller.disconnect()
        release.signal()
        await fulfillment(of: [completed, deactivated], timeout: 2)

        XCTAssertEqual(engine.timeControlStatus, .paused)
        XCTAssertFalse(player.isPlaying)
        XCTAssertTrue(presenter.shown.isEmpty)
        XCTAssertTrue(presenter.errors.isEmpty)
    }

    @MainActor
    func testCarPlaySceneManifestKeepsThePhoneSceneUnderSwiftUI() throws {
        let manifest = try XCTUnwrap(Bundle.main.infoDictionary?["UIApplicationSceneManifest"] as? [String: Any])
        XCTAssertEqual(manifest["UIApplicationSupportsMultipleScenes"] as? Bool, true)
        let configurations = try XCTUnwrap(manifest["UISceneConfigurations"] as? [String: Any])
        let carPlay = try XCTUnwrap(configurations["CPTemplateApplicationSceneSessionRoleApplication"] as? [[String: String]])
        XCTAssertEqual(carPlay.first?["UISceneClassName"], "CPTemplateApplicationScene")
        XCTAssertEqual(carPlay.first?["UISceneDelegateClassName"], "Fossip.CarPlaySceneDelegate")
        XCTAssertNil(configurations["UIWindowSceneSessionRoleApplication"], "The phone scene must remain SwiftUI-managed.")
        XCTAssertFalse(FossipAppDelegate().responds(to: #selector(UIApplicationDelegate.application(_:configurationForConnecting:options:))), "Forwarding SwiftUI's existing scene configuration back to SwiftUI causes recursive scene delegation.")
    }

    @MainActor
    func testCarPlayObservesPhoneLibraryChangesAndStopsObservingAfterDisconnect() async throws {
        let model = AppModel.isolated(configuration: try carPlayConfiguration(), client: try makeClient(), player: PlayerController(player: StubAVPlayer()))
        let presenter = StubCarPlayPresenter()
        let controller = CarPlayController(model: model, presenter: presenter)
        TestURLProtocol.requestHandler = { request in
            (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(#"{"inbox":[],"upNext":[]}"#.utf8))
        }
        defer { controller.disconnect(); model.player.stop(); TestURLProtocol.requestHandler = nil }
        await controller.connect()

        model.inbox = [try makeEpisode()]
        // Drain the actor work queued by objectWillChange without a time-based sleep.
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(controller.inboxTemplate.itemCount, 1)
        let firstItem = controller.inboxTemplate.sections[0].items[0]
        controller.updateTemplates()
        XCTAssertTrue(firstItem === controller.inboxTemplate.sections[0].items[0], "An unchanged snapshot must not recreate list items.")

        controller.disconnect()
        model.inbox = []
        await Task.yield()
        await Task.yield()
        XCTAssertEqual(controller.inboxTemplate.itemCount, 1, "A disconnected scene must release its model observation.")
    }
}

@MainActor
private final class StubCarPlayPresenter: CarPlayTemplatePresenting {
    var root: CPTemplate?
    var shown: [CPTemplate] = []
    var errors: [String] = []
    var confirmations: [@MainActor () -> Void] = []
    var rootReturns = 0
    var onSetRoot: (() -> Void)?
    var onError: (() -> Void)?

    func setRoot(_ template: CPTemplate) async throws {
        root = template
        onSetRoot?()
    }

    func show(_ template: CPTemplate) async throws { shown.append(template) }
    func showRoot() async throws { rootReturns += 1 }
    func confirm(_ message: String, actionTitle: String, action: @escaping @MainActor () -> Void) async throws {
        confirmations.append(action)
    }
    func showError(_ message: String) async throws {
        errors.append(message)
        onError?()
    }
}

private let twoChapters = #"{"status":"fetched","source":"json","chapters":[{"startSeconds":0,"title":"Intro","hidden":false},{"startSeconds":30,"title":"Topic","hidden":false}]}"#

@Sendable private func ok(_ request: URLRequest, _ body: String) -> (HTTPURLResponse, Data) {
    (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
}

/// An empty library, no chapters, and episode 1 at every other address.
@Sendable private func carPlayBody(for request: URLRequest) -> String {
    let path = request.url!.path
    if path == "/api/home" { return #"{"inbox":[],"upNext":[]}"# }
    if path.hasSuffix("/chapters") { return #"{"status":"none","chapters":[]}"# }
    return episodeJSON()
}

@MainActor
private func nowPlayingLabels() -> [String] {
    CPNowPlayingTemplate.shared.nowPlayingButtons.map { button in
        guard let image = (button as? CPNowPlayingImageButton)?.image else { return "no image" }
        if let label = image.accessibilityLabel { return label }
        // CarPlay copies a drawn image without its label, so the speed is recognized by its pixels.
        let pixels = image.pngData()
        let rate = (PlayerController.availablePlaybackRates + [1.1]).first { CarPlayController.speedImage($0).pngData() == pixels }
        return rate.map(PlayerController.playbackRateText) ?? "unknown image"
    }
}

/// In the device's own number format, such as "1.5×" or "1,5×".
@MainActor
private func speedText(_ rate: Double) -> String { PlayerController.playbackRateText(rate) }

@MainActor
private func shownSpeed() -> String? { nowPlayingLabels().first }

@MainActor
private func speedItems(_ controller: CarPlayController) -> [CPListItem] {
    controller.speedTemplate.sections.flatMap(\.items).compactMap { $0 as? CPListItem }
}

@MainActor
private func checkedSpeeds(_ controller: CarPlayController) -> [Double] {
    speedItems(controller).filter { $0.accessoryImage != nil }.compactMap { $0.userInfo as? Double }
}

@MainActor
private func chooseSpeed(_ rate: Double, in controller: CarPlayController) throws {
    let item = try XCTUnwrap(speedItems(controller).first { $0.userInfo as? Double == rate })
    item.handler?(item) {}
}
