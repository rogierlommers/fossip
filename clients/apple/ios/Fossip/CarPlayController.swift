import CarPlay
import FossipKit
import Combine
import os
import UIKit

@MainActor
protocol CarPlayTemplatePresenting: AnyObject {
    func setRoot(_ template: CPTemplate) async throws
    func show(_ template: CPTemplate) async throws
    func showRoot() async throws
    func showError(_ message: String) async throws
    /// Asks before `action` runs; it runs after the question has left the screen, so it can show an error.
    func confirm(_ message: String, actionTitle: String, action: @escaping @MainActor () -> Void) async throws
}

@MainActor
final class CarPlayPresenter: CarPlayTemplatePresenting {
    private let interfaceController: CPInterfaceController

    init(interfaceController: CPInterfaceController) {
        self.interfaceController = interfaceController
    }

    func setRoot(_ template: CPTemplate) async throws {
        guard try await interfaceController.setRootTemplate(template, animated: false) else {
            throw PresentationError.failed
        }
    }

    func show(_ template: CPTemplate) async throws {
        if interfaceController.topTemplate === template { return }
        let succeeded: Bool
        if interfaceController.templates.contains(where: { $0 === template }) {
            succeeded = try await interfaceController.pop(to: template, animated: true)
        } else {
            succeeded = try await interfaceController.pushTemplate(template, animated: true)
        }
        guard succeeded else { throw PresentationError.failed }
    }

    func showRoot() async throws {
        guard interfaceController.templates.count > 1 else { return }
        guard try await interfaceController.popToRootTemplate(animated: true) else { throw PresentationError.failed }
    }

    func confirm(_ message: String, actionTitle: String, action: @escaping @MainActor () -> Void) async throws {
        guard interfaceController.presentedTemplate == nil else { return }
        let confirm = CPAlertAction(title: actionTitle, style: .default) { [weak self] _ in
            Task {
                _ = try? await self?.interfaceController.dismissTemplate(animated: true)
                action()
            }
        }
        let cancel = CPAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            Task { try? await self?.interfaceController.dismissTemplate(animated: true) }
        }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [confirm, cancel])
        guard try await interfaceController.presentTemplate(alert, animated: true) else {
            throw PresentationError.failed
        }
    }

    func showError(_ message: String) async throws {
        guard interfaceController.presentedTemplate == nil else { return }
        let dismiss = CPAlertAction(title: "OK", style: .default) { [weak self] _ in
            Task { try? await self?.interfaceController.dismissTemplate(animated: true) }
        }
        let alert = CPAlertTemplate(titleVariants: [message], actions: [dismiss])
        guard try await interfaceController.presentTemplate(alert, animated: true) else {
            throw PresentationError.failed
        }
    }

    private enum PresentationError: Error { case failed }
}

@MainActor
final class CarPlayController: NSObject, @preconcurrency CPNowPlayingTemplateObserver {
    enum Collection: CaseIterable {
        case upNext, inbox

        var title: String { self == .upNext ? "Up Next" : "Inbox" }
        var symbol: String { self == .upNext ? "text.line.first.and.arrowtriangle.forward" : "tray" }
        var emptyTitle: String { self == .upNext ? "Nothing queued" : "Inbox zero" }
    }

    let rootTemplate: CPTabBarTemplate
    let upNextTemplate = CPListTemplate(title: "Up Next", sections: [])
    let inboxTemplate = CPListTemplate(title: "Inbox", sections: [])
    private let nowPlayingQueueTemplate = CPListTemplate(title: "Up Next", sections: [])
    /// The speeds to choose from. A list, because CarPlay allows no other template on top of Now Playing.
    let speedTemplate = CPListTemplate(title: "Playback Speed", sections: [])
    let chapters: NowPlayingChapters
    private let model: AppModel
    private let presenter: any CarPlayTemplatePresenting
    private let itemLimit: Int
    private var observation: AnyCancellable?
    private var refreshTask: Task<Void, Never>?
    private var selectionTask: Task<Void, Never>?
    private var speedTask: Task<Void, Never>?
    private var playedTask: Task<Void, Never>?
    private var lastControls: Controls?
    private var pages: [Collection: Int] = [:]
    private var lastSnapshot: Snapshot?
    private var isConnected = false
    private var isRefreshing = false
    private let logger = Logger(subsystem: "org.rogierlommers.fossip", category: "carplay")

