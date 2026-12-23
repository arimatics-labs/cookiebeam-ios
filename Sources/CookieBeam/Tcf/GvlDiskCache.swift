import Foundation
/// Native SDK cache-directory storage; never the default IAB preference namespace.
final class GvlDiskCache {
    private let directory: URL
    private let file: URL
    init(directory: URL, scope: String) throws {
        guard scope.range(of: "^[A-Za-z0-9_-]{1,160}$", options: .regularExpression) != nil else { throw CocoaError(.fileWriteInvalidFileName) }
        self.directory = directory.appendingPathComponent("cookiebeam-tcf", isDirectory: true)
        file = self.directory.appendingPathComponent(scope + ".json")
    }
    func load() throws -> GvlSnapshot? {
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        guard ((attributes[.size] as? NSNumber)?.intValue ?? Int.max) <= 32 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        return try JSONDecoder().decode(GvlSnapshot.self, from: Data(contentsOf: file))
    }
    func save(_ snapshot: GvlSnapshot) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(snapshot).write(to: file, options: .atomic)
    }
}
