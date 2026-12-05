import AppKit
import SwiftUI

@main
struct ScrobblerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.summary.alert ? "music.note.list" : "music.note")
        }
        .menuBarExtraStyle(.menu)
    }
}

struct MenuContent: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Text(model.summary.playback)
        if !model.summary.mbids.isEmpty {
            Text(model.summary.mbids)
        }
        Text(model.summary.queue)
        if let notice = model.summary.notice {
            Text(notice)
        }

        Divider()
        Button("Set Token…") { model.setToken() }
        Button("Validate Token") { model.validateStoredToken() }

        Divider()
        Button("Retry Failed Submissions") { model.retryFailed() }
        Toggle(
            "Pause Scrobbling",
            isOn: Binding(get: { model.paused }, set: { model.setPaused($0) })
        )
        Toggle(
            "Launch at Login",
            isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })
        )

        Divider()
        Button("Quit") { NSApplication.shared.terminate(nil) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)
        installEditMenu()
        AppModel.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppModel.shared.stop()
    }

    /// Agent apps have no menu bar, so paste only works in dialogs if the shortcuts exist.
    private func installEditMenu() {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(
            withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let item = NSMenuItem()
        item.submenu = edit
        let main = NSMenu()
        main.addItem(item)
        NSApplication.shared.mainMenu = main
    }
}
