import SwiftUI

struct OpenAILiveSettingsView: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.appTypography) private var typography
    @Bindable var model: AppModel
    @State private var key = ""
    @State private var issue: TextKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(strings(.liveAgentSource))
                .font(typography.section)
                .accessibilityAddTraits(.isHeader)
            Picker(
                strings(.liveAgentSource),
                selection: Binding(
                    get: { model.usesOpenAILive },
                    set: { model.selectOpenAILive($0) })
            ) {
                Text(strings(.liveExternalApp)).tag(false)
                Text("OpenAI · \(OpenAILiveWire.model)").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel(strings(.liveAgentSource))
            if model.usesOpenAILive {
                Text(strings(.livePrivacy))
                    .font(typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                AccessibleStatusLabel(
                    text: strings(model.hasOpenAIKey ? .liveKeySaved : .liveKeyNeeded),
                    kind: model.hasOpenAIKey ? .ready : .warning)
                HStack {
                    SecureField(strings(.liveApiKey), text: $key)
                        .textContentType(.password)
                        .accessibilityLabel(strings(.liveApiKey))
                    Button(strings(.actionSave)) { save(key.trimmingCharacters(in: .whitespacesAndNewlines)) }
                        .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if model.hasOpenAIKey {
                        Button(strings(.liveRemoveKey), role: .destructive) { save(nil) }
                    }
                }
                if let issue {
                    Label(strings(issue), systemImage: "exclamationmark.circle")
                        .font(typography.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .disabled(model.preview || model.session.hasSession || model.starting)
        .onChange(of: model.usesOpenAILive) { _, _ in
            key = ""
            issue = nil
        }
        .onDisappear { key = "" }
    }

    private func save(_ value: String?) {
        do {
            try model.updateOpenAIKey(value)
            key = ""
            issue = nil
        } catch OpenAILiveKey.Failure.invalid {
            issue = .liveInvalidKey
        } catch {
            issue = .liveKeychainError
        }
    }
}
