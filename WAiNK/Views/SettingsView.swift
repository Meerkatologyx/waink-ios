import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var keyText = ""
    @State private var geminiText = ""
    @State private var saved = false

    /// A switch for one method that can't turn off the last one that's on.
    private func method(_ path: ReferenceWritableKeyPath<AppSettings, Bool>) -> Binding<Bool> {
        Binding(
            get: { settings[keyPath: path] },
            set: { on in
                if !on && settings.enabledCount <= 1 { return }
                settings[keyPath: path] = on
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    MethodToggle(title: "Photo model", detail: "Offline · free · best for cars up to 2020",
                                 isOn: method(\.usePhotoModel))
                    MethodToggle(title: "Name matcher", detail: "Offline · free · knows 1,200+ US models up to 2026",
                                 isOn: method(\.useNameMatcher))
                    MethodToggle(title: "Gemini", detail: settings.hasGeminiKey ? "Online · free key · daily limit" : "Online · needs a free key (below)",
                                 isOn: method(\.useGemini))
                    MethodToggle(title: "Claude", detail: settings.hasKey ? "Online · paid key" : "Online · needs a paid key (below)",
                                 isOn: method(\.useClaude))
                } header: {
                    Text("Recognition methods")
                } footer: {
                    Text(summary)
                }

                if settings.anyOffline && settings.anyOnline {
                    Section {
                        Toggle("Only go online when unsure", isOn: $settings.onlineOnlyWhenUnsure)
                    } footer: {
                        Text(settings.onlineOnlyWhenUnsure
                             ? "The phone answers first; \(onlineNames) only get the photo when it isn't confident. Fastest, and saves your free Gemini limit."
                             : "Every scan also goes to \(onlineNames), and their answer wins. Slower, most accurate.")
                    }
                }

                if settings.useGemini { geminiKeySection }

                if settings.useClaude {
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
                    Toggle("Show year", isOn: $settings.showYear)
                } footer: {
                    Text("Off: cards show just the model, and Gemini doesn't spend time guessing the year.")
                }

                Section {
                    Text("Photo model: \"vehicle-classifier\" by Jordo23 (MIT), trained on VMMRdb. Name matcher: SigLIP by Google (Apache-2.0) with the US model list from us-car-models-data by abhionlyone (CC BY 4.0). Car badges: car-logos-dataset by filippofilip95.")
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

    private var onlineNames: String {
        [settings.useGemini ? "Gemini" : nil, settings.useClaude ? "Claude" : nil]
            .compactMap { $0 }.joined(separator: " and ")
    }

    private var summary: String {
        var parts: [String] = []
        switch (settings.usePhotoModel, settings.useNameMatcher) {
        case (true, true): parts.append("Both offline models vote together on your iPhone.")
        case (true, false): parts.append("The photo model runs on your iPhone.")
        case (false, true): parts.append("The name matcher runs on your iPhone.")
        default: break
        }
        if settings.useGemini && settings.useClaude {
            parts.append("Gemini is asked first; Claude takes over if Gemini fails.")
        }
        if settings.missingKey {
            parts.append("Add a key below for the online method you switched on.")
        }
        parts.append("At least one method stays on.")
        return parts.joined(separator: " ")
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
            Text("Get one free at aistudio.google.com/apikey. No card needed; skip any billing setup. Stored in the iOS Keychain and only sent to Google.")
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
            Text("Create one at console.anthropic.com → API Keys (pay as you go). Stored in the iOS Keychain and only sent to api.anthropic.com.")
        }
    }
}

/// One recognition method: name, one-line description, switch.
private struct MethodToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
