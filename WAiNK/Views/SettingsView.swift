import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if settings.hasKey {
                        Label("API key saved on this iPhone", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(W.green)
                        Button("Remove key", role: .destructive) { settings.clearKey() }
                    }
                    SecureField(settings.hasKey ? "Replace key (sk-ant-...)" : "Paste key (sk-ant-...)", text: $keyText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                    Button("Save key") {
                        settings.setKey(keyText)
                        keyText = ""
                        saved = settings.hasKey
                    }
                    .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Anthropic API key")
                } footer: {
                    Text("WAiNK sends each scan photo to Claude to identify the car. Create a key at console.anthropic.com → API Keys. It's stored in the iOS Keychain and only ever sent to api.anthropic.com. Each scan is billed to your Anthropic account.")
                }

                Section {
                    Picker("Model", selection: $settings.model) {
                        ForEach(ClaudeModel.allCases) { m in
                            VStack(alignment: .leading) {
                                Text(m.title)
                                Text(m.blurb).font(.caption).foregroundStyle(.secondary)
                            }
                            .tag(m)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Car recognition")
                }

                Section {
                    Toggle("GTA brand names", isOn: $settings.parodyBrands)
                } footer: {
                    Text("Shows makes as their in-game names, like Toyota → Karin and Ford → Vapid.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Key saved", isPresented: $saved) {
                Button("OK") { dismiss() }
            }
        }
        .preferredColorScheme(.dark)
    }
}
