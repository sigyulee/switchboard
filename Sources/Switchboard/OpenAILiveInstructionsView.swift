import SwiftUI

struct OpenAILiveInitialInstructions: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.appTypography) private var typography
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings(.liveInitialInstructions))
                .font(typography.section).accessibilityAddTraits(.isHeader)
            TextField(strings(.liveInitialPlaceholder), text: $text, axis: .vertical)
                .lineLimit(3...6)
                .accessibilityLabel(strings(.liveInitialInstructions))
            Text(strings(text.utf8.count > 4_000 ? .liveInstructionsTooLong : .liveInitialHelp))
                .font(typography.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct OpenAILiveCallInstructions: View {
    @Environment(\.appStrings) private var strings
    @Environment(\.appTypography) private var typography
    @Bindable var model: AppModel
    @State private var text = ""
    @State private var submitted: String?
    @State private var pendingID: String?
    @State private var feedback: TextKey?

    private var payload: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var connected: Bool { model.session.running && model.audio.openAILiveStatus == .live }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(strings(.liveCallInstructions)).font(typography.section).accessibilityAddTraits(.isHeader)
            Text(strings(.liveCallHelp)).font(typography.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextField(strings(.liveCallPlaceholder), text: $text, axis: .vertical)
                .lineLimit(2...4)
                .accessibilityLabel(strings(.liveCallInstructions))
            Button(strings(.liveSendInstruction)) { send() }
                .disabled(!connected || pendingID != nil || payload.isEmpty || payload.utf8.count > 400)
            if payload.utf8.count > 400 {
                Text(strings(.liveInstructionTooLong)).font(typography.caption)
            }
            if let feedback {
                AccessibleStatusLabel(
                    text: strings(feedback),
                    kind: feedback == .liveInstructionAccepted
                        ? .ready
                        : feedback == .liveInstructionPending ? .progress : .warning)
            }
        }
        .onChange(of: model.audio.openAILiveInstruction) { _, state in
            guard let id = pendingID else { return }
            switch state {
            case .accepted(id):
                if payload == submitted { text = "" }
                finish(.liveInstructionAccepted)
            case .rejected(id): finish(.liveInstructionRejected)
            case .unconfirmed(id): finish(.liveInstructionUnconfirmed)
            default: break
            }
        }
        .onChange(of: connected) { _, isConnected in
            if !isConnected && pendingID != nil { finish(.liveInstructionUnconfirmed) }
        }
    }

    private func send() {
        let id = UUID().uuidString
        let content = payload
        submitted = content
        pendingID = id
        feedback = .liveInstructionPending
        Task {
            if !(await model.sendOpenAIInstruction(content, id: id)), pendingID == id {
                finish(.liveInstructionRejected)
            }
        }
    }

    private func finish(_ result: TextKey) {
        pendingID = nil
        submitted = nil
        feedback = result
        model.accessibilityAnnouncer.announce(
            id: "audio.openai.instruction", message: strings(result), priority: .medium)
    }
}
