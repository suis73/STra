import XCTest
@testable import STra

final class OCRTokenClassifierTests: XCTestCase {
    @MainActor
    func testAppleResultsChooseOnlyTheConfiguredDirectionOrReverse() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr")
        for (detected, expected) in [("en", pair), ("fr", pair.reversed()), ("de", pair), ("und", pair)] {
            XCTAssertEqual(LookupLanguagePairResolver.resolve(
                configuredPair: pair, observedText: "text", bidirectionalEnabled: true, detectedLanguage: detected
            ), expected)
        }
        XCTAssertEqual(LookupLanguagePairResolver.resolve(
            configuredPair: pair, observedText: "12345!?", bidirectionalEnabled: true
        ), pair)
        XCTAssertEqual(LookupLanguagePairResolver.resolve(
            configuredPair: pair, observedText: "French", bidirectionalEnabled: false, detectedLanguage: "fr"
        ), pair)
    }

    @MainActor
    func testChineseScriptsFollowAppleWithoutCombiningThemAndRegionsUseExistingNormalization() {
        let englishChinese = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        XCTAssertEqual(LookupLanguagePairResolver.resolve(
            configuredPair: englishChinese, observedText: "text", bidirectionalEnabled: true, detectedLanguage: "zh-Hant"
        ), englishChinese)
        let chineseScripts = LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "zh-Hant")
        XCTAssertEqual(LookupLanguagePairResolver.resolve(
            configuredPair: chineseScripts, observedText: "text", bidirectionalEnabled: true, detectedLanguage: "zh-Hant"
        ), chineseScripts.reversed())
        let arabic = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "ar-AE")
        XCTAssertEqual(LookupLanguagePairResolver.resolve(
            configuredPair: arabic, observedText: "text", bidirectionalEnabled: true, detectedLanguage: "ar"
        ), arabic.reversed())
    }

    @MainActor
    func testAppleRecognizesHanHeavyJapaneseTraditionalChineseAndFrenchSentences() {
        for (pair, text, expected) in [
            (LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans"), "東京都の図書館で日本語資料を検索する。", false),
            (LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hant"), "這是一個繁體中文測試句子。", true),
            (LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr"), "Veuillez ouvrir les paramètres et choisir la langue de traduction.", true),
        ] {
            XCTAssertEqual(LookupLanguagePairResolver.resolve(
                configuredPair: pair, observedText: text, bidirectionalEnabled: true
            ), expected ? pair.reversed() : pair)
        }
    }

    @MainActor
    func testBidirectionalSupportExcludesAutoAndEquivalentLanguages() {
        for pair in [
            LookupLanguagePair.fixed(sourceIdentifier: "auto", targetIdentifier: "fr"),
            .fixed(sourceIdentifier: "fr", targetIdentifier: "auto"),
            .fixed(sourceIdentifier: "en", targetIdentifier: "en-US"),
        ] {
            XCTAssertFalse(LookupLanguagePairResolver.supportsBidirectionalDetection(for: pair))
        }
    }

    @MainActor
    func testImageDirectionUsesSameScriptLanguagesAndFallsBackOnOCRErrorOrEmptyText() async {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr")
        let reverse = await ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            configuredPair: pair, bidirectionalEnabled: true
        ) { "Veuillez ouvrir les paramètres et choisir la langue de traduction." }
        XCTAssertEqual(reverse, pair.reversed())
        let failed = await ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            configuredPair: pair, bidirectionalEnabled: true
        ) { throw CocoaError(.fileReadCorruptFile) }
        XCTAssertEqual(failed, pair)
        let empty = await ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            configuredPair: pair, bidirectionalEnabled: true
        ) { " \n " }
        XCTAssertEqual(empty, pair)
        let foreign = await ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            configuredPair: pair, bidirectionalEnabled: true
        ) { "Bitte öffnen Sie die Einstellungen und wählen Sie die Sprache für die Übersetzung aus." }
        XCTAssertEqual(foreign, pair)
    }

    @MainActor
    func testImageDirectionSkipsOCRWhenDisabledAndAutoKeepsItsTarget() async {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr")
        let forward = await ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            configuredPair: pair, bidirectionalEnabled: false
        ) { XCTFail("Forward translation must not depend on OCR pre-detection"); return "" }
        XCTAssertEqual(forward, pair)
        let auto = await ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            configuredPair: .fixed(sourceIdentifier: "auto", targetIdentifier: "en"), bidirectionalEnabled: true
        ) { "Please open the settings window and select your preferred translation language." }
        XCTAssertEqual(auto.sourceIdentifier, "en")
        XCTAssertEqual(auto.targetIdentifier, "en")
    }

    @MainActor
    func testAutomaticSourceDetectsFrenchAndKeepsTargetEvenWhenBidirectionalIsEnabled() {
        let configured = LookupLanguagePair.fixed(sourceIdentifier: "auto", targetIdentifier: "zh-Hans")
        let resolved = LookupLanguagePairResolver.resolve(
            configuredPair: configured,
            observedText: "Bonjour, je voudrais réserver une chambre pour deux personnes demain.",
            bidirectionalEnabled: true
        )
        XCTAssertEqual(resolved.sourceIdentifier, "fr")
        XCTAssertEqual(resolved.targetIdentifier, "zh-Hans")
        XCTAssertFalse(LookupLanguagePairResolver.supportsBidirectionalDetection(for: configured))
    }

    @MainActor
    func testAutomaticSourceLeavesUncertainLanguageUnknownAndDoesNotReverseTargetText() {
        let configured = LookupLanguagePair.fixed(sourceIdentifier: "auto", targetIdentifier: "zh-Hans")
        let unknown = LookupLanguagePairResolver.resolve(
            configuredPair: configured, observedText: "12345!?", bidirectionalEnabled: true
        )
        XCTAssertNil(unknown.translationSource)
        XCTAssertNil(unknown.knownSourceIdentifier)
        XCTAssertFalse(unknown.isSameLanguage)
        let same = LookupLanguagePairResolver.resolve(
            configuredPair: configured, observedText: "这是用于测试的中文原文。", bidirectionalEnabled: true,
            detectedLanguage: "zh-Hans"
        )
        XCTAssertTrue(same.isSameLanguage)
        XCTAssertEqual(same.targetIdentifier, "zh-Hans")
    }

    @MainActor
    func testManualSourceIsNotOverriddenByDetectedLanguage() {
        let configured = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        XCTAssertEqual(LookupLanguagePairResolver.resolve(
            configuredPair: configured, observedText: "Bonjour tout le monde", bidirectionalEnabled: false,
            detectedLanguage: "fr"
        ), configured)
    }

    func testClassifiesEnglishToken() {
        let result = OCRTokenClassifier.classify("hello")
        XCTAssertEqual(result, .english)
    }

    func testClassifiesChineseToken() {
        let result = OCRTokenClassifier.classify("你好")
        XCTAssertEqual(result, .chinese)
    }

    func testClassifiesNumericTokenAsUnknown() {
        let result = OCRTokenClassifier.classify("2026")
        XCTAssertEqual(result, .unknown)
    }

    func testClassifiesMixedToken() {
        let result = OCRTokenClassifier.classify("hello你好")
        XCTAssertEqual(result, .mixed)
    }

    func testDirectionalPairSwitchesSourceWhenTargetingOriginalSource() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = pair.directionalPair(targeting: "en")

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testDirectionalPairKeepsDirectionWhenTargetingOriginalTarget() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = pair.directionalPair(targeting: "zh-Hans")

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverKeepsConfiguredDirectionWhenDisabled() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "你好",
            bidirectionalEnabled: false
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverUsesForwardDirectionForSourceText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "hello",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverReversesDirectionForTargetText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "这是一个用于验证翻译方向的完整中文句子。",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverFallsBackForMixedText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "ab你好",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverReversesDirectionForChineseDominantMixedText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "虽然我也承认 Kimi 2.6 不错，但这句主要是中文。",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverKeepsForwardDirectionForEnglishDominantMixedText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "This feature supports 中文 labels in the sidebar",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverIgnoresMentionAndURLNoise() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "@sailfishcc1 这是中文 https://example.com/post/123",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverReversesDirectionForChineseSentenceWithEnglishTerms() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "还没正式开始用。 后面想尝试下 vibe coding。 好奇大家是直接使用 codex 桌面客户端还是使用 codex cli 进行编程的啊",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testBidirectionalResolverKeepsForwardForEnglishInEnglishJapanesePair() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "ja")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "hello",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testManualImageTranslationDirectionReversesForTargetLanguageText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            recognizedText: "这是手动框选出来的中文图片区域",
            configuredPair: pair,
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "en")
        )
    }

    func testManualImageTranslationDirectionFallsBackWhenOCRTextIsEmpty() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")

        let result = ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
            recognizedText: "",
            configuredPair: pair,
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    // MARK: - Russian ↔ Chinese Bidirectional Tests

    func testBidirectionalResolverReversesRussianChineseForChineseText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "这是一个用于验证翻译方向的完整中文句子。",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ru")
        )
    }

    func testBidirectionalResolverKeepsRussianChineseForCyrillicText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "Пожалуйста, откройте настройки и выберите язык для перевода этого текста.",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    func testBidirectionalResolverReversesChineseRussianForCyrillicText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ru")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "Пожалуйста, откройте настройки и выберите язык для перевода этого текста.",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")
        )
    }

    func testSupportsBidirectionalDetectionForRussianChinese() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ru", targetIdentifier: "zh-Hans")
        XCTAssertTrue(LookupLanguagePairResolver.supportsBidirectionalDetection(for: pair))
    }

    func testSupportsBidirectionalDetectionForEnglishChinese() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        XCTAssertTrue(LookupLanguagePairResolver.supportsBidirectionalDetection(for: pair))
    }

    func testSupportsBidirectionalDetectionForSameScript() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "fr")
        XCTAssertTrue(LookupLanguagePairResolver.supportsBidirectionalDetection(for: pair))
    }

    // MARK: - Japanese ↔ Chinese Bidirectional Tests

    func testBidirectionalResolverReversesJapaneseChineseForChineseText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "这是一个用于验证翻译方向的完整中文句子。",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ja")
        )
    }

    func testBidirectionalResolverKeepsJapaneseChineseForKanaText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ja", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "こんにちは",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }

    // MARK: - Korean ↔ Chinese Bidirectional Tests

    func testBidirectionalResolverReversesKoreanChineseForChineseText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ko", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "这是一个用于验证翻译方向的完整中文句子。",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(
            result,
            LookupLanguagePair.fixed(sourceIdentifier: "zh-Hans", targetIdentifier: "ko")
        )
    }

    func testBidirectionalResolverKeepsKoreanChineseForHangulText() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "ko", targetIdentifier: "zh-Hans")

        let result = LookupLanguagePairResolver.resolve(
            configuredPair: pair,
            observedText: "안녕하세요",
            bidirectionalEnabled: true
        )

        XCTAssertEqual(result, pair)
    }
}

