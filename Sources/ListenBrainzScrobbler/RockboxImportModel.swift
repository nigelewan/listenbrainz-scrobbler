import AppKit
import ScrobblerCore
import SwiftUI

@MainActor
final class RockboxImportModel: ObservableObject {
    struct Row: Identifiable {
        let entry: RockboxEntry
        var selected: Bool
        let status: String
        let selectable: Bool
        let ids: MBIDs?
        let idStatus: String

        var id: Int { entry.id }
    }

    private enum Key {
        static let path = "rockboxLogPath"
        static let timeZone = "rockboxTimeZone"
        static let library = "rockboxLibraryPath"
    }

    static let timeZoneIDs = TimeZone.knownTimeZoneIdentifiers.sorted()

    @Published var rows: [Row] = []
    @Published var path = ""
    @Published var message = ""
    @Published var failed = false
    @Published var submitting = false
    @Published var libraryPath = UserDefaults.standard.string(forKey: Key.library) ?? ""
    @Published var indexing = false
    @Published var libraryMessage = ""
    @Published var finished = false
    @Published var timeZoneID: String {
        didSet {
            UserDefaults.standard.set(timeZoneID, forKey: Key.timeZone)
            rebuild()
        }
    }

    var onClose: (() -> Void)?

    private var log: RockboxLog?
    private var imported: Set<String> = []
    private var matches: [String: LibraryMatch] = [:]
    private var cancelIndexing: StopSignal?

    init() {
        let saved = UserDefaults.standard.string(forKey: Key.timeZone)
        timeZoneID = saved.flatMap { TimeZone(identifier: $0)?.identifier } ?? TimeZone.current.identifier
    }

    var selectedCount: Int { rows.filter { $0.selected && $0.selectable }.count }
    var selectableCount: Int { rows.filter(\.selectable).count }

    // MARK: - File

    /// Loads the remembered log, asking for one when none is saved or it is not mounted.
    /// Returns false if the person cancels the file chooser.
    func prepare() -> Bool {
        reset()
        if let saved = UserDefaults.standard.string(forKey: Key.path),
            FileManager.default.fileExists(atPath: saved)
        {
            load(saved)
            refreshLibrary()
            return true
        }
        let chosen = chooseFile()
        if chosen { refreshLibrary() }
        return chosen
    }

    @discardableResult
    func chooseFile() -> Bool {
        let panel = NSOpenPanel()
        panel.title = "Choose the Rockbox scrobbler log"
        panel.message = "Select .scrobbler.log from your player. Press ⇧⌘. to show hidden files."
        panel.prompt = "Choose"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let saved = UserDefaults.standard.string(forKey: Key.path) {
            panel.directoryURL = URL(fileURLWithPath: saved).deletingLastPathComponent()
        } else {
            panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        }

        NSApplication.shared.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }

