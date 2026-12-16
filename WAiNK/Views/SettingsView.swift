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
                    Picker("Recognition", selection: $settings.useClaude) {
                        Text("On-device (free)").tag(false)
                        Text("Claude API").tag(true)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Car recognition")
                } footer: {
                    if settings.useClaude {
                        Text("Sends each scan photo to Claude. More accurate, knows cars of any year, but needs a paid Anthropic API key (Claude Pro doesn't include API use).")
                    } else {
                        Text("Free and offline. A neural network on your iPhone, trained on 8,949 make/model/year combinations from 1913 to 2020. Newer cars may come up as their closest older model.")
                    }
                }

                if settings.useClaude {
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
                        Text("Create one at console.anthropic.com → API Keys. Stored in the iOS Keychain and only sent to api.anthropic.com.")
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
                        Text("Claude model")
                    }
                }

                Section {
                    Toggle("GTA brand names", isOn: $settings.parodyBrands)
                } footer: {
                    Text("Shows makes as their in-game names, like Toyota → Karin and Ford → Vapid.")
                }

                Section {
                    Text("On-device car model: \"vehicle-classifier\" by Jordo23 (MIT licence), trained on the VMMRdb dataset. Car badges: car-logos-dataset by filippofilip95.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("Credits")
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