final class WordLearningDefinitionTests: XCTestCase {
    func testLearningDefinitionKeepsTranslationProvidedByGoogleDictionary() {
        let content = OverlayContent(word: "administrator", phonetic: nil, dictionarySections: [
            .init(sourceType: .google, state: .ready(Self.dictionaryEntry(translation: "管理人员")),
                  googlePlainTranslation: "管理员"),
        ])

        XCTAssertEqual(AppModel.learningDefinitionText(from: content), "管理员\nn.. 管理人员")
    }

    func testWordWithoutDictionaryResultsHasNoInventedDefinition() {
        let content = OverlayContent(word: "hello", phonetic: nil)
        XCTAssertNil(AppModel.learningDefinitionText(from: content))
    }

    func testFinalLearningDefinitionUsesStableDictionarySectionOrder() {
        let content = OverlayContent(
            word: "administrator",
            phonetic: nil,
            dictionarySections: [
                OverlayDictionarySection(
                    sourceType: .google,
                    state: .ready(Self.dictionaryEntry(translation: "管理人员"))
                ),
                OverlayDictionarySection(
                    sourceType: .system,
                    state: .ready(Self.dictionaryEntry(translation: "行政人员"))
                ),
            ],
            sourceLanguageIdentifier: "en"
        )

        XCTAssertEqual(
            AppModel.learningDefinitionText(from: content),
            "n.. 管理人员\nn.. 行政人员"
        )
    }

