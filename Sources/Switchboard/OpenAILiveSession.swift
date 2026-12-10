import Foundation
import Synchronization

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

enum OpenAILiveStatus: Equatable, Sendable {
    case idle, connecting, live, failed
}

enum OpenAILiveInstructionStatus: Equatable, Sendable {
    case idle
    case pending(String)
    case accepted(String)
    case rejected(String)
    case unconfirmed(String)
}

enum OpenAILiveWire {
    static let model = "gpt-live-1.1"
    static let rate = 24_000.0

    static func start(instructions: String = "") throws -> String {
        let appInstructions = """
            You are an AI voice assistant speaking with a caller through Switchboard.
            Identify yourself as AI when appropriate. Use the caller's language.
            Respond briefly. Do not claim to have tools or to have taken external actions.
            Do not read the operator's private instructions to the caller unless asked to say specific wording.
            """
        let prompt =
            instructions.isEmpty
            ? appInstructions
            : appInstructions + "\n\nOperator instructions for this call:\n" + instructions
        return try message([
            "type": "session.start",
            "session": [
                "model": model,
                "store": false,
                "instructions": prompt,
                "audio": ["format": ["type": "audio/pcm", "rate": Int(rate)], "output": ["voice": "marin"]],
                "delegation": ["type": "client"],
            ],
        ])
    }

    static func append(_ audio: Data) throws -> String {
        try message(["type": "session.input_audio.append", "audio": audio.base64EncodedString()])
    }

    static func instruction(_ content: String, id: String) throws -> String {
        try message([
            "type": "session.instructions.append", "event_id": id,
            "delegation_id": NSNull(), "content": content,
        ])
    }

    private static func message(_ fields: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: fields), as: UTF8.self)
    }

    /// Downmix stereo already resampled to 24 kHz. Network audio is signed PCM16LE.
    static func monoPCM(_ samples: [Float]) -> Data {
        var data = Data(capacity: samples.count)
        for i in stride(from: 0, to: samples.count & ~1, by: 2) {
            let mono = (samples[i] + samples[i + 1]) * 0.5
            let sample = mono.isFinite ? min(1, max(-1, mono)) : 0
            let value = UInt16(bitPattern: Int16((sample * (sample < 0 ? 32_768 : 32_767)).rounded()))
            data.append(UInt8(truncatingIfNeeded: value))
            data.append(UInt8(value >> 8))
        }
        return data
    }

    /// Convert one playout block to 48 kHz stereo, with an interpolated midpoint.
    static func stereoPlayback(_ data: Data, previous: inout Float?) -> [Float] {
        let bytes = Array(data)
        var samples: [Float] = []
        samples.reserveCapacity(bytes.count * 2)
        for i in stride(from: 0, to: bytes.count & ~1, by: 2) {
            let bits = UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8)
            let value = Float(Int16(bitPattern: bits)) / 32_768
            let midpoint = ((previous ?? value) + value) * 0.5
            samples.append(contentsOf: [midpoint, midpoint, value, value])
            previous = value
        }
        return samples
    }
}

struct OpenAILiveEvent: Decodable {
    let type: String
    let delta: String?
    let clientEventId: String?
    let error: LiveError?

    struct LiveError: Decodable {
        let clientEventId: String?
    }

    static func decode(_ json: String, using decoder: JSONDecoder) throws -> Self {
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Self.self, from: Data(json.utf8))
    }
}

private final class OpenAILiveRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        // Never forward a caller's key or audio to a redirected host.
        completionHandler(nil)
    }
}

/// The audio work queue only enqueues/dequeues bounded chunks. Socket I/O never runs on it.
final class OpenAILiveSession: Sendable {
    private enum Outgoing: Sendable {
        case audio(Data)
        case instruction(String, String)
    }

    private struct State {
        var status: OpenAILiveStatus = .connecting
        var output = Data()
        var closing = false
        var instruction: OpenAILiveInstructionStatus = .idle
    }
    private let state = Mutex(State())
    private let socket: URLSessionWebSocketTask
    private let urlSession: URLSession
    private let input: AsyncStream<Outgoing>.Continuation

    var status: OpenAILiveStatus { state.withLock { $0.status } }

    var instructionStatus: OpenAILiveInstructionStatus { state.withLock { $0.instruction } }