    init(model: AppModel, presenter: any CarPlayTemplatePresenting, itemLimit: Int = CPListTemplate.maximumItemCount) {
        self.model = model
        self.presenter = presenter
        chapters = NowPlayingChapters(model: model)
        self.itemLimit = max(2, itemLimit)
        rootTemplate = CPTabBarTemplate(templates: [upNextTemplate, inboxTemplate])
        super.init()
        upNextTemplate.tabTitle = Collection.upNext.title
        upNextTemplate.tabImage = UIImage(systemName: Collection.upNext.symbol)
        inboxTemplate.tabTitle = Collection.inbox.title
        inboxTemplate.tabImage = UIImage(systemName: Collection.inbox.symbol)
    }

    func connect() async {
        isConnected = true
        observation = model.objectWillChange.merge(with: model.player.objectWillChange, chapters.objectWillChange).sink { [weak self] _ in
            // Published values change after objectWillChange; render on the next actor turn.
            Task { @MainActor [weak self] in
                guard let self, self.isConnected else { return }
                self.updateTemplates()
            }
        }
        CPNowPlayingTemplate.shared.add(self)
        CPNowPlayingTemplate.shared.isUpNextButtonEnabled = true
        CPNowPlayingTemplate.shared.upNextTitle = "Up Next"
        updateTemplates()
        do {
            try await presenter.setRoot(rootTemplate)
            guard !Task.isCancelled, isConnected else { return }
            await refresh()
        } catch {
            logger.error("Could not install the CarPlay root template.")
        }
    }

    func disconnect() {
        isConnected = false
        observation?.cancel()
        observation = nil
        refreshTask?.cancel()
        refreshTask = nil
        selectionTask?.cancel()
        selectionTask = nil
        speedTask?.cancel()
        speedTask = nil
        // Not cancelled: the listener asked for it, and a half-done request would leave the episode paused.
        playedTask = nil
        chapters.stop()
        lastControls = nil
        CPNowPlayingTemplate.shared.updateNowPlayingButtons([])
        CPNowPlayingTemplate.shared.remove(self)
        // CarPlay disconnection must not stop the phone's shared audio player.
    }