    func testFinalLearningDefinitionDeduplicatesRepeatedResults() {
        let content = OverlayContent(
            word: "administrator",
            phonetic: nil,
            dictionarySections: [
                OverlayDictionarySection(
                    sourceType: .system,
                    state: .ready(Self.dictionaryEntry(translation: "管理员"))
                ),
                OverlayDictionarySection(
                    sourceType: .google,
                    state: .ready(Self.dictionaryEntry(translation: "管理员"))
                ),
            ],
            sourceLanguageIdentifier: "en"
        )

        XCTAssertEqual(AppModel.learningDefinitionText(from: content), "n.. 管理员")
    }

    private static func dictionaryEntry(translation: String) -> DictionaryEntry {
        DictionaryEntry(
            word: "Administrator",
            phonetic: nil,
            definitions: [
                DictionaryEntry.Definition(
                    partOfSpeech: "n.",
                    field: nil,
                    meaning: "a person responsible for running a business",
                    translation: translation,
                    examples: []
                ),
            ],
            source: .systemDictionary,
            synonyms: []
        )
    }
}

@MainActor
final class LearningLookupPersistenceCoordinatorTests: XCTestCase {
    func testMultipleResultArrivalsProduceOneFinalDefinitionCommit() async {
        let recorder = LearningPersistenceRecorder()

        await LearningLookupPersistenceCoordinator.run(
            recordLookup: {
                recorder.recordLookupCount += 1
            },
            awaitResults: {
                recorder.currentCommit = LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员",
                    sourceLanguageIdentifier: "en"
                )
                XCTAssertTrue(recorder.definitionCommits.isEmpty)
                await Task.yield()

                recorder.currentCommit = LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员\nn. 管理人员",
                    sourceLanguageIdentifier: "en"
                )
                XCTAssertTrue(recorder.definitionCommits.isEmpty)
                await Task.yield()

                recorder.currentCommit = LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员\nn. 管理人员\nn. 行政人员",
                    sourceLanguageIdentifier: "en"
                )
                XCTAssertTrue(recorder.definitionCommits.isEmpty)
            },
            isCurrent: { true },
            makeFinalCommit: { recorder.currentCommit },
            updateDefinition: { recorder.definitionCommits.append($0) }
        )

        XCTAssertEqual(recorder.recordLookupCount, 1)
        XCTAssertEqual(
            recorder.definitionCommits,
            [
                LearningDefinitionCommit(
                    word: "administrator",
                    definitionText: "管理员\nn. 管理人员\nn. 行政人员",
                    sourceLanguageIdentifier: "en"
                ),
            ]
        )
    }

    func testSupersededLookupKeepsLookupCountButSkipsPartialDefinition() async {
        let recordStarted = LearningRecordGate()
        let allowRecordCompletion = LearningRecordGate()
        let recorder = LearningPersistenceRecorder()
        let task = Task { @MainActor in
            await LearningLookupPersistenceCoordinator.run(
                recordLookup: {
                    await recordStarted.open()
                    await allowRecordCompletion.wait()
                    recorder.recordLookupCount += 1
                },
                awaitResults: {
                    recorder.currentCommit = LearningDefinitionCommit(
                        word: "administrator",
                        definitionText: "partial",
                        sourceLanguageIdentifier: "en"
                    )
                },
                isCurrent: { recorder.isCurrent },
                makeFinalCommit: { recorder.currentCommit },
                updateDefinition: { recorder.definitionCommits.append($0) }
            )
        }

        await recordStarted.wait()
        recorder.isCurrent = false
        task.cancel()
        await allowRecordCompletion.open()
        await task.value

        XCTAssertEqual(recorder.recordLookupCount, 1)
        XCTAssertTrue(recorder.definitionCommits.isEmpty)
    }
}

