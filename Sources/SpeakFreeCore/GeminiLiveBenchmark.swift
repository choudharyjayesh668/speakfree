import Foundation

/// A single recorded utterance replayed at microphone speed for model comparisons.
/// The dictation workflow does not call this benchmark.
public enum GeminiLiveBenchmark {
    public enum Model: String, CaseIterable, Sendable {
        case transcribe35 = "gemini-3.5-transcribe-live"
        case transcribeLive1 = "gemini-transcribe-live-1"
    }

    public struct Result: Sendable {
        public let text: String
        public let finalizationLatency: Duration
    }

    public enum BenchmarkError: LocalizedError, Equatable {
        case missingKey, invalidAudio, timedOut, noSpeech, invalidResponse, closed, service(Int)

        public var errorDescription: String? {
            switch self {
            case .missingKey: "Save a Gemini API key before running a live benchmark."
            case .invalidAudio: "The live benchmark requires up to five minutes of signed 16-bit mono PCM at 16 kHz."
            case .timedOut: "Gemini Live did not finalize the benchmark before the deadline."
            case .noSpeech: "Gemini Live returned no transcribed speech."
            case .invalidResponse: "Gemini Live returned an unexpected benchmark response."
            case .closed: "The Gemini Live connection closed before the benchmark finished."
            case .service(let code): "Gemini Live rejected the benchmark (code \(code)). Check the model and quota in AI Studio."
            }
        }
    }

    public static func transcribe(pcm16k: Data, apiKey: String, model: Model = .transcribe35) async throws -> Result {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.count <= 2048, key.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw BenchmarkError.missingKey
        }
        let bytesPerSecond = 32_000
        guard !pcm16k.isEmpty, pcm16k.count.isMultiple(of: 2), pcm16k.count <= bytesPerSecond * 300 else {
            throw BenchmarkError.invalidAudio
        }
        try Task.checkCancellation()
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: config, delegate: DenyLiveRedirects(), delegateQueue: nil)
        let socket = session.webSocketTask(with: request(apiKey: key))
        socket.maximumMessageSize = 1_048_576

        defer {
            socket.cancel(with: .normalClosure, reason: nil)
            session.invalidateAndCancel()
        }
        socket.resume()
        return try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: Result.self) { group in
                group.addTask {
                    try await perform(socket: socket, audio: pcm16k, model: model)
                }
                group.addTask {
                    let clipSeconds = (pcm16k.count + bytesPerSecond - 1) / bytesPerSecond
                    try await Task.sleep(for: .seconds(clipSeconds + 30))
                    throw BenchmarkError.timedOut
                }
                defer {
                    group.cancelAll()
                    socket.cancel(with: .goingAway, reason: nil)
                }
                guard let transcript = try await group.next() else { throw BenchmarkError.invalidResponse }
                try Task.checkCancellation()
                return transcript
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }

    static func request(apiKey: String) -> URLRequest {
        // The native Google Python SDK uses the API key header for this handshake.
        let url = URL(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        return request
    }

    static func setupPayload(model: Model) -> [String: Any] {
        [
            "setup": [
                "model": "models/\(model.rawValue)",
                "generationConfig": ["responseModalities": ["TEXT"]],
                "inputAudioTranscription": ["mode": "VERBATIM", "languageCodes": [String]()],
                "realtimeInputConfig": ["automaticActivityDetection": ["disabled": true]]
            ] as [String: Any]
        ]
    }

    private static func perform(socket: URLSessionWebSocketTask, audio: Data, model: Model) async throws -> Result {
        try await send(setupPayload(model: model), to: socket)
        while true {
            if try await receive(from: socket).setupComplete { break }
        }
        try await send(["realtimeInput": ["activityStart": [String: String]()]], to: socket)

        let clock = ContinuousClock()
        var deadline = clock.now
        let chunkSize = 3_200
        for start in stride(from: 0, to: audio.count, by: chunkSize) {
            let end = min(start + chunkSize, audio.count)
            try await send(
                ["realtimeInput": ["audio": [
                    "data": Data(audio[(audio.startIndex + start)..<(audio.startIndex + end)]).base64EncodedString(),
                    "mimeType": "audio/pcm;rate=16000"
                ]]],
                to: socket
            )
            deadline += .microseconds((end - start) * 1_000_000 / 32_000)
            try await clock.sleep(until: deadline)
        }
        let released = clock.now
        try await send(["realtimeInput": ["activityEnd": [String: String]()]], to: socket)

        // Manual VAD brackets one speaking turn. Its inputTranscription is final.
        // This ASR endpoint does not require the generative-model turnComplete signal.
        while true {
            if let text = try await receive(from: socket).finalTranscript {
                guard !text.isEmpty else { throw BenchmarkError.noSpeech }
                return Result(text: text, finalizationLatency: released.duration(to: clock.now))
            }
        }
    }

    private static func send(_ payload: [String: Any], to socket: URLSessionWebSocketTask) async throws {
        let json = try JSONSerialization.data(withJSONObject: payload)
        do {
            try await socket.send(.string(String(decoding: json, as: UTF8.self)))
        } catch {
            try Task.checkCancellation()
            throw connectionError(socket)
        }
    }

    private static func receive(from socket: URLSessionWebSocketTask) async throws -> Event {
        let frame: URLSessionWebSocketTask.Message
        do {
            frame = try await socket.receive()
        } catch {
            try Task.checkCancellation()
            throw connectionError(socket)
        }
        switch frame {
        case .data(let data): return try decodeEvent(data)
        case .string(let text): return try decodeEvent(Data(text.utf8))
        @unknown default: throw BenchmarkError.invalidResponse
        }
    }

    private static func connectionError(_ socket: URLSessionWebSocketTask) -> BenchmarkError {
        if let response = socket.response as? HTTPURLResponse, response.statusCode >= 400 {
            return .service(response.statusCode)
        }
        return .closed
    }

    struct Event: Equatable {
        let setupComplete: Bool
        let finalTranscript: String?
    }

    static func decodeEvent(_ data: Data) throws -> Event {
        struct Envelope: Decodable {
            struct Empty: Decodable {}
            struct ServiceError: Decodable { let code: Int }
            struct Content: Decodable {
                struct InputTranscription: Decodable { let text: String? }
                let inputTranscription: InputTranscription?
                let interrupted: Bool?
            }
            let setupComplete: Empty?
            let serverContent: Content?
            let goAway: Empty?
            let error: ServiceError?
        }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw BenchmarkError.invalidResponse
        }
        if let error = envelope.error { throw BenchmarkError.service(error.code) }
        if envelope.goAway != nil || envelope.serverContent?.interrupted == true { throw BenchmarkError.closed }
        let final = envelope.serverContent?.inputTranscription.map {
            ($0.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return Event(setupComplete: envelope.setupComplete != nil, finalTranscript: final)
    }
}

private final class DenyLiveRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
