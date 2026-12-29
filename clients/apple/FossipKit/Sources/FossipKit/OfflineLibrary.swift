import Foundation

/// Listening this device did that the server has not accepted yet.
struct OfflineProgress: Codable, Equatable, Sendable {
    let position: Double
    let duration: Double
    let completed: Bool
    /// When it was listened to, by this device's clock; decides whether the server's copy is newer.
    let changedAt: Date

    func isNewer(than episode: Episode) -> Bool {
        episode.playbackUpdatedDate.map { changedAt > $0 } ?? true
    }
}

/// What this device needs to be useful without the server, kept across launches: the last Inbox and
/// Up Next the server sent, and progress it has not accepted. It is a copy for reading only; the
/// server still owns the queue and episode states.
///
/// Files are written on one serial queue, so a later write or a `clear` cannot be overtaken.
final class OfflineLibrary: @unchecked Sendable {
    /// Files from another server must never be shown, or sent, to this one.
    private struct Stored<Value: Codable>: Codable {
        let server: URL?
        let value: Value
    }

    private let directory: URL
    private let queue = DispatchQueue(label: "org.rogierlommers.fossip.offline-library", qos: .utility)
    private var homeFile: URL { directory.appending(path: "home.json") }
    private var progressFile: URL { directory.appending(path: "progress.json") }

    init(directory: URL? = nil) {
        // Not the caches directory: iOS may empty that, and unsent progress exists nowhere else.
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "FossipOffline", directoryHint: .isDirectory)
    }

    func saveHome(_ home: HomeResponse, server: URL?) {
        queue.async { self.write(Stored(server: server, value: home), to: self.homeFile) }
    }

    func home(server: URL?) async -> HomeResponse? {
        await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.read(HomeResponse.self, from: self.homeFile, server: server)) }
        }
    }

    /// On disk when this returns: the app may be quit right after the save that failed.
    func saveProgress(_ progress: [Int64: OfflineProgress], server: URL?) {
        queue.sync { self.write(Stored(server: server, value: progress), to: self.progressFile) }
    }

    /// Small enough to read while the model is created, before anything can be played.
    func progress(server: URL?) -> [Int64: OfflineProgress] {
        queue.sync { read([Int64: OfflineProgress].self, from: progressFile, server: server) ?? [:] }
    }

    func clear() {
        queue.sync { try? FileManager.default.removeItem(at: directory) }
    }

    private func write<Value: Encodable>(_ value: Value, to file: URL) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private func read<Value: Codable>(_ type: Value.Type, from file: URL, server: URL?) -> Value? {
        guard let data = try? Data(contentsOf: file),
              let stored = try? JSONDecoder().decode(Stored<Value>.self, from: data),
              stored.server == server else { return nil }
        return stored.value
    }
}
