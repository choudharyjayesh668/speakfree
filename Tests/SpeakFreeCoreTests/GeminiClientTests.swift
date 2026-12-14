import Foundation
import Testing
@testable import SpeakFreeCore

struct GeminiClientTests {
    private static let wave = Data([82, 73, 70, 70])

    @Test func flashSendsOneAudioRequestWithRomanizedDictationInstruction() async throws {
        let stub = Fixture(.http(200, #"""
            {
              "candidates": [{
                "finishReason": "STOP",
                "content": {"parts": [
                  {"text": "Internal reasoning", "thought": true},
                  {"text": "Bhai, maine GitHub par pull request banaya hai."}
                ]}
              }],
              "usageMetadata": {"promptTokenCount": 188, "candidatesTokenCount": 13, "totalTokenCount": 201}
            }
            """#))
        let transcript = try await transcribe(stub, mode: .romanized, languageHint: "en-IN",
                                              vocabulary: ["GitHub", "Spring Boot"])

        #expect(transcript.text == "Bhai, maine GitHub par pull request banaya hai.")
        #expect(transcript.usage == GeminiUsage(inputTokens: 188, outputTokens: 13, totalTokens: 201))
        let request = try #require(stub.route.requests.only)
        #expect(request.url?.absoluteString == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == stub.key)
        let json = try requestJSON(request)
        let instruction = try #require(json["systemInstruction"] as? [String: Any])
        let text = try #require((instruction["parts"] as? [[String: String]])?.first?["text"])
        #expect(text.contains("write Hindi words using the Latin alphabet"))
        #expect(text.contains("Do not translate"))
        #expect(text.contains("Do not answer questions spoken"))
        #expect(!text.contains(" + "))
        #expect(!text.contains("Spring Boot"))
        let contents = try #require(json["contents"] as? [[String: Any]])
        let parts = try #require(contents.only?["parts"] as? [[String: Any]])
        let encodedHints = try #require(parts.first?["text"] as? String)
        let hints = try #require(JSONSerialization.jsonObject(with: Data(encodedHints.utf8)) as? [String: Any])
        #expect(hints["languageHint"] as? String == "en-IN")
        #expect(hints["vocabulary"] as? [String] == ["GitHub", "Spring Boot"])
        let media = try #require(parts.last?["inlineData"] as? [String: String])
        #expect(media["mimeType"] == "audio/wav")
        #expect(media["data"] == Self.wave.base64EncodedString())
        #expect(json["tools"] == nil)
    }

    @Test func translationIsExplicitAndKeepsTheSelectedFlashModel() async throws {
        let stub = Fixture(.http(200, Self.answer))
        _ = try await transcribe(stub, model: .flash, mode: .translation, translationLanguage: "French")
        let request = try #require(stub.route.requests.only)
        #expect(request.url?.path.hasSuffix("/gemini-3.6-flash:generateContent") == true)
        let json = try requestJSON(request)
        let instruction = try #require(json["systemInstruction"] as? [String: Any])
        let text = try #require((instruction["parts"] as? [[String: String]])?.first?["text"])
        #expect(text.contains("Translate the dictated speech into French"))
    }

    @Test(arguments: [GeminiModel.transcribe, .transcribeOne])
    func dedicatedModelsUseStatelessVerbatimInteractions(_ model: GeminiModel) async throws {
        let stub = Fixture(.http(200, #"""
            {
              "status": "completed",
              "steps": [
                {"type": "user_input", "content": [{"type": "text", "text": "Not the transcript"}]},
                {"type": "model_output", "content": [{"type": "text", "text": "कैसा है तू?"}]}
              ],
              "usage": {"total_input_tokens": 55, "total_output_tokens": 9, "total_tokens": 64}
            }
            """#))
        let result = try await transcribe(stub, model: model, mode: .raw, vocabulary: ["npm"])
        #expect(result.text == "कैसा है तू?")
        #expect(result.usage?.inputTokens == 55)
        let request = try #require(stub.route.requests.only)
        #expect(request.url?.path == "/v1beta/interactions")
        let json = try requestJSON(request)
        #expect(json["model"] as? String == model.rawValue)
        #expect(json["store"] as? Bool == false)
        let audio = try #require((json["input"] as? [[String: String]])?.only)
        #expect(audio == ["type": "audio", "data": Self.wave.base64EncodedString(), "mime_type": "audio/wav"])
        let config = try #require(json["generation_config"] as? [String: Any])
        let transcription = try #require(config["transcription_config"] as? [String: Any])
        #expect(transcription["mode"] as? String == "verbatim")
        #expect(transcription["language_codes"] as? [String] == [])
        #expect(transcription["custom_vocabulary"] as? [String] == ["npm"])
    }

    @Test func dedicatedModelNeverSilentlySwitchesForRomanizedMode() async {
        let stub = Fixture(.http(200, Self.answer))
        await #expect(throws: GeminiError.unsupportedMode) {
            try await transcribe(stub, model: .transcribe, mode: .romanized)
        }
        #expect(stub.route.requests.isEmpty)
    }

    @Test func connectionTestUsesMetadataOnly() async throws {
        let stub = Fixture(.http(200, #"{"name":"models/gemini-3.5-transcribe"}"#))
        try await stub.client.testConnection(key: stub.key, model: .transcribe)
        let request = try #require(stub.route.requests.only)
        #expect(request.httpMethod == "GET")
        #expect(request.url?.path == "/v1beta/models/gemini-3.5-transcribe")
        #expect(request.url?.query == nil)
        #expect(request.httpBody == nil)
        #expect(request.httpBodyStream == nil)
    }

    @Test func mapsRejectedKeysLimitsAndProviderFailuresWithoutLeakingRawErrors() async {
        let invalid = Fixture(.http(400, """
            {"error":{"message":"credential detail must not appear","details":[{"reason":"API_KEY_INVALID"}]}}
            """))
        await #expect(throws: GeminiError.invalidKey) { try await transcribe(invalid) }
        #expect(!GeminiError.invalidKey.localizedDescription.contains("credential detail"))

        let limited = Fixture(.http(429, "{}", headers: ["Retry-After": "15"]))
        await #expect(throws: GeminiError.rateLimited(retryAfter: 15)) { try await transcribe(limited) }
        let exhausted = Fixture(.http(429, #"""
            {"error":{"details":[{"violations":[{"quotaId":"GenerateRequestsPerDayPerProjectPerModel"}]}]}}
            """#))
        await #expect(throws: GeminiError.quotaExhausted) { try await transcribe(exhausted) }
        let unavailable = Fixture(.http(503, "{}"))
        await #expect(throws: GeminiError.serviceUnavailable) { try await transcribe(unavailable) }
        #expect(unavailable.route.requests.count == 1)
    }

    @Test func rejectsUnsafeOrIncompleteResponsesAndRecognizesEmptySpeech() async {
        let malformed = Fixture(.http(200, "an unexpected response"))
        await #expect(throws: GeminiError.unexpectedResponse) { try await transcribe(malformed) }
        let filtered = Fixture(.http(200, #"{"promptFeedback":{"blockReason":"SAFETY"}}"#))
        await #expect(throws: GeminiError.filtered) { try await transcribe(filtered) }
        let truncated = Fixture(.http(200, #"""
            {"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"partial result"}]}}]}
            """#))
        await #expect(throws: GeminiError.incomplete) { try await transcribe(truncated) }
        let empty = Fixture(.http(200, #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":" "}]}}]}"#))
        await #expect(throws: GeminiError.noSpeech) { try await transcribe(empty) }
    }

    @Test func networkAndTimeoutErrorsAreActionable() async {
        let disconnected = Fixture(.failure(.notConnectedToInternet))
        await #expect(throws: GeminiError.networkUnavailable) { try await transcribe(disconnected) }
        let timedOut = Fixture(.failure(.timedOut))
        await #expect(throws: GeminiError.timedOut) { try await transcribe(timedOut) }
    }

    @Test func validatesAudioSizeMimeTypeAndCredentialFormatBeforeNetwork() async throws {
        let stub = Fixture(.http(200, Self.answer))
        await #expect(throws: GeminiError.invalidAudio) {
            try await stub.client.transcribe(audio: Data(), mimeType: "audio/flac", key: stub.key,
                model: .flashLite, mode: .clean, languageHint: "auto", translationLanguage: "English", vocabulary: [])
        }
        await #expect(throws: GeminiError.invalidAudio) {
            try await stub.client.transcribe(audio: Self.wave, mimeType: "text/plain", key: stub.key,
                model: .flashLite, mode: .clean, languageHint: "auto", translationLanguage: "English", vocabulary: [])
        }
        await #expect(throws: GeminiError.audioTooLarge) {
            let oversized = Data(count: GeminiClient.maximumAudioBytes + 1)
            _ = try await stub.client.transcribe(audio: oversized, mimeType: "audio/flac", key: stub.key,
                model: .flashLite, mode: .clean, languageHint: "auto", translationLanguage: "English", vocabulary: [])
        }
        await #expect(throws: GeminiError.invalidKey) {
            try await stub.client.transcribe(audio: Self.wave, mimeType: "audio/flac", key: "   ",
                model: .flashLite, mode: .clean, languageHint: "auto", translationLanguage: "English", vocabulary: [])
        }
        #expect(stub.route.requests.isEmpty)
    }

    @Test func mapsForbiddenUnavailableAndMismatchedConnectionMetadata() async {
        let denied = Fixture(.http(403, "{}"))
        await #expect(throws: GeminiError.accessDenied) { try await transcribe(denied) }
        let missingModel = Fixture(.http(404, "{}"))
        await #expect(throws: GeminiError.modelUnavailable) { try await transcribe(missingModel) }
        let mismatched = Fixture(.http(200, #"{"name":"models/other-model"}"#))
        await #expect(throws: GeminiError.unexpectedResponse) {
            try await mismatched.client.testConnection(key: mismatched.key, model: .flashLite)
        }
    }

    @Test(arguments: [
        ("Please merge the React pull request on GitHub.", "en"),
        ("Kaisa hai tu?", "hi"),
        ("Bhai, maine GitHub par pull request banaya hai.", "hi-en"),
        ("Mañana vamos a revisar el informe.", "es"),
        ("Bonjour, nous avons une réunion demain matin.", "fr"),
        ("Bitte führen Sie den Pull Request in MongoDB zusammen.", "de")
    ])
    func preservesMultilingualAndHinglishTranscripts(_ expected: String, _ languageHint: String) async throws {
        let escaped = expected.replacingOccurrences(of: "\"", with: "\\\"")
        let payload = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"\#(escaped)"}]}}]}"#
        let stub = Fixture(.http(200, payload))
        let result = try await transcribe(stub, mode: .romanized, languageHint: languageHint,
                                          vocabulary: DictationVocabulary.technicalTerms)
        #expect(result.text == expected)
    }

    @Test func alwaysUseLatinScriptTogglesSystemInstruction() async throws {
        let enabledStub = Fixture(.http(200, Self.answer))
        _ = try await enabledStub.client.transcribe(audio: Self.wave, mimeType: "audio/flac", key: enabledStub.key,
            model: .flashLite, mode: .clean, languageHint: "auto", translationLanguage: "English",
            vocabulary: DictationVocabulary.technicalTerms, alwaysUseLatinScript: true)
        let enabledJSON = try requestJSON(try #require(enabledStub.route.requests.only))
        let enabledInstruction = try #require((enabledJSON["systemInstruction"] as? [String: Any])?["parts"] as? [[String: String]])
        let enabledText = try #require(enabledInstruction.first?["text"])
        #expect(enabledText.contains("Always generate the transcription using the Latin alphabet"))
        #expect(enabledText.contains("Kaisa hai tu?"))
        #expect(enabledText.contains("Aaj kya kar raha hai?"))
        #expect(enabledText.contains("Bhai, maine code push kar diya hai."))
        #expect(enabledText.contains("Never translate spoken Hindi"))

        let disabledStub = Fixture(.http(200, Self.answer))
        _ = try await disabledStub.client.transcribe(audio: Self.wave, mimeType: "audio/flac", key: disabledStub.key,
            model: .flashLite, mode: .clean, languageHint: "auto", translationLanguage: "English",
            vocabulary: DictationVocabulary.technicalTerms, alwaysUseLatinScript: false)
        let disabledJSON = try requestJSON(try #require(disabledStub.route.requests.only))
        let disabledInstruction = try #require((disabledJSON["systemInstruction"] as? [String: Any])?["parts"] as? [[String: String]])
        let disabledText = try #require(disabledInstruction.first?["text"])
        #expect(disabledText.contains("native script without translation"))
        #expect(!disabledText.contains("Always generate the transcription using the Latin alphabet"))
    }

    @Test func cancellationStopsTheInFlightRequest() async {
        let stub = Fixture(.stalled)
        let task = Task { try await transcribe(stub) }
        var started = stub.route.started.makeAsyncIterator()
        _ = await started.next()
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(stub.route.requests.count == 1)
    }

    private static let answer = #"{"candidates":[{"finishReason":"STOP","content":{"parts":[{"text":"Transcript"}]}}]}"#

    private func transcribe(
        _ fixture: Fixture, model: GeminiModel = .flashLite, mode: OutputMode = .clean,
        languageHint: String = "auto", translationLanguage: String = "English", vocabulary: [String] = []
    ) async throws -> GeminiTranscript {
        try await fixture.client.transcribe(audio: Self.wave, mimeType: "audio/wav", key: fixture.key, model: model,
                                            mode: mode, languageHint: languageHint, translationLanguage: translationLanguage,
                                            vocabulary: vocabulary)
    }

    private func requestJSON(_ request: URLRequest) throws -> [String: Any] {
        let data: Data
        if let body = request.httpBody {
            data = body
        } else {
            let stream = try #require(request.httpBodyStream)
            stream.open()
            defer { stream.close() }
            var result = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count == 0 { break }
                guard count > 0 else { throw CocoaError(.fileReadUnknown) }
                result.append(contentsOf: buffer.prefix(count))
            }
            data = result
        }
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

private final class Fixture: @unchecked Sendable {
    let key = "test-\(UUID().uuidString)"
    let route: Route
    let client: GeminiClient
    private let session: URLSession

    init(_ reply: Route.Reply) {
        route = Route(reply)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        session = URLSession(configuration: configuration)
        client = GeminiClient(session: session)
        StubProtocol.routes.set(route, for: key)
    }

    deinit {
        session.invalidateAndCancel()
        StubProtocol.routes.set(nil, for: key)
    }
}

private final class Route: @unchecked Sendable {
    enum Reply {
        case http(Int, String, headers: [String: String] = [:])
        case failure(URLError.Code)
        case stalled
    }

    let reply: Reply
    let started: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation
    private let lock = NSLock()
    private var received: [URLRequest] = []

    init(_ reply: Reply) {
        self.reply = reply
        (started, continuation) = AsyncStream.makeStream()
    }

    func record(_ request: URLRequest) {
        lock.withLock { received.append(request) }
        continuation.yield(())
        continuation.finish()
    }

    var requests: [URLRequest] { lock.withLock { received } }
}

private final class Routes: @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [String: Route] = [:]

    func set(_ route: Route?, for key: String) { lock.withLock { routes[key] = route } }
    func get(_ key: String) -> Route? { lock.withLock { routes[key] } }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    static let routes = Routes()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let key = request.value(forHTTPHeaderField: "x-goog-api-key"),
              let route = Self.routes.get(key), let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        route.record(request)
        switch route.reply {
        case .http(let status, let body, let headers):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .stalled:
            break
        }
    }

    override func stopLoading() {}
}

private extension Array {
    var only: Element? { count == 1 ? first : nil }
}
