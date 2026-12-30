import Combine
import Foundation

/// Asking the server for an episode's chapters, which it may still be looking up.
enum ChapterLookup {
    /// Poll a pending lookup every few seconds, for about a minute.
    static let interval: Duration = .seconds(5)
    static let attempts = 12

    /// Reports the listed chapters of every answer. True once the server has given its final answer;
    /// false when it was still looking after the last attempt, or could not be asked.
    @MainActor
    static func poll(
        interval: Duration = interval,
        load: () async throws -> EpisodeChapters?,
        update: ([Chapter]) -> Void
    ) async -> Bool {
        for attempt in 0..<attempts {
            if attempt > 0 {
                do { try await Task.sleep(for: interval) } catch { return false }
            }
            guard let result = try? await load(), !Task.isCancelled else { return false }
            update(result.listed)
            if !result.isPending { return true }
        }
        return false
    }
}

/// The loaded episode's chapters for a screen that is not the Now Playing card, such as CarPlay.
/// The screen says when to look (`follow`), so loading an episode never requests chapters by itself.
@MainActor
public final class NowPlayingChapters: ObservableObject {
    @Published private(set) var chapters: [Chapter] = []

    private let model: AppModel
    private var episodeID: Int64?
    private var isSettled = false
    private var lookup: Task<Void, Never>?
    /// Tests shorten it.
    var pollInterval = ChapterLookup.interval

    public init(model: AppModel) {
        self.model = model
    }

    public var isEmpty: Bool { chapters.isEmpty }
    /// False in the last chapter, where there is nothing to skip to.
    public var hasNext: Bool { nextStart != nil }

    private var nextStart: Double? {
        ChapterNavigation.nextStart(in: chapters, at: model.player.currentTime)
    }

    /// Looks up the chapters of the episode that is loaded now. Does nothing while that is still the
    /// same episode, so it can be called on every change of the player.
    public func follow() {
        let loaded = model.player.episode?.id
        guard loaded != episodeID else { return }
        stop()
        episodeID = loaded
        startLookup()
    }

    /// Asks again when the last lookup ended without the server's final answer, for example without a connection.
    public func retryIfNeeded() {
        guard !isSettled, lookup == nil else { return }
        startLookup()
    }

    public func stop() {
        lookup?.cancel()
        lookup = nil
        episodeID = nil
        isSettled = false
        if !chapters.isEmpty { chapters = [] }
    }

    public func skipToNext() {
        guard episodeID == model.player.episode?.id, let nextStart else { return }
        model.player.seek(to: nextStart)
    }

    private func startLookup() {
        guard let episodeID else { return }
        lookup = Task { [weak self, model, pollInterval] in
            let settled = await ChapterLookup.poll(interval: pollInterval) {
                try await model.chapters(for: episodeID)
            } update: { chapters in
                if self?.chapters != chapters { self?.chapters = chapters }
            }
            guard let self, !Task.isCancelled else { return }
            self.isSettled = settled
            self.lookup = nil
        }
    }
}
