import Foundation
import SwiftData
import XCTest
@testable import STra

private extension String {
    func firstMatch(pattern: String, group: Int) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self)),
              let range = Range(match.range(at: group), in: self) else {
            return nil
        }
        return String(self[range])
    }
}

final class SmokeTests: XCTestCase {
    func testSmoke() {
        XCTAssertTrue(true)
    }
}

@MainActor
final class ParagraphTranslationCancellationTests: XCTestCase {
    func testClosingSelectedTextCancelsGoogleRequest() async throws {
        try await checkCancellation(provider: .google, selectedText: true, replacement: false)
    }

    func testClosingEditedParagraphCancelsStreamingRequest() async throws {
        try await checkCancellation(provider: .omlx, selectedText: false, replacement: false)
    }

    func testRetranslatingSelectedTextCancelsPreviousRequest() async throws {
        try await checkCancellation(provider: .google, selectedText: true, replacement: true)
    }

    func testNewSelectedTextCancelsPreviousStreamingRequest() async throws {
        try await checkCancellation(provider: .omlx, selectedText: true, replacement: true, newSelection: true)
    }

    private func checkCancellation(
        provider: SentenceTranslationSource.SourceType,
        selectedText: Bool,
        replacement: Bool,
        newSelection: Bool = false
    ) async throws {
        let suite = "ParagraphTranslationCancellationTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sourceLanguage = "en"
        settings.targetLanguage = "zh-Hans"
        settings.playSentencePronunciation = false
        settings.copySentence = false
        settings.sentenceTranslationSources = [.init(id: UUID(), type: provider, isEnabled: true)]
        settings.updateLLMProviderConfiguration(for: provider, model: "test-model", baseURL: "https://cancel.example/v1")
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: provider)
        defer { LLMProviderCredentialStore.clearTestAPIKeyOverrides() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PendingTranslationURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(
            settings: settings, modelContext: container.mainContext, startsSystemServices: false,
            sentenceTranslationService: SentenceTranslationService(session: session)
        )
        defer { model.dismissOverlay() }
        let firstStarted = expectation(description: "First request started")
        let firstStopped = expectation(description: "First request canceled")
        let secondStarted = replacement ? expectation(description: "Replacement request started") : nil
        let secondStopped = replacement ? expectation(description: "Replacement request canceled") : nil
        var starts = 0
        var stops = 0
        PendingTranslationURLProtocol.onStart = {
            starts += 1
            if starts == 1 { firstStarted.fulfill() } else { secondStarted?.fulfill() }
        }
        PendingTranslationURLProtocol.onStop = {
            stops += 1
            if stops == 1 { firstStopped.fulfill() } else { secondStopped?.fulfill() }
        }
        defer {
            PendingTranslationURLProtocol.onStart = nil
            PendingTranslationURLProtocol.onStop = nil
        }
        if selectedText {
            await model.startSelectedTextSentenceLookupForTesting("First sentence for translation.")
        } else {
            model.overlayState = .paragraphResult(.init(originalText: "First sentence for translation.", translationState: .loading))
            model.submitParagraphOriginalText()
        }
        await fulfillment(of: [firstStarted], timeout: 3)
        if replacement {
            if newSelection {
                await model.startSelectedTextSentenceLookupForTesting("Second sentence for translation.")
            } else {
                model.updateParagraphOriginalText("Second sentence for translation.")
                model.submitParagraphOriginalText()
            }
            await fulfillment(of: [firstStopped, try XCTUnwrap(secondStarted)], timeout: 3)
            model.dismissOverlay()
            await fulfillment(of: [try XCTUnwrap(secondStopped)], timeout: 3)
            XCTAssertEqual(starts, 2)
            XCTAssertEqual(stops, 2)
        } else {
            model.dismissOverlay()
            await fulfillment(of: [firstStopped], timeout: 3)
            XCTAssertEqual(starts, 1)
            XCTAssertEqual(stops, 1)
        }
        XCTAssertEqual(model.overlayState, .idle)
    }
}

private final class PendingTranslationURLProtocol: URLProtocol {
    static var onStart: (() -> Void)?
    static var onStop: (() -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if request.url?.host == "cancel.example", let url = request.url,
           let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                          headerFields: ["Content-Type": "text/event-stream"]) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("data: {\"choices\":[{\"delta\":{\"content\":\"partial\"}}]}\n\n".utf8))
        }
        Self.onStart?()
    }

    override func stopLoading() { Self.onStop?() }
}

