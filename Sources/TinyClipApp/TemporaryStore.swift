import Foundation

/// The app's own folder for copies that only need to live long enough to be sent.
struct TemporaryStore {
    var folder = URL.applicationSupportDirectory.appending(path: "TinyClip/Temporary", directoryHint: .isDirectory)

    func create() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func contains(_ url: URL) -> Bool {
        url.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path
    }

    /// Deletes copies older than `lifetime`. Later is fine: an earlier delete could break a paste.
    func deleteExpired(after lifetime: Lifetime, now: Date = Date()) {
        // The age starts when a finished file arrives here. Its creation date is when encoding began.
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        for file in files {
            guard let values = try? file.resourceValues(forKeys: keys),
                  let arrived = values.addedToDirectoryDate ?? values.creationDate,
                  now.timeIntervalSince(arrived) > lifetime.seconds else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}
