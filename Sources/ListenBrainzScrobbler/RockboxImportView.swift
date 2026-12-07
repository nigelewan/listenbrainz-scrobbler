import ScrobblerCore
import SwiftUI

struct RockboxImportView: View {
    @ObservedObject var model: RockboxImportModel

    private static let played: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        // Rockbox logs local clock time, so show the logged wall-clock time unchanged.
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.path)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundColor(.secondary)
                Spacer()
                Button("Choose File…") { model.chooseFile() }
                    .disabled(model.submitting)
            }

            HStack {
                Picker("Player clock timezone", selection: $model.timeZoneID) {
                    ForEach(RockboxImportModel.timeZoneIDs, id: \.self) { Text($0).tag($0) }
                }
                .frame(maxWidth: 380)
                .disabled(model.submitting)
                Spacer()
                Button("Select All") { model.selectAll(true) }.disabled(model.submitting)
                Button("Select None") { model.selectAll(false) }.disabled(model.submitting)
            }
            Text("Rockbox records the player's local time, not UTC. Choose the timezone the player's clock was set to.")
                .font(.caption)
                .foregroundColor(.secondary)

            Table(model.rows) {
                TableColumn("") { row in
                    Toggle("", isOn: model.binding(for: row.id))
                        .labelsHidden()
                        .disabled(!row.selectable || model.submitting)
                }
                .width(24)
                TableColumn("Played") { row in
                    Text(Self.played.string(from: Date(timeIntervalSince1970: TimeInterval(row.entry.timestamp))))
                }
                .width(min: 120, ideal: 140)
                TableColumn("Artist") { row in Text(row.entry.artist) }
                TableColumn("Title") { row in Text(row.entry.title) }
                TableColumn("Album") { row in Text(row.entry.album) }
                TableColumn("Status") { row in
                    Text(row.status).foregroundColor(.secondary)
                }
                .width(min: 90, ideal: 110)
            }

            if !model.message.isEmpty {
                Text(model.message)
                    .font(.callout)
                    .foregroundColor(model.failed ? .red : .secondary)
            }

            HStack {
                Text("\(model.selectedCount) of \(model.selectableCount) selected")
                    .foregroundColor(.secondary)
                Spacer()
                Button(model.finished ? "Close" : "Cancel") { model.close() }
                    .keyboardShortcut(.cancelAction)
                Button("Submit") { model.submit() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.submitting || model.finished || model.selectedCount == 0)
            }
        }
        .padding()
        .frame(minWidth: 800, minHeight: 520)
    }
}

/// Owns the review window; each opening rereads the remembered log.
@MainActor
final class RockboxImportWindow {
    private var window: NSWindow?

    func show() {
        window?.close()

        let model = RockboxImportModel()
        guard model.prepare() else { return }

        let controller = NSHostingController(rootView: RockboxImportView(model: model))
        let created = NSWindow(contentViewController: controller)
        created.title = "Submit Rockbox Scrobbles"
        created.styleMask = [.titled, .closable, .resizable]
        created.isReleasedWhenClosed = false
        created.setContentSize(NSSize(width: 860, height: 560))
        created.center()
        model.onClose = { [weak created] in created?.close() }
        window = created

        NSApplication.shared.activate(ignoringOtherApps: true)
        created.makeKeyAndOrderFront(nil)
    }
}
