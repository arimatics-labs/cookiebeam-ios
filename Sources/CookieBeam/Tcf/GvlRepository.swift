import Foundation

struct GvlSnapshot: Codable, Equatable, Sendable {
    var body: String
    var etag: String?
    var fetchedAt: Int64?
    var latestKnownVersion: Int
    var configuration: String? = nil
    func usable(_ now: Int64, latest: Int? = nil) -> Bool {
        let known = latest ?? latestKnownVersion
        guard let gvl = try? Gvl.parse(body), gvl.version > 0, known > 0, gvl.version >= known - 1,
              let fetched = fetchedAt, fetched >= 0, fetched <= now else { return false }
        return now - fetched <= 604800000
    }
}
enum GvlResponse { case fetched(body: String, etag: String?), notModified }
/// Scoped to one selection and language; refresh runs on the SDK's background queue.
/// Cache callbacks own an atomic file in the app caches directory, never the IAB store.
final class GvlRepository {
    enum Failure: Error { case invalidResponse }
    private let lock = NSRecursiveLock()
    private var snapshot: GvlSnapshot?
    private var latest: Int
    private let save: (GvlSnapshot) throws -> Void
    init(load: () throws -> GvlSnapshot?, save: @escaping (GvlSnapshot) throws -> Void) {
        snapshot = try? load()
        latest = snapshot?.latestKnownVersion ?? 0
        self.save = save
    }
    func state() -> GvlSnapshot? {
        lock.lock(); defer { lock.unlock() }
        guard var value = snapshot else { return nil }
        value.latestKnownVersion = latest
        return value
    }
    func current(_ now: Int64) -> Gvl? {
        lock.lock(); defer { lock.unlock() }
        guard let snapshot, snapshot.usable(now, latest: latest) else { return nil }
        return try? Gvl.parse(snapshot.body)
    }
    func observeLatest(_ version: Int) {
        lock.lock(); defer { lock.unlock() }
        latest = max(latest, version)
    }
    func acceptBundled(_ candidate: GvlSnapshot, now: Int64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let known = max(latest, candidate.latestKnownVersion)
        guard candidate.usable(now, latest: known) else { return false }
        snapshot = candidate
        snapshot?.latestKnownVersion = known
        latest = known
        return true
    }
    func refresh(_ now: Int64, fetch: (String?) throws -> GvlResponse) {
        lock.lock(); defer { lock.unlock() }
        do {
            var next: GvlSnapshot
            switch try fetch(snapshot?.etag) {
            case let .fetched(body, etag):
                let gvl = try Gvl.parse(body)
                guard gvl.version > 0, gvl.policy > 0 else { throw Failure.invalidResponse }
                next = .init(body: body, etag: etag, fetchedAt: now, latestKnownVersion: max(latest, gvl.version))
            case .notModified:
                guard let previous = snapshot else { throw Failure.invalidResponse }
                next = previous
                next.fetchedAt = now
                next.latestKnownVersion = latest
            }
            guard next.usable(now) else { return }
            try save(next)
            snapshot = next
            latest = next.latestKnownVersion
        } catch {
            // Retain data and timestamp on network, parse or cache-write failure.
        }
    }
}