    func requestRefresh() {
        if isConnected { chapters.retryIfNeeded() }
        guard isConnected, refreshTask == nil, !isRefreshing else { return }
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer { self.refreshTask = nil }
            await self.refresh()
        }
    }

    private func refresh() async {
        guard isConnected, !isRefreshing, model.configuration != nil else { return }
        isRefreshing = true
        defer {
            isRefreshing = false
            if isConnected { updateTemplates() }
        }
        await model.refresh()
    }

    func updateTemplates() {
        updateNowPlayingControls()
        let snapshot = Snapshot(
            configured: model.configuration != nil,
            loading: model.isLoading,
            error: model.errorMessage ?? model.lastSyncError,
            inbox: model.inbox,
            upNext: model.upNext,
            currentEpisodeID: model.player.episode?.id,
            playing: model.player.isPlaying
        )
        // The player publishes elapsed time every second; don't rebuild lists for those ticks.
        guard snapshot != lastSnapshot else { return }
        lastSnapshot = snapshot
        update(upNextTemplate, collection: .upNext, snapshot: snapshot)
        update(inboxTemplate, collection: .inbox, snapshot: snapshot)
        update(nowPlayingQueueTemplate, collection: .upNext, snapshot: snapshot)
    }

    private func update(_ template: CPListTemplate, collection: Collection, snapshot: Snapshot) {
        let episodes = snapshot.configured ? (collection == .upNext ? snapshot.upNext : snapshot.inbox) : []
        let pageSize = episodes.count > itemLimit ? itemLimit - 1 : itemLimit
        let page = min(pages[collection, default: 0], max(0, (episodes.count - 1) / pageSize))
        pages[collection] = page
        let start = page * pageSize
        let visible = episodes.dropFirst(start).prefix(pageSize)
        var items: [CPListItem] = visible.map { episode in
            let details = [episode.podcastTitle, episode.playTimeLeft.map { "\($0) left" }].compactMap { $0 }.joined(separator: " · ")
            let item = CPListItem(text: episode.title, detailText: details)
            item.isPlaying = snapshot.currentEpisodeID == episode.id && snapshot.playing
            item.userInfo = episode.id
            item.handler = { [weak self] _, completion in
                guard let self else { completion(); return }
                self.select(episode, completion: completion)
            }
            return item
        }
        if start + visible.count < episodes.count {
            let more = CPListItem(text: "More episodes", detailText: "Continue browsing \(collection.title)")
            more.handler = { [weak self] _, completion in
                defer { completion() }
                self?.changePage(collection, to: page + 1)
            }
            items.append(more)
        }
        let header = snapshot.error != nil && !episodes.isEmpty ? "Sync failed · Showing previously loaded episodes" : nil
        template.updateSections(items.isEmpty ? [] : [CPListSection(items: items, header: header, sectionIndexTitle: nil)])
        if !snapshot.configured {
            template.emptyViewTitleVariants = ["Set up on iPhone"]
            template.emptyViewSubtitleVariants = ["Connect to your Fossip server in the iPhone app while parked."]
        } else if snapshot.loading {
            template.emptyViewTitleVariants = ["Syncing…"]
            template.emptyViewSubtitleVariants = ["Loading your podcasts from Fossip."]
        } else if let error = snapshot.error {
            template.emptyViewTitleVariants = ["Unable to sync"]
            template.emptyViewSubtitleVariants = [error, "Check your connection and tap Sync."]
        } else {
            template.emptyViewTitleVariants = [collection.emptyTitle]
            template.emptyViewSubtitleVariants = ["Manage your podcasts in the iPhone app while parked."]
        }
        template.leadingNavigationBarButtons = page == 0 ? [] : [CPBarButton(title: "Previous") { [weak self] _ in
            self?.changePage(collection, to: page - 1)
        }]
        let sync = CPBarButton(title: "Sync") { [weak self] _ in self?.requestRefresh() }
        sync.isEnabled = snapshot.configured && !snapshot.loading
        let nowPlaying = CPBarButton(title: "Now Playing") { [weak self] _ in
            self?.show(CPNowPlayingTemplate.shared)
        }
        nowPlaying.isEnabled = snapshot.currentEpisodeID != nil
        template.trailingNavigationBarButtons = [sync, nowPlaying]
    }

    private func changePage(_ collection: Collection, to page: Int) {
        pages[collection] = page
        lastSnapshot = nil
        updateTemplates()
    }

    private func select(_ episode: Episode, completion: @escaping () -> Void) {
        selectionTask?.cancel()
        selectionTask = Task { [weak self] in
            defer { completion() }
            guard let self, self.isConnected, !Task.isCancelled else { return }
            let succeeded = await self.model.playNow(episode)
            guard self.isConnected, !Task.isCancelled else { return }
            if !succeeded, self.model.errorMessage == nil,
               self.model.player.isPlaying, self.model.player.episode?.id != episode.id {
                return // A newer selection on the phone superseded this display's request.
            }
            do {
                if succeeded {
                    try await self.presenter.show(CPNowPlayingTemplate.shared)
                } else {
                    try await self.presenter.showError(self.model.errorMessage ?? self.model.player.errorMessage ?? "Unable to play this episode. Try again while connected.")
                }
            } catch {
                self.logger.error("Could not present the CarPlay playback result.")
            }
        }
    }

    // MARK: Now Playing controls

    private func updateNowPlayingControls() {
        guard isConnected else { return }
        // Chapters are asked for here, by the connected display, and never by the player's load path.
        // CarPlay does not tell when its own Now Playing screen opens, so a loaded episode is enough.
        chapters.follow()
        let controls = Controls(
            hasEpisode: model.player.episode != nil,
            playbackRate: model.player.playbackRate,
            isMarkingPlayed: playedTask != nil,
            hasChapters: !chapters.isEmpty,
            hasNextChapter: chapters.hasNext
        )
        // The player publishes elapsed time every second; the buttons are replaced only when they change.
        guard controls != lastControls else { return }
        lastControls = controls
        CPNowPlayingTemplate.shared.updateNowPlayingButtons(controls.hasEpisode ? buttons(for: controls) : [])
        updateSpeedList(current: controls.playbackRate)
    }

    private func buttons(for controls: Controls) -> [CPNowPlayingButton] {
        // Not CPNowPlayingPlaybackRateButton: its label is the system's and reads 0x while paused.
        let speed = CPNowPlayingImageButton(image: Self.speedImage(controls.playbackRate)) { [weak self] _ in
            guard let self else { return }
            self.show(self.speedTemplate)
        }
        let played = CPNowPlayingImageButton(image: Self.symbol("checkmark.circle", label: "Mark as played")) { [weak self] _ in
            self?.confirmMarkPlayed()
        }
        played.isEnabled = !controls.isMarkingPlayed
        guard controls.hasChapters else { return [speed, played] }
        let next = CPNowPlayingImageButton(image: Self.symbol("forward.end.fill", label: "Next chapter")) { [weak self] _ in
            self?.chapters.skipToNext()
        }
        next.isEnabled = controls.hasNextChapter
        return [speed, played, next]
    }

    private static func symbol(_ name: String, label: String) -> UIImage {
        let image = UIImage(systemName: name) ?? UIImage()
        image.accessibilityLabel = label
        return image
    }

    /// The speed as a single-color image, which CarPlay tints like a symbol. The image may be only
    /// 20 points wide, so the narrow bold type is what keeps "1.25×" readable.
    static func speedImage(_ rate: Double) -> UIImage {
        let text = PlayerController.playbackRateText(rate) as NSString
        let size = CPNowPlayingButtonMaximumImageSize
        func attributes(_ pointSize: CGFloat) -> [NSAttributedString.Key: Any] {
            [.font: UIFont.systemFont(ofSize: pointSize, weight: .bold, width: .compressed), .foregroundColor: UIColor.black]
        }
        let full = text.size(withAttributes: attributes(size.height))
        // Never larger than "1.5×" would be, so short speeds do not stand out from longer ones.
        let widest = max(full.width, ("1.5×" as NSString).size(withAttributes: attributes(size.height)).width)
        let pointSize = size.height * min(1, size.width / widest, size.height / full.height)
        let fitted = text.size(withAttributes: attributes(pointSize))
        return UIGraphicsImageRenderer(size: size).image { _ in
            text.draw(
                at: CGPoint(x: (size.width - fitted.width) / 2, y: (size.height - fitted.height) / 2),
                withAttributes: attributes(pointSize)
            )
        }.withRenderingMode(.alwaysTemplate)
    }

    private func updateSpeedList(current: Double) {
        var rates = PlayerController.availablePlaybackRates
        // Another client may have set a speed in between; it is listed too, so one is always checked.
        if !rates.contains(current) { rates = (rates + [current]).sorted() }
        let items = rates.map { rate in
            let item = CPListItem(
                text: PlayerController.playbackRateText(rate),
                detailText: nil,
                image: nil,
                accessoryImage: rate == current ? UIImage(systemName: "checkmark") : nil,
                accessoryType: .none
            )
            item.userInfo = rate
            item.handler = { [weak self] _, completion in
                defer { completion() }
                self?.selectPlaybackRate(rate)
            }
            return item
        }
        speedTemplate.updateSections([CPListSection(items: items)])
    }

    /// Changes the speed at once and returns to Now Playing; the player saves it for the podcast
    /// and undoes it when that fails.
    private func selectPlaybackRate(_ rate: Double) {
        guard isConnected else { return }
        show(CPNowPlayingTemplate.shared)
        guard let episodeID = model.player.episode?.id, let save = model.player.setPlaybackRate(rate) else { return }
        // Quick choices share one save, so only the last one reports its failure.
        speedTask?.cancel()
        speedTask = Task { [weak self] in
            await save.value
            guard let self, self.isConnected, !Task.isCancelled,
                  self.model.player.episode?.id == episodeID, self.model.player.playbackRateError != nil else { return }
            do { try await self.presenter.showError("The playback speed could not be saved.") }
            catch { self.logger.error("Could not present the CarPlay speed error.") }
        }
    }

    /// Asks first, like the phone: a mistaken tap would stop playback and archive the episode.
    func confirmMarkPlayed() {
        guard isConnected, playedTask == nil, let episode = model.player.episode else { return }
        Task { [weak self] in
            guard let self, self.isConnected else { return }
            do {
                try await self.presenter.confirm("Mark this episode as played?", actionTitle: "Mark as Played") { [weak self] in
                    self?.markPlayed(episode.id)
                }
            } catch {
                self.logger.error("Could not present the CarPlay played confirmation.")
            }
        }
    }

    /// Nothing is loaded afterwards, as on the phone, so the display returns to the lists to choose from.
    private func markPlayed(_ episodeID: Int64) {
        // The episode may have ended while the question was open; the next one was not meant.
        guard isConnected, playedTask == nil, model.player.episode?.id == episodeID else { return }
        playedTask = Task { [weak self] in
            guard let self else { return }
            let succeeded = await self.model.markNowPlayingAsPlayed()
            guard self.isConnected else { return }
            self.playedTask = nil
            self.updateTemplates()
            do {
                if !succeeded {
                    try await self.presenter.showError("The episode could not be marked as played.")
                } else if self.model.player.episode == nil {
                    try await self.presenter.showRoot()
                }
            } catch {
                self.logger.error("Could not present the CarPlay played result.")
            }
        }
        updateTemplates()
    }

    private func show(_ template: CPTemplate) {
        guard isConnected else { return }
        Task { [weak self] in
            guard let self, self.isConnected else { return }
            do { try await self.presenter.show(template) }
            catch { self.logger.error("Could not present a CarPlay template.") }
        }
    }

    func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        show(nowPlayingQueueTemplate)
    }

    /// What the Now Playing buttons and the speed list show.
    private struct Controls: Equatable {
        let hasEpisode: Bool
        let playbackRate: Double
        let isMarkingPlayed: Bool
        let hasChapters: Bool
        let hasNextChapter: Bool
    }

    private struct Snapshot: Equatable {
        let configured: Bool
        let loading: Bool
        let error: String?
        let inbox: [Episode]
        let upNext: [Episode]
        let currentEpisodeID: Int64?
        let playing: Bool
    }
}
