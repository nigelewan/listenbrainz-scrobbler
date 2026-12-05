import ScrobblerCore
import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var model: AppModel

    @State private var token = ""
    @State private var field = ExclusionField.artist
    @State private var value = ""

    private var trimmedToken: String { token.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedValue: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section("General") {
                Toggle(
                    "Launch at login",
                    isOn: Binding(
                        get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })
                )
            }

            Section("ListenBrainz account") {
                SecureField("User token", text: $token)
                HStack {
                    Button("Validate and Save") {
                        model.saveToken(trimmedToken) { token = "" }
                    }
                    .disabled(trimmedToken.isEmpty || model.tokenBusy)

                    Button("Check Saved Token") { model.checkStoredToken() }
                        .disabled(model.tokenBusy)
                }
                if !model.tokenMessage.isEmpty {
                    Text(model.tokenMessage)
                        .font(.callout)
                        .foregroundColor(model.tokenFailed ? .red : .secondary)
                }
            }

            Section("Scrobbling") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Scrobble tracks after")
                        Spacer()
                        Text("\(settings.thresholdPercent)%")
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(settings.thresholdPercent) },
                            set: { settings.thresholdPercent = Int(($0 / 10).rounded()) * 10 }
                        ),
                        in: 20...90, step: 10)
                    Text("Of the track, or 4 minutes, whichever comes first.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Picker("Minimum track length", selection: $settings.minimumSeconds) {
                    ForEach(AppSettings.minimumChoices, id: \.seconds) { choice in
                        Text(choice.label).tag(choice.seconds)
                    }
                }

                Toggle("Include AirPlay speaker names", isOn: $settings.includeAirPlay)
                Text("Listens on ListenBrainz are public by default, and so are speaker names.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Exclusions") {
                if settings.exclusions.isEmpty {
                    Text("Nothing is excluded.").foregroundColor(.secondary)
                }
                ForEach(settings.exclusions) { rule in
                    HStack {
                        Text(rule.field.label).foregroundColor(.secondary)
                        Text(rule.value)
                        Spacer()
                        Button {
                            settings.exclusions.removeAll { $0.id == rule.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Remove this exclusion")
                    }
                }

                HStack {
                    Picker("Field", selection: $field) {
                        ForEach(ExclusionField.allCases) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .frame(width: 90)

                    TextField("Exact match, ignoring case", text: $value)
                        .onSubmit(addExclusion)
                    Button("Add", action: addExclusion)
                        .disabled(trimmedValue.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 640)
    }

    private func addExclusion() {
        guard !trimmedValue.isEmpty else { return }
        settings.exclusions.append(Exclusion(field: field, value: trimmedValue))
        value = ""
    }
}
