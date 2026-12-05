import AppKit
import SwiftUI

/// A plain window rather than a SwiftUI Settings scene, which is unreliable for menu bar-only apps.
@MainActor
final class SettingsWindow {
    private var window: NSWindow?

    func show(settings: AppSettings, model: AppModel) {
        if window == nil {
            let controller = NSHostingController(
                rootView: SettingsView(settings: settings, model: model))
            let created = NSWindow(contentViewController: controller)
            created.title = "ListenBrainz Scrobbler Settings"
            created.styleMask = [.titled, .closable]
            created.isReleasedWhenClosed = false
            created.center()
            window = created
        }

        model.refreshTokenStatus()
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
