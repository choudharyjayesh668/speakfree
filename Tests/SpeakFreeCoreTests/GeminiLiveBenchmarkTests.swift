import Foundation
import Testing
@testable import SpeakFreeCore

struct GeminiLiveBenchmarkTests {
    @Test func authorizationHeaderKeepsKeyOutOfWebSocketURL() throws {
        let request = GeminiLiveBenchmark.request(apiKey: "test-placeholder")
        let url = try #require(request.url)
        #expect(url.scheme == "wss")
        #expect(url.host == "generativelanguage.googleapis.com")
        #expect(url.query == nil)
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "test-placeholder")
    }

    @Test func setupUsesExplicitVerbatimAndManualActivityDetection() throws {
        let setup = try #require(GeminiLiveBenchmark.setupPayload(model: .transcribe35)["setup"] as? [String: Any])
        let transcription = try #require(setup["inputAudioTranscription"] as? [String: Any])
        let realtime = try #require(setup["realtimeInputConfig"] as? [String: Any])
        let detection = try #require(realtime["automaticActivityDetection"] as? [String: Bool])
        #expect(setup["model"] as? String == "models/gemini-3.5-transcribe-live")
        #expect(transcription["mode"] as? String == "VERBATIM")
        #expect(transcription["languageCodes"] as? [String] == [])
        #expect(detection["disabled"] == true)
    }

    @Test func decodesFinalizedHinglishIgnoringInterimAndGeneratedText() throws {
        let ready = try event(#"{"setupComplete": {}}"#)
        #expect(ready.setupComplete)
        let interim = try event(#"{"serverContent":{"interimInputTranscription":{"text":"Bhai"},"modelTurn":{"parts":[{"text":"unrelated reply"}]}}}"#)
        #expect(interim.finalTranscript == nil)
        let final = try event(#"{"serverContent":{"inputTranscription":{"text":" Bhai, maine GitHub par pull request banaya hai. "}}}"#)
        #expect(final.finalTranscript == "Bhai, maine GitHub par pull request banaya hai.")
        let empty = try event(#"{"serverContent":{"inputTranscription":{}}}"#)
        #expect(empty.finalTranscript == "")
    }

    @Test func errorsDoNotCarryProviderMessage() throws {
        do {
            _ = try event(#"{"error":{"code":429,"message":"Key or audio returned in an error."}}"#)
            Issue.record("Expected the service error to be reported.")
        } catch let error as GeminiLiveBenchmark.BenchmarkError {
            #expect(error == .service(429))
            #expect(!error.localizedDescription.contains("Key or audio"))
        }
    }

    @Test func rejectsMissingKeyAndMalformedPCMBeforeConnecting() async {
        await #expect(throws: GeminiLiveBenchmark.BenchmarkError.missingKey) {
            try await GeminiLiveBenchmark.transcribe(pcm16k: Data([0, 0]), apiKey: " ")
        }
        await #expect(throws: GeminiLiveBenchmark.BenchmarkError.invalidAudio) {
            try await GeminiLiveBenchmark.transcribe(pcm16k: Data([0]), apiKey: "test-placeholder")
        }
    }

    private func event(_ json: String) throws -> GeminiLiveBenchmark.Event {
        try GeminiLiveBenchmark.decodeEvent(Data(json.utf8))
    }
}