        UserDefaults.standard.set(url.path, forKey: Key.path)
        load(url.path)
        return true
    }

    private func reset() {
        rows = []
        message = ""
        failed = false
        finished = false
        log = nil
    }

    private func load(_ filePath: String) {
        reset()
        path = filePath

        do {
            let parsed = try RockboxLog.load(path: filePath)
            log = parsed
            imported = (try? Store(path: AppPaths.databasePath))?.importedKeys() ?? []
            if parsed.declaresUTC { timeZoneID = "UTC" }
            rebuild()

            if parsed.entries.isEmpty {
                message = "No scrobbles found in this file."
            } else if parsed.ignoredLines > 0 {
                message = "\(parsed.ignoredLines) unreadable lines were ignored."
            }
        } catch {
            failed = true
            message = "Cannot read this file."
        }
    }

    // MARK: - Music library

    func chooseLibrary() {
        let panel = NSOpenPanel()
        panel.title = "Choose your music library"
        panel.message = "Pick the folder holding your tagged files. IDs are matched by recording ID."
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL =
            libraryPath.isEmpty
            ? FileManager.default.urls(for: .musicDirectory, in: .userDomainMask).first
            : URL(fileURLWithPath: libraryPath)

        NSApplication.shared.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        libraryPath = url.path
        UserDefaults.standard.set(url.path, forKey: Key.library)
        refreshLibrary()
    }

    func refreshLibrary() {
        guard !libraryPath.isEmpty, !indexing else { return }

        let root = URL(fileURLWithPath: libraryPath)
        let stop = StopSignal()
        cancelIndexing = stop
        indexing = true
        libraryMessage = "Indexing library…"

        Task {
            let outcome = await Task.detached(priority: .utility) {
                [weak self] () -> (LibraryIndex.Result, [String: LibraryMatch])? in
                guard let store = try? Store(path: AppPaths.databasePath) else { return nil }
                let result = LibraryIndex.refresh(root: root, store: store, cancel: stop) { count in
                    Task { @MainActor in self?.libraryMessage = "Indexing library… \(count) files" }
                }
                return (result, store.libraryMatches())
            }.value

            indexing = false
            guard let outcome, !outcome.0.cancelled else {
                if outcome == nil { libraryMessage = "Could not index the library." }
                return
            }

            matches = outcome.1
            libraryMessage = "\(outcome.0.files) library files, \(matches.count) recordings with IDs."
            rebuild()
        }
    }

    // MARK: - Rows

    private func rebuild() {
        guard let log else { return }

        let zone = TimeZone(identifier: timeZoneID) ?? .current
        let now = Int(Date().timeIntervalSince1970)
        let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0.selected) })

        rows = log.entries.map { entry in
            var status = ""
            var selectable = true
            if imported.contains(entry.key) {
                status = "Already submitted"
                selectable = false
            } else if !entry.hasTags {
                status = "No tags"
                selectable = false
            } else if entry.listen(in: zone, now: now) == nil {
                status = "Invalid time"
                selectable = false
            } else if !entry.listened {
                status = "Skipped"
            }

            var ids: MBIDs?
            var idStatus = "No ID"
            if let recording = entry.mbid {
                if let match = matches[recording] {
                    ids = match.ids
                    idStatus = match.releaseAmbiguous ? "Library (release unclear)" : "Library"
                } else {
                    idStatus = "Log ID only"
                }
            }

            let selected = selectable && (previous[entry.id] ?? entry.listened)
            return Row(
                entry: entry, selected: selected, status: status, selectable: selectable,
                ids: ids, idStatus: idStatus)
        }
    }

    func binding(for id: Int) -> Binding<Bool> {
        Binding(
            get: { self.rows.first { $0.id == id }?.selected ?? false },
            set: { value in
                if let index = self.rows.firstIndex(where: { $0.id == id }), self.rows[index].selectable {
                    self.rows[index].selected = value
                }
            }
        )
    }

    func selectAll(_ value: Bool) {
        for index in rows.indices where rows[index].selectable {
            rows[index].selected = value
        }
    }

    // MARK: - Submit

    func submit() {
        guard !submitting, !indexing else { return }

        let zone = TimeZone(identifier: timeZoneID) ?? .current
        let now = Int(Date().timeIntervalSince1970)
        let items = rows.filter { $0.selected && $0.selectable }.compactMap { row in
            row.entry.listen(in: zone, now: now, ids: row.ids).map {
                ImportItem(key: row.entry.key, listen: $0)
            }
        }
        guard !items.isEmpty else { return }

        let token: String
        do {
            guard let saved = try Keychain.load() else {
                failed = true
                message = "No token is saved. Add one in Settings."
                return
            }
            token = saved
        } catch {
            failed = true
            message = "Cannot read the token from the Keychain."
            return
        }

        submitting = true
        failed = false
        message = "Submitting \(items.count) listens…"

        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> ImportOutcome in
                let store = try? Store(path: AppPaths.databasePath)
                return submitImport(items, transport: URLSessionTransport(token: token)) { keys in
                    try? store?.markImported(keys)
                }
            }.value

            imported.formUnion(outcome.submittedKeys)
            submitting = false
            rebuild()

            let count = outcome.submittedKeys.count
            if let error = outcome.error {
                failed = true
                message = "Submitted \(count) of \(items.count). \(error)"
            } else {
                finished = true
                message = "Submitted \(count) listens to ListenBrainz."
            }
        }
    }

    func close() {
        cancelIndexing?.set()
        onClose?()
    }
}