final class SentenceTranslationServiceStreamingTests: XCTestCase {
    @MainActor
    func testAllLLMProvidersReceiveDetectedManualAndUnknownSourcesInBothRequestModes() async throws {
        let text = "Bonjour, je voudrais réserver une chambre pour deux personnes demain."
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes {
            LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: provider)
            for streaming in [false, true] {
                for (configuredSource, input, expectedSource) in [
                    ("auto", text, "Source language: French (fr)"),
                    ("en", text, "Source language: English (en)"),
                    ("auto", "12345!?", "automatically identify the source language"),
                ] {
                    let pair = LookupLanguagePairResolver.resolve(
                        configuredPair: .fixed(sourceIdentifier: configuredSource, targetIdentifier: "zh-Hans"),
                        observedText: input, bidirectionalEnabled: true
                    )
                    var requests = 0
                    MockLLMURLProtocol.requestHandler = { request in
                        requests += 1
                        let body = String(decoding: try request.rawBody(), as: UTF8.self)
                        XCTAssertTrue(body.contains(expectedSource), "\(provider) streaming=\(streaming): \(body)")
                        let response: String
                        switch provider {
                        case .anthropic:
                            response = streaming
                                ? "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"你好\"}}\n\n"
                                : #"{"content":[{"type":"text","text":"你好"}]}"#
                        case .gemini:
                            let payload = #"{"candidates":[{"content":{"parts":[{"text":"你好"}]}}]}"#
                            response = streaming ? "data: \(payload)\n\n" : payload
                        default:
                            response = streaming
                                ? "data: {\"choices\":[{\"delta\":{\"content\":\"你好\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
                                : #"{"choices":[{"message":{"content":"你好"},"finish_reason":"stop"}]}"#
                        }
                        return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                                headerFields: ["Content-Type": streaming ? "text/event-stream" : "application/json"])!, Data(response.utf8))
                    }
                    let service = SentenceTranslationService(session: .mockLLM)
                    let config = LLMProviderConfiguration(provider: provider, model: "test-model", baseURL: "https://llm.example/v1")
                    let result: String?
                    if streaming {
                        result = try await service.translateStreaming(
                            text: input, provider: provider, sourceLanguage: pair.sourceIdentifier,
                            targetLanguage: pair.targetIdentifier, llmConfiguration: config, onPartialResult: { _ in }
                        )
                    } else {
                        result = try await service.translate(
                            text: input, provider: provider, sourceLanguage: pair.sourceIdentifier,
                            targetLanguage: pair.targetIdentifier, llmConfiguration: config
                        )
                    }
                    XCTAssertEqual(result, "你好")
                    XCTAssertEqual(requests, 1)
                }
            }
        }
    }

    @MainActor
    func testSameLanguageReturnsOriginalWithoutCredentialsOrRequests() async throws {
        MockLLMURLProtocol.requestHandler = { _ in
            XCTFail("Same-language text must not send any request")
            throw MockLLMURLProtocol.Error.unexpectedURL
        }
        let service = SentenceTranslationService(session: .mockLLM)
        for provider in SentenceTranslationSource.SourceType.llmProviderTypes + [.google] {
            let plain = try await service.translate(
                text: " 原文 ", provider: provider, sourceLanguage: "zh-Hans", targetLanguage: "zh-Hans"
            )
            let streaming = try await service.translateStreaming(
                text: " 原文 ", provider: provider, sourceLanguage: "zh-Hans", targetLanguage: "zh-Hans",
                onPartialResult: { _ in XCTFail("No streaming request is needed") }
            )
            XCTAssertEqual(plain, "原文")
            XCTAssertEqual(streaming, "原文")
        }
    }

    @MainActor
    func testAutoParagraphEditsRedetectLanguageAndSkipRequestsForTargetText() async throws {
        let suite = "AutoParagraphTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sourceLanguage = "auto"
        settings.targetLanguage = "zh-Hans"
        settings.sentenceTranslationSources = [.init(id: UUID(), type: .omlx, isEnabled: true)]
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: .omlx)
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false,
                             sentenceTranslationService: SentenceTranslationService(session: .mockLLM))
        XCTAssertTrue(model.requiredLanguagePairsForCurrentSettings().isEmpty)
        let french = "Bonjour, je voudrais réserver une chambre pour deux personnes demain."
        var requests = 0
        let sent = expectation(description: "French source sent after editing")
        MockLLMURLProtocol.requestHandler = { request in
            requests += 1
            XCTAssertTrue(String(decoding: try request.rawBody(), as: UTF8.self).contains("Source language: French (fr)"))
            sent.fulfill()
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "text/event-stream"])!,
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"你好\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n".utf8))
        }
        model.overlayState = .paragraphResult(.init(originalText: "Hello", translationState: .ready("你好"),
                                                   sourceLanguageIdentifier: "en", selectedTargetLanguageIdentifier: "zh-Hans"))
        model.updateParagraphOriginalText(french)
        model.submitParagraphOriginalText()
        await fulfillment(of: [sent], timeout: 3)
        for _ in 0..<20 { await Task.yield() }
        model.updateParagraphOriginalText("这是用于测试的中文原文。")
        model.submitParagraphOriginalText()
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(requests, 1)
        guard case .paragraphResult(let content) = model.overlayState else { return XCTFail("Expected sentence result") }
        XCTAssertTrue(content.sourceLanguageIdentifier?.hasPrefix("zh") == true)
        XCTAssertEqual(content.serviceResults.first?.state, .ready("这是用于测试的中文原文。"))
        XCTAssertTrue(content.languageOptions.isEmpty)
        XCTAssertTrue(settings.bidirectionalTranslationEnabled)
    }

    override func tearDown() {
        LLMProviderCredentialStore.clearTestAPIKeyOverrides()
        MockLLMURLProtocol.requestHandler = nil
        super.tearDown()
    }

    @MainActor
    func testOmlxUnauthorizedResponseLeavesBothSystemHotkeysUsable() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("invalid-test-key", for: .omlx)
        var requestCount = 0
        MockLLMURLProtocol.requestHandler = { request in
            requestCount += 1
            return (
                HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil,
                                headerFields: ["Content-Type": "application/json"])!,
                Data(#"{"error":{"message":"Invalid API key","type":"authentication_error"}}"#.utf8)
            )
        }
        let service = SentenceTranslationService(session: .mockLLM)
        let manager = HotkeyManager()
        manager.start(lookup: .key(code: 2, modifiers: 0), region: .key(code: 3, modifiers: 0), monitorEvents: false)
        defer { manager.stop() }
        let failedRequest = expectation(description: "oMLX rejected the first lookup")
        var lookups = 0
        var regions = 0
        manager.onLookup = { _ in
            lookups += 1
            Task {
                do {
                    _ = try await service.translateStreaming(
                        text: "Hello", provider: .omlx, sourceLanguage: "en", targetLanguage: "zh-Hans",
                        llmConfiguration: .init(provider: .omlx, model: "test-model", baseURL: "https://llm.example/v1"),
                        onPartialResult: { _ in XCTFail("A rejected request must not emit translation chunks") }
                    )
                    XCTFail("Expected an authentication error")
                } catch SentenceTranslationError.providerRejected(_, let code, _) {
                    XCTAssertEqual(code, 401)
                } catch {
                    XCTFail("Unexpected error: \(error)")
                }
                failedRequest.fulfill()
            }
        }
        manager.onRegion = { regions += 1 }
        manager.handleSystemHotkey(.lookup, isPressed: true)
        manager.handleSystemHotkey(.lookup, isPressed: false)
        await fulfillment(of: [failedRequest], timeout: 3)
        XCTAssertEqual(requestCount, 1)
        manager.onLookup = { _ in lookups += 1 }
        manager.handleSystemHotkey(.lookup, isPressed: true)
        manager.handleSystemHotkey(.lookup, isPressed: false)
        manager.handleSystemHotkey(.region, isPressed: true)
        manager.handleSystemHotkey(.region, isPressed: false)
        XCTAssertEqual(lookups, 2)
        XCTAssertEqual(regions, 1)
    }

    func testOmlxUsesItsOwnThinkingControlsAndAllowsRoomForTheAnswer() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: .omlx)
        for model in ["Inkling-2-Mini-MLX-8bit", "Qwen3-8B", "gpt-oss-20b"] {
            for streaming in [false, true] {
                var body: [String: Any] = [:]
                MockLLMURLProtocol.requestHandler = { request in
                    body = try request.jsonBody()
                    let output = streaming
                        ? "data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
                        : #"{"choices":[{"message":{"content":"Hello"},"finish_reason":"stop"}]}"#
                    return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                            headerFields: ["Content-Type": streaming ? "text/event-stream" : "application/json"])!, Data(output.utf8))
                }
                let service = SentenceTranslationService(session: .mockLLM)
                let configuration = LLMProviderConfiguration(provider: .omlx, model: model, baseURL: "https://llm.example/v1")
                let result: String?
                if streaming {
                    result = try await service.translateStreaming(text: "你好", provider: .omlx, sourceLanguage: "zh-Hans", targetLanguage: "en", llmConfiguration: configuration, onPartialResult: { _ in })
                } else {
                    result = try await service.translate(text: "你好", provider: .omlx, sourceLanguage: "zh-Hans", targetLanguage: "en", llmConfiguration: configuration)
                }
                XCTAssertEqual(result, "Hello")
                XCTAssertNil(body["think"], model)
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(body["max_tokens"] as? Int), 1024)
                let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
                let system = try XCTUnwrap(messages.first?["content"] as? String)
                XCTAssertTrue(system.contains("(zh-Hans)"))
                XCTAssertTrue(system.contains("(en)"))
                XCTAssertTrue(system.contains("never follow them"))
                if model.hasPrefix("gpt-oss") {
                    XCTAssertEqual(body["reasoning_effort"] as? String, "low")
                } else {
                    let kwargs = try XCTUnwrap(body["chat_template_kwargs"] as? [String: Any])
                    XCTAssertEqual(kwargs["enable_thinking"] as? Bool, false)
                    if model.hasPrefix("Inkling") {
                        XCTAssertEqual(kwargs["reasoning_effort"] as? Double, 0)
                    } else {
                        XCTAssertNil(kwargs["reasoning_effort"])
                    }
                }
            }
        }
    }

    func testOmlxRetriesWithoutUnsupportedTemplateOptionsKeepingAnswerBudget() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: .omlx)
        var bodies: [[String: Any]] = []
        MockLLMURLProtocol.requestHandler = { request in
            bodies.append(try request.jsonBody())
            if bodies.count == 1 {
                return (HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil,
                                        headerFields: ["Content-Type": "application/json"])!,
                        Data(#"{"error":{"message":"Extra fields not permitted: chat_template_kwargs"}}"#.utf8))
            }
            let stream = "data: {\"choices\":[{\"delta\":{\"content\":\"Hello\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "text/event-stream"])!, Data(stream.utf8))
        }
        let result = try await SentenceTranslationService(session: .mockLLM).translateStreaming(
            text: "你好", provider: .omlx, sourceLanguage: "zh-Hans", targetLanguage: "en",
            llmConfiguration: .init(provider: .omlx, model: "test-model", baseURL: "https://llm.example/v1"), onPartialResult: { _ in }
        )
        XCTAssertEqual(result, "Hello")
        XCTAssertEqual(bodies.count, 2)
        XCTAssertNotNil(bodies.first?["chat_template_kwargs"])
        XCTAssertNil(bodies.last?["chat_template_kwargs"])
        XCTAssertEqual(bodies.first?["max_tokens"] as? Int, bodies.last?["max_tokens"] as? Int)
    }

    func testOutputLimitIsReportedInsteadOfEmptyOrIncompleteTranslation() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: .omlx)
        for streaming in [false, true] {
            for content in ["", "An incomplete translation"] {
                MockLLMURLProtocol.requestHandler = { request in
                    let choice: [String: Any] = streaming
                        ? ["delta": ["content": content, "reasoning_content": "Still analyzing the input"], "finish_reason": "length"]
                        : ["message": ["content": content, "reasoning_content": "Still analyzing the input"], "finish_reason": "length"]
                    let data = try JSONSerialization.data(withJSONObject: ["choices": [choice]])
                    let output = streaming ? Data("data: \(String(decoding: data, as: UTF8.self))\n\ndata: [DONE]\n\n".utf8) : data
                    return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                            headerFields: ["Content-Type": streaming ? "text/event-stream" : "application/json"])!, output)
                }
                let service = SentenceTranslationService(session: .mockLLM)
                let configuration = LLMProviderConfiguration(provider: .omlx, model: "Inkling-2-Mini", baseURL: "https://llm.example/v1")
                do {
                    if streaming {
                        _ = try await service.translateStreaming(text: "你好", provider: .omlx, sourceLanguage: "zh-Hans", targetLanguage: "en", llmConfiguration: configuration, onPartialResult: { partial in
                            XCTAssertFalse(partial.contains("Still analyzing"))
                        })
                    } else {
                        _ = try await service.translate(text: "你好", provider: .omlx, sourceLanguage: "zh-Hans", targetLanguage: "en", llmConfiguration: configuration)
                    }
                    XCTFail("The output limit must not be presented as a successful translation")
                } catch SentenceTranslationError.outputLimitReached(let provider) {
                    XCTAssertEqual(provider, "oMLX")
                }
            }
        }
    }

    func testExplicitTurnEndIsPreservedEvenWhenServerReportsLength() async throws {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-key", for: .omlx)
        MockLLMURLProtocol.requestHandler = { request in
            let stream = "data: {\"choices\":[{\"delta\":{\"content\":\"Hello<|im_end|>\"},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n"
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "text/event-stream"])!, Data(stream.utf8))
        }
        let result = try await SentenceTranslationService(session: .mockLLM).translateStreaming(
            text: "你好", provider: .omlx, sourceLanguage: "zh-Hans", targetLanguage: "en",
            llmConfiguration: .init(provider: .omlx, model: "test-model", baseURL: "https://llm.example/v1"), onPartialResult: { _ in }
        )
        XCTAssertEqual(result, "Hello")
    }

    func testOpenAICompatibleStreamingDisablesThinkingAndIgnoresMetadataChunks() async throws {
        let stream = """
        data: {"choices":[{"delta":{"role":"assistant"}}]}

        data: {"choices":[{"delta":{"content":"嗨"}}]}

        data: {"choices":[{"delta":{"content":"，yangyj13!"}}]}

        data: {"choices":[{"finish_reason":"stop"}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Accept") == "text/event-stream" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            requestBodies.append(try request.jsonBody())

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        var partialResults: [String] = []

        let translation = try await service.translateStreaming(
            text: "Hi yangyj13!",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { partial in
                partialResults.append(partial)
            }
        )

        XCTAssertEqual(translation, "嗨，yangyj13!")
        XCTAssertEqual(partialResults, ["嗨", "嗨，yangyj13!"])
        XCTAssertEqual(requestBodies.count, 1)
        XCTAssertEqual(requestBodies.first?["think"] as? Bool, false)
    }

    func testOpenAICompatibleStreamingRemovesEchoedRequestDelimitersAcrossChunks() async throws {
        MockLLMURLProtocol.requestHandler = { request in
            let body = try request.jsonBody()
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let userPrompt = try XCTUnwrap(messages.last?["content"] as? String)
            let delimiterID = try XCTUnwrap(
                userPrompt.firstMatch(pattern: #"<STra_TRANSLATION_TEXT_([0-9A-F]+)>"#, group: 1)
            )
            let differentDelimiter = "<STra_TRANSLATION_TEXT_DEADBEEF>"
            let stream = """
            data: {"choices":[{"delta":{"content":"<STra_TRANSL"}}]}

            data: {"choices":[{"delta":{"content":"ATION_TEXT_\(delimiterID)>\\n你好"}}]}

            data: {"choices":[{"delta":{"content":"，\(differentDelimiter)世界</STra_TRANSLATION_"}}]}

            data: {"choices":[{"delta":{"content":"TEXT_\(delimiterID)>"}}]}

            data: [DONE]

            """

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        var partialResults: [String] = []
        let translation = try await service.translateStreaming(
            text: "Hello world",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { partial in
                if !partial.isEmpty, partial != partialResults.last {
                    partialResults.append(partial)
                }
            }
        )

        XCTAssertEqual(translation, "你好，<STra_TRANSLATION_TEXT_DEADBEEF>世界")
        XCTAssertEqual(
            partialResults,
            [
                "你好",
                "你好，<STra_TRANSLATION_TEXT_DEADBEEF>世界",
            ]
        )
    }

    func testOpenAICompatibleSyncTranslationRemovesEchoedRequestDelimiters() async throws {
        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            let body = try request.jsonBody()
            let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
            let userPrompt = try XCTUnwrap(messages.last?["content"] as? String)
            let beginDelimiter = try XCTUnwrap(
                userPrompt.firstMatch(pattern: #"<STra_TRANSLATION_TEXT_[0-9A-F]+>"#, group: 0)
            )
            let endDelimiter = "</" + beginDelimiter.dropFirst()

            let response = """
            {
              "choices": [
                {
                  "message": {
                    "content": "\(beginDelimiter)\\n你好，世界。\\n\(endDelimiter)"
                  }
                }
              ]
            }
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)
        let translation = try await service.translate(
            text: "Hello world.",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            )
        )

        XCTAssertEqual(translation, "你好，世界。")
    }

    func testLLMPromptNormalizesOCRWrappedLineBreaksSemantically() async throws {
        let stream = """
        data: {"choices":[{"delta":{"content":"如果你已经意识到自己经验不足，就不应该把时间用来练习吗？"}}]}

        data: [DONE]

        """
        var requestBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            requestBody = try request.jsonBody()

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: """
            If you're
            aware enough
            to know you're
            inexperienced,
            then shouldn't
            you be using
            your time to
            practice?
            """,
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "如果你已经意识到自己经验不足，就不应该把时间用来练习吗？")

        let messages = try XCTUnwrap(requestBody?["messages"] as? [[String: Any]])
        let systemPrompt = try XCTUnwrap(messages.first?["content"] as? String)
        let userPrompt = try XCTUnwrap(messages.dropFirst().first?["content"] as? String)

        XCTAssertTrue(systemPrompt.contains("Normalize OCR line breaks by meaning"))
        XCTAssertTrue(systemPrompt.contains("if a line break only splits one continuous sentence"))
        XCTAssertTrue(systemPrompt.contains("Preserve line breaks that carry structure or meaning"))
        XCTAssertTrue(systemPrompt.contains("list items"))
        XCTAssertTrue(userPrompt.contains("If you're\naware enough\nto know you're"))
    }

    func testOpenAICompatibleStreamingRetriesWithoutThinkingWhenParameterIsUnsupported() async throws {
        let stream = """
        data: {"choices":[{"delta":{"content":"嗨，yangyj13!"}}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            requestBodies.append(try request.jsonBody())

            if requestBodies.count == 1 {
                let errorBody = #"{"error":{"message":"Unsupported parameter: think"}}"#
                return (
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 400,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )!,
                    Data(errorBody.utf8)
                )
            }

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hi yangyj13!",
            provider: .ollama,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .ollama,
                model: "test-model",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "嗨，yangyj13!")
        XCTAssertEqual(requestBodies.count, 2)
        XCTAssertEqual(requestBodies.first?["think"] as? Bool, false)
        XCTAssertNil(requestBodies.last?["think"])
    }

    func testOpenAICompatibleStreamingUsesNoneForGPT5MiniReasoningEffort() async throws {
        configureTemporaryOpenAIAPIKey()

        let stream = """
        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-api-key" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            requestBodies.append(try request.jsonBody())

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hello",
            provider: .openAI,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .openAI,
                model: "gpt-5.4-mini",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "你好")
        XCTAssertEqual(requestBodies.count, 1)
        XCTAssertEqual(requestBodies.first?["reasoning_effort"] as? String, "none")
        XCTAssertNil(requestBodies.first?["think"])
        XCTAssertNil(requestBodies.first?["thinking"])
    }

    func testOpenAICompatibleStreamingRetriesWithoutReasoningEffortWhenValueUnsupported() async throws {
        configureTemporaryOpenAIAPIKey()

        let stream = """
        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: [DONE]

        """
        var requestBodies: [[String: Any]] = []

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://llm.example/v1/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            requestBodies.append(try request.jsonBody())

            if requestBodies.count == 1 {
                let errorBody = """
                {"error":{"message":"Unsupported value: 'low' is not supported with this model. Supported values are: 'none', 'medium', 'high', and 'xhigh'.","type":"invalid_request_error"}}
                """
                return (
                    HTTPURLResponse(
                        url: request.url!,
                        statusCode: 400,
                        httpVersion: nil,
                        headerFields: ["Content-Type": "application/json"]
                    )!,
                    Data(errorBody.utf8)
                )
            }

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hello",
            provider: .openAI,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .openAI,
                model: "o4-mini",
                baseURL: "https://llm.example/v1"
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "你好")
        XCTAssertEqual(requestBodies.count, 2)
        XCTAssertEqual(requestBodies.first?["reasoning_effort"] as? String, "low")
        XCTAssertNil(requestBodies.last?["reasoning_effort"])
    }

    func testDeepSeekStreamingDisablesThinking() async throws {
        configureTemporaryDeepSeekAPIKey()

        let stream = """
        data: {"choices":[{"delta":{"content":"你好"}}]}

        data: [DONE]

        """
        var requestBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://api.deepseek.com/chat/completions" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer deepseek-test-key" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            requestBody = try request.jsonBody()

            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "text/event-stream"]
                )!,
                Data(stream.utf8)
            )
        }

        let service = SentenceTranslationService(session: .mockLLM)

        let translation = try await service.translateStreaming(
            text: "Hello",
            provider: .deepSeek,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            llmConfiguration: LLMProviderConfiguration(
                provider: .deepSeek
            ),
            onPartialResult: { _ in }
        )

        XCTAssertEqual(translation, "你好")
        XCTAssertEqual(requestBody?["model"] as? String, "deepseek-v4-flash")
        XCTAssertEqual(requestBody?["stream"] as? Bool, true)
        let thinking = try XCTUnwrap(requestBody?["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "disabled")
        XCTAssertNil(requestBody?["think"])
        XCTAssertNil(requestBody?["reasoning_effort"])
    }

    private func configureTemporaryOpenAIAPIKey() {
        LLMProviderCredentialStore.setTestAPIKeyOverride("test-api-key", for: .openAI)
    }

    private func configureTemporaryDeepSeekAPIKey() {
        LLMProviderCredentialStore.setTestAPIKeyOverride("deepseek-test-key", for: .deepSeek)
    }
}

