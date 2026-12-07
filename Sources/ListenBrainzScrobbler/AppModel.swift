import AppKit
import ScrobblerCore
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    let settings = AppSettings()

    @Published var summary = Summary()
    @Published var paused = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var tokenMessage = ""
    @Published var tokenFailed = false
    @Published var tokenBusy = false

    private var engine: Engine?
    private let settingsWindow = SettingsWindow()
    private let rockboxWindow = RockboxImportWindow()

    func start() {
        let engine = Engine { [weak self] summary in
            self?.summary = summary
        }
        self.engine = engine

        settings.onChange = { [weak self] in
            guard let self else { return }
            self.engine?.setPolicy(self.settings.policy)
        }

        do {
            try engine.start(token: try Keychain.load(), policy: settings.policy)
        } catch {
            alert("Cannot start", message(error))
            NSApplication.shared.terminate(nil)
        }
    }

    func stop() {
        engine?.shutdown()
    }

    // MARK: - Actions

    func showSettings() {
        settingsWindow.show(settings: settings, model: self)
    }

    func showRockboxImport() {
        rockboxWindow.show()
    }

    func setPaused(_ value: Bool) {
        paused = value
        engine?.setPaused(value)
    }

    func setLaunchAtLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            alert("Launch at login failed", message(error))
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func retryFailed() {
        do {
            try engine?.retryFailed()
        } catch {
            alert("Retry failed", message(error))
        }
    }

    // MARK: - Token

    func refreshTokenStatus() {
        do {
            tokenMessage =
                try Keychain.load() == nil
                ? "No token is saved." : "A token is saved in the Keychain."
            tokenFailed = false
        } catch {
            tokenMessage = message(error)
            tokenFailed = true
        }
    }

    func saveToken(_ raw: String, onSuccess: @escaping () -> Void) {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !tokenBusy else { return }

        tokenBusy = true
        tokenFailed = false
        tokenMessage = "Validating…"
        Task {
            defer { tokenBusy = false }
            do {
                let name = try await Task.detached { try validateToken(token) }.value
                try Keychain.save(token)
                engine?.replaceToken(token)
                tokenMessage = "Saved. Signed in as \(name)."
                onSuccess()
            } catch {
                tokenFailed = true
                tokenMessage = "Token not saved: \(message(error))"
            }
        }
    }

    func checkStoredToken() {
        guard !tokenBusy else { return }

        tokenBusy = true
        tokenFailed = false
        tokenMessage = "Checking…"
        Task {
            defer { tokenBusy = false }
            do {
                guard let token = try Keychain.load() else {
                    throw ScrobblerError("No token is saved")
                }
                let name = try await Task.detached { try validateToken(token) }.value
                tokenMessage = "Valid. Signed in as \(name)."
            } catch {
                tokenFailed = true
                tokenMessage = "Check failed: \(message(error))"
            }
        }
    }

    // MARK: - Dialogs

    private func message(_ error: Error) -> String {
        // Other errors may carry sensitive context.
        (error as? ScrobblerError)?.message ?? "Unexpected error"
    }

    private func alert(_ title: String, _ text: String) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let dialog = NSAlert()
        dialog.messageText = title
        dialog.informativeText = text
        dialog.runModal()
    }
}
