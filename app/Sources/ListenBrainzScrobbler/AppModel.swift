import AppKit
import ScrobblerCore
import ServiceManagement

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var summary = Summary()
    @Published var paused = false
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var engine: Engine?

    func start() {
        let engine = Engine { [weak self] summary in
            self?.summary = summary
        }
        self.engine = engine

        do {
            try engine.start(token: try Keychain.load())
        } catch {
            show("Cannot start", message(error))
            NSApplication.shared.terminate(nil)
        }
    }

    func stop() {
        engine?.shutdown()
    }

    // MARK: - Actions

    func setPaused(_ value: Bool) {
        paused = value
        engine?.setPaused(value)
    }

    func setLaunchAtLogin(_ value: Bool) {
        do {
            if value { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            show("Launch at login failed", message(error))
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setToken() {
        guard let raw = promptForToken() else { return }
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else {
            show("Token not saved", "No token was entered.")
            return
        }

        Task {
            do {
                let name = try await Task.detached { try validateToken(token) }.value
                try Keychain.save(token)
                engine?.replaceToken(token)
                show("Token saved", "Validated for \(name).")
            } catch {
                show("Token not saved", message(error))
            }
        }
    }

    func validateStoredToken() {
        Task {
            do {
                guard let token = try Keychain.load() else {
                    throw ScrobblerError("No token is saved")
                }
                let name = try await Task.detached { try validateToken(token) }.value
                show("Token is valid", "Signed in as \(name).")
            } catch {
                show("Token check failed", message(error))
            }
        }
    }

    func retryFailed() {
        do {
            try engine?.retryFailed()
        } catch {
            show("Retry failed", message(error))
        }
    }

    // MARK: - Dialogs

    private func message(_ error: Error) -> String {
        // Other errors may carry sensitive context.
        (error as? ScrobblerError)?.message ?? "Unexpected error"
    }

    private func show(_ title: String, _ text: String) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private func promptForToken() -> String? {
        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Set ListenBrainz Token"
        alert.informativeText = "Paste your user token. It is validated, then saved to the Keychain."
        alert.addButton(withTitle: "Validate and Save")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return field.stringValue
    }
}