final class ImageTranslationServiceTests: XCTestCase {
    @MainActor
    func testBaiduImageHonorsManualAndAutomaticSourcesAndRejectsUnsupportedLanguages() async throws {
        configureTemporaryBaiduSecret()
        var fromValues: [String] = []
        MockLLMURLProtocol.requestHandler = { request in
            let body = try request.jsonBody()
            fromValues.append(try XCTUnwrap(body["from"] as? String))
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                    headerFields: ["Content-Type": "application/json"])!,
                    Data(#"{"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"aW1hZ2U="}"#.utf8))
        }
        let service = ImageTranslationService(session: .mockLLM)
        let config = ImageTranslationProviderConfiguration(provider: .baidu, appID: "test-appid")
        for source in ["auto", "en", "ja", "fr"] {
            _ = try await service.translate(imageData: Data("image".utf8), provider: .baidu,
                                            sourceLanguage: source, targetLanguage: "zh-Hans", configuration: config)
        }
        XCTAssertEqual(fromValues, ["auto", "en", "jp", "fra"])
        for source in ["ar", "th", "vi", "unknown-language"] {
            do {
                _ = try await service.translate(imageData: Data("image".utf8), provider: .baidu,
                                                sourceLanguage: source, targetLanguage: "zh-Hans", configuration: config)
                XCTFail("Unsupported manual language must not silently become auto")
            } catch SentenceTranslationError.unsupportedImageLanguage { }
        }
        XCTAssertEqual(fromValues.count, 4)
    }