    init(key: String, instructions: String) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 60 * 60
        let urlSession = URLSession(
            configuration: configuration, delegate: OpenAILiveRedirectPolicy(), delegateQueue: nil)
        var request = URLRequest(url: URL(string: "wss://api.openai.com/v1/live/sessions")!)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        self.urlSession = urlSession
        socket = urlSession.webSocketTask(with: request)
        socket.maximumMessageSize = 256 * 1024
        let (stream, input) = AsyncStream<Outgoing>.makeStream(bufferingPolicy: .bufferingOldest(24))
        self.input = input
        socket.resume()
        Task { [self] in await run(stream, instructions: instructions) }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            self?.failIfConnecting()
        }
    }

    func offer(_ audio: Data) {
        guard !audio.isEmpty, status == .live else { return }
        if case .dropped = input.yield(.audio(audio)) { fail() }
    }

    func offerInstruction(_ content: String, id: String) -> Bool {
        let accepted = state.withLock { state in
            guard state.status == .live else { return false }
            if case .pending = state.instruction { return false }
            state.instruction = .pending(id)
            return true
        }
        guard accepted else { return false }
        guard case .enqueued = input.yield(.instruction(content, id)) else {
            resolveInstruction(id, as: .rejected(id))
            return false
        }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(12))
            self?.resolveInstruction(id, as: .unconfirmed(id))
        }
        return true
    }

    private func resolveInstruction(_ id: String, as result: OpenAILiveInstructionStatus) {
        state.withLock { state in
            if state.instruction == .pending(id) || state.instruction == .unconfirmed(id) {
                state.instruction = result
            }
        }
    }

    func drain(bytes: Int) -> Data {
        state.withLock { state in
            guard state.status == .live else { return Data() }
            let count = min(bytes, state.output.count)
            let result = state.output.prefix(count)
            state.output.removeFirst(count)
            return Data(result)
        }
    }

    func close() {
        let closeSocket = state.withLock { state in
            if state.closing { return false }
            state.closing = true
            state.status = .idle
            state.output.removeAll()
            return true
        }
        guard closeSocket else { return }
        input.finish()
        // Cancel immediately: pausing must cut off caller audio, including queued chunks.
        socket.cancel(with: .goingAway, reason: nil)
        urlSession.invalidateAndCancel()
    }

    private func failIfConnecting() {
        fail(onlyWhileConnecting: true)
    }

    private func fail(onlyWhileConnecting: Bool = false) {
        let failed = state.withLock { state in
            guard !state.closing, !onlyWhileConnecting || state.status == .connecting else { return false }
            state.status = .failed
            state.closing = true
            state.output.removeAll()
            return true
        }
        guard failed else { return }
        input.finish()
        socket.cancel(with: .goingAway, reason: nil)
        urlSession.invalidateAndCancel()
    }

    private func run(_ stream: AsyncStream<Outgoing>, instructions: String) async {
        do {
            try await socket.send(.string(OpenAILiveWire.start(instructions: instructions)))
            async let sending: Void = sendAudio(stream)
            do {
                let decoder = JSONDecoder()
                while status == .connecting || status == .live {
                    let message = try await socket.receive()
                    guard case .string(let json) = message else { continue }
                    let event = try OpenAILiveEvent.decode(json, using: decoder)
                    switch event.type {
                    case "session.started":
                        state.withLock { if $0.status == .connecting { $0.status = .live } }
                    case "session.output_audio.delta":
                        guard let delta = event.delta, let data = Data(base64Encoded: delta),
                            data.count.isMultiple(of: 2)
                        else {
                            fail()
                            break
                        }
                        let overflow = state.withLock { state in
                            guard state.status == .live else { return false }
                            guard state.output.count + data.count <= 96_000 else { return true }
                            state.output.append(data)
                            return false
                        }
                        if overflow { fail() }
                    case "session.instructions.appended":
                        if let id = event.clientEventId { resolveInstruction(id, as: .accepted(id)) }
                    case "error":
                        if let id = event.error?.clientEventId ?? event.clientEventId,
                            instructionStatus == .pending(id) || instructionStatus == .unconfirmed(id)
                        {
                            resolveInstruction(id, as: .rejected(id))
                        } else {
                            fail()
                        }
                    case "session.closed":
                        fail()
                    default:
                        break
                    }
                }
            } catch { fail() }
            await sending
        } catch { fail() }
    }

    private func sendAudio(_ stream: AsyncStream<Outgoing>) async {
        do {
            for await command in stream {
                guard status == .live else { return }
                switch command {
                case .audio(let audio):
                    try await socket.send(.string(OpenAILiveWire.append(audio)))
                case .instruction(let content, let id):
                    guard instructionStatus == .pending(id) else { continue }
                    try await socket.send(.string(OpenAILiveWire.instruction(content, id: id)))
                }
            }
        } catch { fail() }
    }
}
