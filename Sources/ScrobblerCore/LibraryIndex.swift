import Foundation

/// Indexes MusicBrainz tags in a music folder, so other sources can look up a track by recording ID.
/// Results are cached in the database and refreshed only for files whose size or date changed.
public enum LibraryIndex {
    static let extensions: Set<String> = ["m4a", "mp4"]

    public struct Result: Equatable {
        public var files = 0
        /// Files whose tags were read this time, as opposed to taken from the cache.
        public var read = 0
        public var cancelled = false
    }

    public static func refresh(
        root: URL, store: Store, cancel: StopSignal, progress: (Int) -> Void
    ) -> Result {
        var result = Result()
        // Resolve links so cached paths match what the enumerator returns (for example /var versus /private/var).
        let base = root.resolvingSymlinksInPath()
        let keys: [URLResourceKey] = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard
            let walker = FileManager.default.enumerator(
                at: base, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return result }

        let cached = store.libraryFingerprints()
        var seen = Set<String>()
        var pending: [LibraryRow] = []

        for case let url as URL in walker {
            if cancel.isSet {
                result.cancelled = true
                break
            }
            guard extensions.contains(url.pathExtension.lowercased()),
                let values = try? url.resourceValues(forKeys: Set(keys)),
                values.isRegularFile == true
            else { continue }

            let path = url.path
            let mtime = values.contentModificationDate?.timeIntervalSince1970 ?? 0
            let size = values.fileSize ?? 0
            seen.insert(path)
            result.files += 1

            if cached[path] != LibraryFingerprint(mtime: mtime, size: size) {
                pending.append(
                    LibraryRow(path: path, mtime: mtime, size: size, mbids: MP4Tags.read(path: path)))
                result.read += 1
            }
            if pending.count >= 200 {
                try? store.upsertLibrary(pending)
                pending.removeAll()
            }
            if result.files % 50 == 0 { progress(result.files) }
        }
        if !pending.isEmpty { try? store.upsertLibrary(pending) }

        if !result.cancelled {
            let prefix = base.path.hasSuffix("/") ? base.path : base.path + "/"
            let gone = cached.keys.filter { $0.hasPrefix(prefix) && !seen.contains($0) }
            if !gone.isEmpty { try? store.removeLibrary(Array(gone)) }
        }
        progress(result.files)
        return result
    }
}
