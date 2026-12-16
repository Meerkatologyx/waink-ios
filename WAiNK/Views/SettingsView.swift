import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var geminiText = ""
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Recognition", selection: $settings.recognition) {
                        ForEach(Recognition.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Car recognition")
                } footer: {
                    switch settings.recognition {
                    case .onDevice:
                        Text("Free and offline. Two models on your iPhone: one trained on 8,949 make/model/year photos (1913–2020), and an image-text model matched against 1,200+ US car models from 1992 up to this year's cars.")
                    case .gemini:
                        Text("Sends each scan photo to Google Gemini. Very accurate for any year, free with a Google AI Studio key (there's a daily limit).")
                    case .claude:
                        Text("Sends each scan photo to Claude. Very accurate for any year, but needs a paid Anthropic API key (Claude Pro doesn't include API use).")
                    }
                }

                if settings.recognition == .onDevice {
                    Section {
                        Toggle("Ask Gemini when unsure", isOn: $settings.geminiBackup)
                            .disabled(!settings.hasGeminiKey)
                    } footer: {
                        Text(settings.hasGeminiKey
                             ? "When the phone isn't confident about a car, the photo is sent to Gemini for a second opinion."
                             : "Add a free Gemini key below to use Gemini as a backup.")
                    }
                }

                if settings.recognition != .claude {
                    geminiKeySection
                }

                if settings.recognition == .claude {
                    claudeKeySection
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
                    Text("Car models: \"vehicle-classifier\" by Jordo23 (MIT), trained on VMMRdb; SigLIP by Google (Apache-2.0); US model list from us-car-models-data by abhionlyone (CC BY 4.0). Car badges: car-logos-dataset by filippofilip95.")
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

    private var geminiKeySection: some View {
        Section {
            if settings.hasGeminiKey {
                Label("Gemini key saved on this iPhone", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(W.green)
                Button("Remove key", role: .destructive) { settings.clearGeminiKey() }
            }
            SecureField(settings.hasGeminiKey ? "Replace key (AIza...)" : "Paste key (AIza...)", text: $geminiText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.body, design: .monospaced))
            Button("Save key") {
                settings.setGeminiKey(geminiText)
                geminiText = ""
                saved = settings.hasGeminiKey
            }
            .disabled(geminiText.trimmingCharacters(in: .whitespaces).isEmpty)
        } header: {
            Text("Gemini API key (free)")
        } footer: {
            Text("Get one free at aistudio.google.com → Get API key. No card needed. Stored in the iOS Keychain and only sent to Google.")
        }
    }

    private var claudeKeySection: some View {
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
    }
}