@MainActor
private final class LearningPersistenceRecorder {
    var recordLookupCount = 0
    var isCurrent = true
    var currentCommit: LearningDefinitionCommit?
    var definitionCommits: [LearningDefinitionCommit] = []
}

private actor LearningRecordGate {
    private var isOpen = false
    private var continuations: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            continuations.append(continuation)
        }
    }

    func open() {
        isOpen = true
        let pending = continuations
        continuations.removeAll()
        pending.forEach { $0.resume() }
    }
}

@MainActor
final class OverlayDictionarySectionDisplayTests: XCTestCase {
    func testSystemResultsExpandInPlaceWithFormattedAndPlainTextEntries() throws {
        var content = makeContent()
        let english = SystemDictionary(id: "english", name: "English", sourceLanguages: ["en"])
        let bilingual = SystemDictionary(id: "bilingual", name: "English–Chinese", sourceLanguages: ["en", "zh-Hans"])
        let formatted = try XCTUnwrap(SystemDictionaryEntry.parse("<entry><span class=\"hw\">bird</span><p>definition</p></entry>"))
        content.replaceSystemDictionaryResults([
            SystemDictionaryMatch(dictionary: english, definition: "a warm-blooded vertebrate", formattedEntries: [formatted]),
            SystemDictionaryMatch(dictionary: bilingual, definition: "鸟 niǎo"),
        ])
        XCTAssertEqual(content.dictionarySections.map(\.id), ["google", "system:english", "system:bilingual", "youdao"])
        XCTAssertEqual(content.dictionarySections[1].systemDictionaryEntries, [formatted])
        XCTAssertTrue(content.dictionarySections[2].systemDictionaryEntries.isEmpty)
        XCTAssertEqual(content.dictionaryEntries.compactMap { $0.definitions.first?.meaning }, ["a warm-blooded vertebrate", "鸟 niǎo"])
        XCTAssertTrue(content.dictionaryEntries.allSatisfy { $0.definitions.first?.translation == nil })
    }

    func testEmptySystemResultRemovesOnlyItsPlaceholder() {
        var content = makeContent()
        content.replaceSystemDictionaryResults([])
        XCTAssertEqual(content.dictionarySections.map(\.id), ["google", "youdao"])
    }

    private func makeContent() -> OverlayContent {
        OverlayContent(
            word: "bird",
            phonetic: nil,
            dictionarySections: [
                OverlayDictionarySection(sourceType: .google, state: .loading),
                OverlayDictionarySection(sourceType: .system, state: .loading),
                OverlayDictionarySection(sourceType: .youdao, state: .loading),
            ]
        )
    }
}