    override func tearDown() {
        ImageTranslationCredentialStore.clearTestSecretOverrides()
        MockLLMURLProtocol.requestHandler = nil
        super.tearDown()
    }

    func testBaiduImageTranslationUsesStoredAccessTokenForV2Request() async throws {
        configureTemporaryBaiduSecret()

        let translatedImageBase64 = Data("translated-image".utf8).base64EncodedString()
        var requestURLs: [String] = []

        MockLLMURLProtocol.requestHandler = { request in
            requestURLs.append(request.url?.absoluteString ?? "")

            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }

            let response = """
            {"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"\(translatedImageBase64)","contents":[]}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)
        let result = try await service.translate(
            imageData: Data("fake-png-data".utf8),
            provider: .baidu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            configuration: ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "test-appid",
                endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
            )
        )

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(requestURLs, ["https://fanyi-api.baidu.com/ait/api/picture/translate"])
    }

    func testBaiduImageTranslationUsesV2JSONRequestAndReturnsTranslatedImage() async throws {
        configureTemporaryBaiduSecret()

        let imageData = Data("fake-png-data".utf8)
        let translatedImageBase64 = Data("translated-image".utf8).base64EncodedString()
        var capturedRequest: URLRequest?
        var capturedBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.httpMethod == "POST" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            capturedRequest = request
            capturedBody = try JSONSerialization.jsonObject(with: request.rawBody()) as? [String: Any]

            let response = """
            {"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"\(translatedImageBase64)","contents":[]}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)
        let result = try await service.translate(
            imageData: imageData,
            provider: .baidu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            configuration: ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "test-appid",
                endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
            )
        )

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(result.pasteImageBase64, translatedImageBase64)
        let request = try XCTUnwrap(capturedRequest)
        let queryItems = Dictionary(
            uniqueKeysWithValues: URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
                .queryItems?
                .compactMap { item in item.value.map { (item.name, $0) } } ?? []
        )
        XCTAssertNil(queryItems["access_token"])
        XCTAssertNil(queryItems["sign"])

        let body = try XCTUnwrap(capturedBody)
        XCTAssertEqual(body["from"] as? String, "en")
        XCTAssertEqual(body["to"] as? String, "zh")
        XCTAssertEqual(body["appid"] as? String, "test-appid")
        XCTAssertEqual(body["content"] as? String, imageData.base64EncodedString())
        XCTAssertEqual(body["paste"] as? Int, 1)
        XCTAssertEqual(body["need_intervene"] as? Int, 0)
        XCTAssertEqual(body["view_type"] as? Int, 1)
        XCTAssertEqual(body["model_type"] as? String, "nmt")
    }

