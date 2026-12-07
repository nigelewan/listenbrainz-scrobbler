import Foundation

enum AppPaths {
    static var stateDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("listenbrainz-scrobbler", isDirectory: true)
    }

    static var databasePath: String {
        stateDirectory.appendingPathComponent("state.sqlite3").path
    }
}