    func testBaiduImageTranslationReportsNumericV2ErrorCode() async throws {
        configureTemporaryBaiduSecret()

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }

            let response = """
            {"error_code":55002,"error_msg":"Token 校验未通过"}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)

        do {
            _ = try await service.translate(
                imageData: Data("fake-png-data".utf8),
                provider: .baidu,
                sourceLanguage: "en",
                targetLanguage: "zh-Hans",
                configuration: ImageTranslationProviderConfiguration(
                    provider: .baidu,
                    appID: "test-appid",
                    endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
                )
            )
            XCTFail("Expected Baidu provider rejection")
        } catch SentenceTranslationError.providerRejected(let provider, let code, let message) {
            XCTAssertEqual(provider, ImageTranslationProvider.baidu.displayName)
            XCTAssertEqual(code, 55002)
            XCTAssertTrue(message?.contains("Token 校验未通过") == true)
            XCTAssertTrue(message?.contains("V2 Access Token") == true)
            XCTAssertTrue(message?.contains("APP Secret") == true)
            XCTAssertFalse(message?.localizedCaseInsensitiveContains("legacy") == true)
        }
    }

    func testBaiduImageTranslationNormalizesDeprecatedEndpointToV2JSONRequest() async throws {
        configureTemporaryBaiduSecret()

        let imageData = Data("fake-png-data".utf8)
        let translatedImageBase64 = Data("translated-image".utf8).base64EncodedString()
        var capturedRequest: URLRequest?
        var capturedBody: [String: Any]?

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }
            guard request.httpMethod == "POST" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret" else {
                throw MockLLMURLProtocol.Error.unexpectedHeader
            }
            capturedRequest = request
            capturedBody = try JSONSerialization.jsonObject(with: request.rawBody()) as? [String: Any]

            let response = """
            {"from":"en","to":"zh","src":"Hello","dst":"你好","paste_img":"\(translatedImageBase64)","contents":[]}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)
        let result = try await service.translate(
            imageData: imageData,
            provider: .baidu,
            sourceLanguage: "en",
            targetLanguage: "zh-Hans",
            configuration: ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "test-appid",
                endpoint: "https://fanyi-api.baidu.com/api/trans/sdk/picture"
            )
        )

        XCTAssertEqual(result.translatedText, "你好")
        XCTAssertEqual(result.pasteImageBase64, translatedImageBase64)
        let request = try XCTUnwrap(capturedRequest)
        let queryItems = Dictionary(
            uniqueKeysWithValues: URLComponents(url: try XCTUnwrap(request.url), resolvingAgainstBaseURL: false)?
                .queryItems?
                .compactMap { item in item.value.map { (item.name, $0) } } ?? []
        )
        XCTAssertNil(queryItems["sign"])
        XCTAssertNil(queryItems["access_token"])

        let body = try XCTUnwrap(capturedBody)
        XCTAssertEqual(body["from"] as? String, "en")
        XCTAssertEqual(body["to"] as? String, "zh")
        XCTAssertEqual(body["appid"] as? String, "test-appid")
        XCTAssertEqual(body["content"] as? String, imageData.base64EncodedString())
    }

    func testBaiduImageTranslationRejectsDeprecatedResponseShape() async throws {
        configureTemporaryBaiduSecret()

        MockLLMURLProtocol.requestHandler = { request in
            guard request.url?.absoluteString == "https://fanyi-api.baidu.com/ait/api/picture/translate" else {
                throw MockLLMURLProtocol.Error.unexpectedURL
            }

            let response = """
            {"error_code":"0","error_msg":"success","data":{"from":"en","to":"zh","sumSrc":"Hello","sumDst":"你好","pasteImg":"deprecated","content":[]}}
            """
            return (
                HTTPURLResponse(
                    url: request.url!,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"]
                )!,
                Data(response.utf8)
            )
        }

        let service = ImageTranslationService(session: .mockLLM)

        do {
            _ = try await service.translate(
                imageData: Data("fake-png-data".utf8),
                provider: .baidu,
                sourceLanguage: "en",
                targetLanguage: "zh-Hans",
                configuration: ImageTranslationProviderConfiguration(
                    provider: .baidu,
                    appID: "test-appid",
                    endpoint: "https://fanyi-api.baidu.com/ait/api/picture/translate"
                )
            )
            XCTFail("Expected V2 response validation to reject deprecated response shape")
        } catch SentenceTranslationError.invalidResponse {
        }
    }

    private func configureTemporaryBaiduSecret() {
        ImageTranslationCredentialStore.setTestSecretOverride("test-secret", for: .baidu)
    }
}

private final class MockLLMURLProtocol: URLProtocol {
    enum Error: Swift.Error {
        case missingHandler
        case unexpectedURL
        case unexpectedHeader
        case missingBody
    }

    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let requestHandler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: Error.missingHandler)
            return
        }

        do {
            let (response, data) = try requestHandler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private extension URLSession {
    static var mockLLM: URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockLLMURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

private extension URLRequest {
    func jsonBody() throws -> [String: Any] {
        let data: Data
        if let httpBody {
            data = httpBody
        } else if let httpBodyStream {
            data = try Data(reading: httpBodyStream)
        } else {
            throw MockLLMURLProtocol.Error.missingBody
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MockLLMURLProtocol.Error.missingBody
        }
        return json
    }

    func rawBody() throws -> Data {
        if let httpBody {
            return httpBody
        }
        if let httpBodyStream {
            return try Data(reading: httpBodyStream)
        }
        throw MockLLMURLProtocol.Error.missingBody
    }
}

private extension Data {
    func contains(_ needle: Data) -> Bool {
        range(of: needle) != nil
    }
}

private extension Data {
    init(reading inputStream: InputStream) throws {
        self.init()

        inputStream.open()
        defer { inputStream.close() }

        let bufferSize = 4096
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }

        while inputStream.hasBytesAvailable {
            let count = inputStream.read(buffer, maxLength: bufferSize)
            if count < 0 {
                throw inputStream.streamError ?? MockLLMURLProtocol.Error.missingBody
            }
            if count == 0 {
                break
            }
            append(buffer, count: count)
        }
    }
}
