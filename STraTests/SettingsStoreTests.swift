import AppKit
import SwiftUI
import SwiftData
import XCTest
@testable import STra

@MainActor
final class LookupLanguagePairTests: XCTestCase {
    func testFixedLanguagePairPreservesIdentifiers() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "ja")

        XCTAssertEqual(pair.sourceIdentifier, "en")
        XCTAssertEqual(pair.targetIdentifier, "ja")
    }

    func testSameLanguageDetection() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "en")
        XCTAssertTrue(pair.isSameLanguage)
    }

    func testDifferentLanguageDetection() {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: "en", targetIdentifier: "zh-Hans")
        XCTAssertFalse(pair.isSameLanguage)
    }
}

@MainActor
final class SettingsStoreMigrationTests: XCTestCase {
    func testLegacyAutoCleanupIsDisabledOnceWithoutChangingLimits() throws {
        for oldValue in [true, false] {
            let suite = "AutoCleanupMigration.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set(oldValue, forKey: AppSettingKey.learningAutoCleanup)
            defaults.set(1234, forKey: AppSettingKey.learningMaxRecords)
            defaults.set(45, forKey: AppSettingKey.learningCleanupDays)

            let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

            XCTAssertFalse(settings.learningAutoCleanup)
            XCTAssertFalse(defaults.bool(forKey: AppSettingKey.learningAutoCleanup))
            XCTAssertTrue(defaults.bool(forKey: AppSettingKey.learningAutoCleanupOptInMigrated))
            XCTAssertEqual(settings.learningMaxRecords, 1234)
            XCTAssertEqual(settings.learningCleanupDays, 45)
        }
    }

    func testFreshInstallRequiresOptInAndPreservesLaterChoices() throws {
        let suite = "AutoCleanupOptIn.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertFalse(settings.learningAutoCleanup)

        settings.learningAutoCleanup = true
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(restored.learningAutoCleanup)
        restored.learningAutoCleanup = false
        XCTAssertFalse(SettingsStore(defaults: defaults, loginItemStatus: false).learningAutoCleanup)
    }

    private let testKeys: [String] = [
        AppSettingKey.playPronunciation,
        AppSettingKey.playWordPronunciation,
        AppSettingKey.playSentencePronunciation,
        AppSettingKey.copyWord,
        AppSettingKey.copySentence,
        AppSettingKey.launchAtLogin,
        AppSettingKey.showMenuBarIcon,
        AppSettingKey.menuBarIconStyle,
        AppSettingKey.showDockIcon,
        AppSettingKey.singleKey,
        AppSettingKey.hotkey,
        AppSettingKey.regionHotkey,
        AppSettingKey.sourceLanguage,
        AppSettingKey.targetLanguage,
        AppSettingKey.ocrPreferredLanguages,
        AppSettingKey.selectedSystemDictionaryIDs,
        AppSettingKey.youdaoChineseTargets,
        AppSettingKey.googleDictionaryTarget,
        AppSettingKey.bidirectionalTranslationEnabled,
        AppSettingKey.debugShowOcrRegion,
        AppSettingKey.ttsProvider,
        AppSettingKey.wordTTSProvider,
        AppSettingKey.sentenceTTSProvider,
        AppSettingKey.appLanguage,
        AppSettingKey.englishAccent,
        "sentenceTranslationEnabled",
        "ocrSentenceTranslationEnabled",
        "selectedTextTranslationEnabled",
        AppSettingKey.hideOriginalTextInSentenceOverlay,
        AppSettingKey.sentenceTranslationPresentationMode,
        AppSettingKey.imageTranslationSource,
        AppSettingKey.imageTranslationSourceEnabled,
        "dictionarySources",
        "sentenceTranslationSources",
        "llmProviderConfigurations",
        "imageTranslationProviderConfigurations",
    ]

    private func makeDefaults(testName: String = #function) -> UserDefaults {
        let suiteName = "SettingsStoreMigrationTests.\(testName)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        reset(defaults)
        return defaults
    }

    override func tearDown() {
        reset(.standard)
        super.tearDown()
    }

    private func reset(_ defaults: UserDefaults) {
        for key in testKeys {
            defaults.removeObject(forKey: key)
        }
    }

    func testRetiredPronunciationProvidersMigrateToAppleAndPersist() {
        for retiredProvider in ["bing", "edge"] {
            for legacy in [false, true] {
                let defaults = makeDefaults()
                if legacy {
                    defaults.set(retiredProvider, forKey: AppSettingKey.ttsProvider)
                } else {
                    defaults.set(retiredProvider, forKey: AppSettingKey.wordTTSProvider)
                    defaults.set(retiredProvider, forKey: AppSettingKey.sentenceTTSProvider)
                }
                let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
                XCTAssertEqual(settings.wordTTSProvider, .apple)
                XCTAssertEqual(settings.sentenceTTSProvider, .apple)
                XCTAssertEqual(defaults.string(forKey: AppSettingKey.wordTTSProvider), "apple")
                XCTAssertEqual(defaults.string(forKey: AppSettingKey.sentenceTTSProvider), "apple")
                let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
                XCTAssertEqual(restored.wordTTSProvider, .apple)
                XCTAssertEqual(restored.sentenceTTSProvider, .apple)
            }
        }
    }

    func testAutomaticSourceDefaultsAndPreservesExistingLanguagePreferences() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(settings.sourceLanguage, "auto")
        XCTAssertEqual(SettingsStore(defaults: defaults, loginItemStatus: false).sourceLanguage, "auto")

        for source in ["en", "fr", "ja"] {
            settings.sourceLanguage = source
            settings.targetLanguage = "zh-Hant"
            settings.bidirectionalTranslationEnabled = true
            let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
            XCTAssertEqual(restored.sourceLanguage, source)
            XCTAssertEqual(restored.targetLanguage, "zh-Hant")
            XCTAssertTrue(restored.bidirectionalTranslationEnabled)
        }
    }

    func testRetiredPronunciationProviderDoesNotResetOtherPronunciationSettings() {
        for remainingProvider in TTSProvider.allCases {
            for retiredKey in [AppSettingKey.wordTTSProvider, AppSettingKey.sentenceTTSProvider] {
                let defaults = makeDefaults()
                defaults.set(remainingProvider.rawValue, forKey: AppSettingKey.wordTTSProvider)
                defaults.set(remainingProvider.rawValue, forKey: AppSettingKey.sentenceTTSProvider)
                defaults.set("bing", forKey: retiredKey)
                defaults.set("en-GB", forKey: AppSettingKey.englishAccent)
                defaults.set(false, forKey: AppSettingKey.playWordPronunciation)
                defaults.set(true, forKey: AppSettingKey.playSentencePronunciation)
                let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
                XCTAssertEqual(settings.wordTTSProvider, retiredKey == AppSettingKey.wordTTSProvider ? .apple : remainingProvider)
                XCTAssertEqual(settings.sentenceTTSProvider, retiredKey == AppSettingKey.sentenceTTSProvider ? .apple : remainingProvider)
                XCTAssertEqual(settings.englishAccent, .british)
                XCTAssertFalse(settings.playWordPronunciation)
                XCTAssertTrue(settings.playSentencePronunciation)
            }
        }
    }

    func testSystemDictionarySelectionStartsEmptyAndPersistsWhenDisabled() throws {
        let defaults = makeDefaults()
        let store = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(store.selectedSystemDictionaryIDs.isEmpty)
        let system = try XCTUnwrap(store.dictionarySources.firstIndex { $0.type == .system })
        store.dictionarySources[system].isEnabled = true
        store.selectedSystemDictionaryIDs = ["installed", "temporarily-unavailable"]
        XCTAssertEqual(store.activeSystemDictionaryIDs, store.selectedSystemDictionaryIDs)

        store.dictionarySources[system].isEnabled = false
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(restored.activeSystemDictionaryIDs.isEmpty)
        XCTAssertEqual(restored.selectedSystemDictionaryIDs, ["installed", "temporarily-unavailable"])

        let restoredSystem = try XCTUnwrap(restored.dictionarySources.firstIndex { $0.type == .system })
        restored.dictionarySources[restoredSystem].isEnabled = true
        XCTAssertEqual(restored.activeSystemDictionaryIDs, ["installed", "temporarily-unavailable"])
        restored.selectedSystemDictionaryIDs.removeAll()
        XCTAssertTrue(SettingsStore(defaults: defaults, loginItemStatus: false).activeSystemDictionaryIDs.isEmpty)
    }

    func testYoudaoTargetsPersistAndIgnoreTheSentenceLanguagePair() throws {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let index = try XCTUnwrap(settings.dictionarySources.firstIndex { $0.type == .youdao })
        XCTAssertTrue(settings.youdaoChineseTargets.isEmpty)
        XCTAssertTrue(settings.youdaoDictionaryRoutes(for: "bird", language: "en").isEmpty)

        settings.dictionarySources[index].isEnabled = true
        XCTAssertTrue(settings.youdaoDictionaryRoutes(for: "图书馆", language: "zh-Hans").isEmpty)
        settings.youdaoChineseTargets = [.japanese, .french]
        let expected = [
            YoudaoDictionaryRoute(mode: .japanese, fromChinese: true),
            YoudaoDictionaryRoute(mode: .french, fromChinese: true),
        ]
        XCTAssertEqual(settings.youdaoDictionaryRoutes(for: "图书馆", language: "zh-Hans"), expected)

        settings.sourceLanguage = "ko"
        settings.targetLanguage = "en"
        settings.bidirectionalTranslationEnabled = false
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(restored.youdaoChineseTargets, [.japanese, .french])
        XCTAssertEqual(restored.youdaoDictionaryRoutes(for: "图书馆", language: "zh-Hans"), expected)
        XCTAssertEqual(restored.youdaoDictionaryRoutes(for: "bird", language: "en"), [
            YoudaoDictionaryRoute(mode: .english, fromChinese: false),
        ])

        restored.dictionarySources[index].isEnabled = false
        XCTAssertTrue(restored.youdaoDictionaryRoutes(for: "图书馆", language: "zh-Hans").isEmpty)
        XCTAssertEqual(restored.youdaoChineseTargets, [.japanese, .french])
    }

    func testGoogleTargetIsIndependentAndPersistsWhenDisabled() throws {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let googleIndex = try XCTUnwrap(settings.dictionarySources.firstIndex { $0.type == .google })
        settings.dictionarySources[googleIndex].isEnabled = true
        XCTAssertNil(settings.activeGoogleDictionaryTarget)

        settings.googleDictionaryTarget = .traditionalChinese
        settings.sourceLanguage = "ko"
        settings.targetLanguage = "ja"
        settings.bidirectionalTranslationEnabled = false
        XCTAssertEqual(settings.activeGoogleDictionaryTarget, .traditionalChinese)

        settings.dictionarySources[googleIndex].isEnabled = false
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(restored.googleDictionaryTarget, .traditionalChinese)
        XCTAssertNil(restored.activeGoogleDictionaryTarget)

        restored.dictionarySources[googleIndex].isEnabled = true
        XCTAssertEqual(restored.activeGoogleDictionaryTarget, .traditionalChinese)
    }

    func testFreeDictionaryRequiresEnabledSwitchAndEnglishOCRRegardlessOfSentenceSettings() throws {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        let index = try XCTUnwrap(settings.dictionarySources.firstIndex { $0.type == .freeDictionaryAPI })
        XCTAssertFalse(settings.shouldLookupFreeDictionary(language: "en"))
        settings.dictionarySources[index].isEnabled = true
        XCTAssertTrue(settings.shouldLookupFreeDictionary(language: "en"))
        XCTAssertFalse(settings.shouldLookupFreeDictionary(language: "zh-Hans"))
        XCTAssertFalse(settings.shouldLookupFreeDictionary(language: "fr"))
        XCTAssertFalse(settings.shouldLookupFreeDictionary(language: nil))

        settings.sourceLanguage = "ko"
        settings.targetLanguage = "ja"
        settings.bidirectionalTranslationEnabled = false
        XCTAssertTrue(settings.shouldLookupFreeDictionary(language: "en"))
        settings.targetLanguage = "en"
        settings.bidirectionalTranslationEnabled = true
        XCTAssertTrue(settings.shouldLookupFreeDictionary(language: "en"))
        XCTAssertFalse(settings.shouldLookupFreeDictionary(language: "ko"))
        settings.dictionarySources[index].isEnabled = false
        XCTAssertFalse(settings.shouldLookupFreeDictionary(language: "en"))
    }

    func testDefaultDictionarySources() {
        let sources = SettingsStore.defaultDictionarySources()

        XCTAssertEqual(
            sources.map(\.type),
            [.system, .youdao, .google, .freeDictionaryAPI]
        )
        XCTAssertTrue(sources.contains { $0.type == .system && $0.isEnabled })
        XCTAssertFalse(sources.contains { $0.type == .youdao && $0.isEnabled })
        XCTAssertFalse(sources.contains { $0.type == .google && $0.isEnabled })
        XCTAssertFalse(sources.contains { $0.type == .freeDictionaryAPI && $0.isEnabled })
    }

    func testLegacyECDICTSettingIsRemovedWithoutResettingOtherSources() throws {
        let defaults = makeDefaults()
        let googleID = UUID()
        let systemID = UUID()
        let freeID = UUID()
        defaults.set(try JSONSerialization.data(withJSONObject: [
            ["id": googleID.uuidString, "name": "Google Dictionary", "type": "google", "isEnabled": true],
            ["id": UUID().uuidString, "name": "Advanced Dictionary", "type": "ecdict", "isEnabled": true],
            ["id": systemID.uuidString, "name": "System Dictionary", "type": "system", "isEnabled": false],
            ["id": freeID.uuidString, "name": "Free Dictionary API", "type": "freeDictionaryAPI", "isEnabled": true],
        ]), forKey: "dictionarySources")
        defaults.set(["com.apple.dictionary.NOAD"], forKey: AppSettingKey.selectedSystemDictionaryIDs)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let sources = settings.dictionarySources
        XCTAssertEqual(sources.map(\.type), [.google, .system, .freeDictionaryAPI, .youdao])
        XCTAssertEqual(Array(sources.prefix(3).map(\.id)), [googleID, systemID, freeID])
        XCTAssertEqual(sources.map(\.isEnabled), [true, false, true, false])
        XCTAssertEqual(settings.selectedSystemDictionaryIDs, ["com.apple.dictionary.NOAD"])

        let persisted = try XCTUnwrap(defaults.data(forKey: "dictionarySources"))
        XCTAssertEqual(try JSONDecoder().decode([DictionarySource].self, from: persisted), sources)
    }

    func testSentenceTranslationSourceMigrationAppendsLLMProvidersDisabled() {
        let existing: [SentenceTranslationSource] = [
            SentenceTranslationSource(id: UUID(), type: .native, isEnabled: true),
            SentenceTranslationSource(id: UUID(), type: .google, isEnabled: true),
        ]

        let migrated = SettingsStore.migrateSentenceTranslationSources(existing)

        XCTAssertEqual(migrated.prefix(2).map(\.type), [.native, .google])
        XCTAssertTrue(migrated[0].isEnabled)
        XCTAssertTrue(migrated[1].isEnabled)
        XCTAssertEqual(
            migrated.filter { $0.type.isLLMProvider }.map(\.type),
            SentenceTranslationSource.SourceType.llmProviderTypes
        )
        XCTAssertTrue(migrated.filter { $0.type.isLLMProvider }.allSatisfy { !$0.isEnabled })
    }

    func testRetiredSentenceServicesAreRemovedWithoutResettingOtherSettings() throws {
        let defaults = makeDefaults()
        let googleID = UUID()
        let openAIID = UUID()
        let storedSources: [[String: Any]] = [
            ["id": googleID.uuidString, "type": "google", "isEnabled": true],
            ["id": UUID().uuidString, "type": "bing", "isEnabled": true],
            ["id": openAIID.uuidString, "type": "openai", "isEnabled": false],
            ["id": UUID().uuidString, "type": "youdao", "isEnabled": true],
            ["id": UUID().uuidString, "type": "zhipu", "isEnabled": true],
            ["id": UUID().uuidString, "type": "native", "isEnabled": false],
        ]
        let storedConfigurations: [[String: Any]] = [
            ["provider": "zhipu", "model": "glm-custom", "baseURL": "https://api.z.ai/api/paas/v4", "zhipuRegion": "international"],
            ["provider": "openai", "model": "custom-model", "baseURL": "https://proxy.example/v1"],
        ]
        defaults.set(try JSONSerialization.data(withJSONObject: storedSources), forKey: "sentenceTranslationSources")
        defaults.set(try JSONSerialization.data(withJSONObject: storedConfigurations), forKey: "llmProviderConfigurations")

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let expectedTypes: [SentenceTranslationSource.SourceType] = [
            .google, .openAI, .native, .anthropic, .gemini, .deepSeek, .ollama, .omlx,
        ]
        XCTAssertEqual(settings.sentenceTranslationSources.map(\.type), expectedTypes)
        XCTAssertEqual(settings.sentenceTranslationSources[0].id, googleID)
        XCTAssertTrue(settings.sentenceTranslationSources[0].isEnabled)
        XCTAssertEqual(settings.sentenceTranslationSources[1].id, openAIID)
        XCTAssertTrue(settings.sentenceTranslationSources.dropFirst().allSatisfy { !$0.isEnabled })
        XCTAssertEqual(settings.llmProviderConfiguration(for: .openAI).model, "custom-model")
        XCTAssertEqual(settings.llmProviderConfiguration(for: .openAI).baseURL, "https://proxy.example/v1")
        XCTAssertEqual(settings.llmProviderConfigurations.map(\.provider), [.openAI, .anthropic, .gemini, .deepSeek, .ollama, .omlx])

        let savedSources = try JSONDecoder().decode(
            [SentenceTranslationSource].self,
            from: XCTUnwrap(defaults.data(forKey: "sentenceTranslationSources"))
        )
        let savedConfigurations = try JSONDecoder().decode(
            [LLMProviderConfiguration].self,
            from: XCTUnwrap(defaults.data(forKey: "llmProviderConfigurations"))
        )
        XCTAssertEqual(savedSources, settings.sentenceTranslationSources)
        XCTAssertEqual(savedConfigurations, settings.llmProviderConfigurations)
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(restored.sentenceTranslationSources, savedSources)
        XCTAssertEqual(restored.llmProviderConfigurations, savedConfigurations)
    }

    func testOCRTimingUsesDefaultsDespiteRetiredPreferences() {
        let defaults = makeDefaults()
        defaults.set(false, forKey: "dualOCREnabled")
        defaults.set(900, forKey: "ocrVisionPreferenceMilliseconds")
        defaults.set(4_000, forKey: "ocrVisionValidationMilliseconds")

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(settings.ocrTiming.preference, 150)
        XCTAssertEqual(settings.ocrTiming.validation, 1_000)
    }

    func testDefaultSentenceServicesExcludeRetiredProviders() {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        XCTAssertEqual(settings.sentenceTranslationSources.map(\.type), [
            .native, .google, .openAI, .anthropic, .gemini, .deepSeek, .ollama, .omlx,
        ])
    }

    func testDefaultLLMProviderConfigurations() {
        let configurations = SettingsStore.defaultLLMProviderConfigurations()

        XCTAssertEqual(
            configurations.map(\.provider),
            SentenceTranslationSource.SourceType.llmProviderTypes
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .openAI }?.baseURL,
            "https://api.openai.com/v1"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .anthropic }?.model,
            "claude-haiku-4-5"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .gemini }?.model,
            "gemini-3.5-flash"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .deepSeek }?.model,
            "deepseek-v4-flash"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .ollama }?.baseURL,
            "http://localhost:11434/v1"
        )
        XCTAssertEqual(
            configurations.first { $0.provider == .omlx }?.baseURL,
            "http://localhost:8000/v1"
        )
    }

    func testLLMProviderConfigurationMigrationPreservesCustomValuesAndFillsMissingProviders() {
        let existing = [
            LLMProviderConfiguration(
                provider: .openAI,
                model: "custom-model",
                baseURL: "https://proxy.example/v1"
            ),
        ]

        let migrated = SettingsStore.migrateLLMProviderConfigurations(existing)

        XCTAssertEqual(
            migrated.map(\.provider),
            SentenceTranslationSource.SourceType.llmProviderTypes
        )
        XCTAssertEqual(migrated.first { $0.provider == .openAI }?.model, "custom-model")
        XCTAssertEqual(migrated.first { $0.provider == .openAI }?.baseURL, "https://proxy.example/v1")
        XCTAssertEqual(migrated.first { $0.provider == .gemini }?.baseURL, "https://generativelanguage.googleapis.com/v1beta")
    }

    func testTranslationEntrypointsIgnoreRetiredDisabledPreferences() {
        let defaults = makeDefaults()
        for key in ["sentenceTranslationEnabled", "ocrSentenceTranslationEnabled", "selectedTextTranslationEnabled"] {
            defaults.set(false, forKey: key)
        }
        defaults.set("cursorParagraph", forKey: "doubleTapSentenceTranslationMode")
        defaults.set(false, forKey: AppSettingKey.selectedTextClipboardFallback)
        defaults.set(false, forKey: AppSettingKey.hideOriginalTextInSentenceOverlay)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(settings.ocrSentenceTranslationEnabled)
        XCTAssertTrue(settings.selectedTextTranslationEnabled)
        XCTAssertFalse(settings.selectedTextClipboardFallback)
        XCTAssertFalse(settings.hideOriginalTextInSentenceOverlay)

        settings.selectedTextClipboardFallback = true
        settings.hideOriginalTextInSentenceOverlay = true
        settings.regionHotkey = .modifier(.leftShift)
        let restored = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertTrue(restored.ocrSentenceTranslationEnabled)
        XCTAssertTrue(restored.selectedTextTranslationEnabled)
        XCTAssertTrue(restored.selectedTextClipboardFallback)
        XCTAssertTrue(restored.hideOriginalTextInSentenceOverlay)
        XCTAssertEqual(restored.regionHotkey, .modifier(.leftShift))
    }

    func testTranslationEntrypointsAreEnabledByDefault() {
        let settings = SettingsStore(defaults: makeDefaults(), loginItemStatus: false)
        XCTAssertTrue(settings.ocrSentenceTranslationEnabled)
        XCTAssertTrue(settings.selectedTextTranslationEnabled)
    }

    func testBidirectionalTranslationDefaultsToEnabled() {
        let defaults = makeDefaults()

        let isEnabled = SettingsStore.loadBidirectionalTranslationEnabled(defaults: defaults)

        XCTAssertTrue(isEnabled)
    }

    func testMenuBarIconStyleDefaultsToAuto() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.menuBarIconStyle, .auto)
        XCTAssertEqual(defaults.string(forKey: AppSettingKey.menuBarIconStyle), MenuBarIconStyle.auto.rawValue)
    }

    func testLoadsPersistedMenuBarIconStyle() {
        let defaults = makeDefaults()
        defaults.set(MenuBarIconStyle.black.rawValue, forKey: AppSettingKey.menuBarIconStyle)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.menuBarIconStyle, .black)
    }

    func testLoadsPersistedBidirectionalTranslationSetting() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: AppSettingKey.bidirectionalTranslationEnabled)

        let isEnabled = SettingsStore.loadBidirectionalTranslationEnabled(defaults: defaults)
        XCTAssertTrue(isEnabled)
    }

    func testHideOriginalTextInSentenceOverlayDefaultsToEnabled() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.hideOriginalTextInSentenceOverlay)
        XCTAssertEqual(
            defaults.object(forKey: AppSettingKey.hideOriginalTextInSentenceOverlay) as? Bool,
            true
        )
    }

    func testLoadsPersistedHideOriginalTextInSentenceOverlaySetting() {
        let defaults = makeDefaults()
        defaults.set(true, forKey: AppSettingKey.hideOriginalTextInSentenceOverlay)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertTrue(settings.hideOriginalTextInSentenceOverlay)
    }

    func testSentenceTranslationPresentationModeDefaultsToOverlayPanel() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.sentenceTranslationPresentationMode, .overlayPanel)
        XCTAssertEqual(
            defaults.string(forKey: AppSettingKey.sentenceTranslationPresentationMode),
            SentenceTranslationPresentationMode.overlayPanel.rawValue
        )
    }

    func testLegacyInPlacePresentationMigratesToOverlayPanel() {
        let defaults = makeDefaults()
        defaults.set("inPlace", forKey: AppSettingKey.sentenceTranslationPresentationMode)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.sentenceTranslationPresentationMode, .overlayPanel)
        XCTAssertEqual(defaults.string(forKey: AppSettingKey.sentenceTranslationPresentationMode), "overlayPanel")
    }

    func testLoadsPersistedImageTranslationPresentation() {
        let defaults = makeDefaults()
        defaults.set("imageTranslation", forKey: AppSettingKey.sentenceTranslationPresentationMode)
        defaults.set(true, forKey: AppSettingKey.imageTranslationSourceEnabled)

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.sentenceTranslationPresentationMode, .imageTranslation)
        XCTAssertEqual(settings.imageTranslationSource.provider, .baidu)
        XCTAssertTrue(settings.imageTranslationSource.isEnabled)
    }

    func testSentenceTranslationPresentationModeIncludesImageTranslation() {
        let localizationManager = LocalizationManager.shared
        localizationManager.setLanguage(.english)
        defer { localizationManager.setLanguage(.system) }

        XCTAssertTrue(SentenceTranslationPresentationMode.allCases.contains(.imageTranslation))
        XCTAssertEqual(SentenceTranslationPresentationMode.imageTranslation.displayName, "Image Translation")
    }

    func testImageTranslationSourceDefaultsToDisabledBaidu() {
        let defaults = makeDefaults()

        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.imageTranslationSource.provider, .baidu)
        XCTAssertFalse(settings.imageTranslationSource.isEnabled)
        XCTAssertEqual(
            defaults.string(forKey: AppSettingKey.imageTranslationSource),
            ImageTranslationProvider.baidu.rawValue
        )
    }

    func testDefaultImageTranslationProviderConfigurations() {
        let configurations = SettingsStore.defaultImageTranslationProviderConfigurations()

        XCTAssertEqual(configurations.map(\.provider), ImageTranslationProvider.allCases)
        XCTAssertEqual(
            configurations.first { $0.provider == .baidu }?.endpoint,
            "https://fanyi-api.baidu.com/ait/api/picture/translate"
        )
    }

    func testImageTranslationProviderConfigurationMigrationPreservesCustomEndpoint() {
        let existing = [
            ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "custom-appid",
                endpoint: "https://proxy.example/picture"
            ),
        ]

        let migrated = SettingsStore.migrateImageTranslationProviderConfigurations(existing)

        XCTAssertEqual(migrated.map(\.provider), ImageTranslationProvider.allCases)
        XCTAssertEqual(migrated.first { $0.provider == .baidu }?.appID, "custom-appid")
        XCTAssertEqual(migrated.first { $0.provider == .baidu }?.endpoint, "https://proxy.example/picture")
    }

    func testImageTranslationProviderConfigurationMigrationUpgradesDeprecatedBaiduEndpoint() {
        let existing = [
            ImageTranslationProviderConfiguration(
                provider: .baidu,
                appID: "existing-appid",
                endpoint: "https://fanyi-api.baidu.com/api/trans/sdk/picture"
            ),
        ]

        let migrated = SettingsStore.migrateImageTranslationProviderConfigurations(existing)

        XCTAssertEqual(migrated.first { $0.provider == .baidu }?.appID, "existing-appid")
        XCTAssertEqual(
            migrated.first { $0.provider == .baidu }?.endpoint,
            "https://fanyi-api.baidu.com/ait/api/picture/translate"
        )
    }

    func testDefaultHotkeysAreOptionSAndOptionA() {
        let defaults = makeDefaults()
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)

        XCTAssertEqual(settings.hotkey, .key(code: 1, modifiers: NSEvent.ModifierFlags.option.rawValue))
        XCTAssertEqual(settings.regionHotkey, .key(code: 0, modifiers: NSEvent.ModifierFlags.option.rawValue))

        let reloaded = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(reloaded.hotkey, settings.hotkey)
        XCTAssertEqual(reloaded.regionHotkey, settings.regionHotkey)
    }

    func testOCRPreferencesPersistInOrderIndependentlyOfTranslationLanguages() {
        let defaults = makeDefaults()
        defaults.set("fr", forKey: AppSettingKey.sourceLanguage)
        defaults.set("de", forKey: AppSettingKey.targetLanguage)
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(settings.ocrPreferredLanguages, [])

        settings.ocrPreferredLanguages = ["ja-JP", "zh-Hans", "en-US"]
        settings.ocrPreferredLanguages.swapAt(0, 2)
        settings.sourceLanguage = "es"
        settings.targetLanguage = "it"
        let reloaded = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(reloaded.ocrPreferredLanguages, ["en-US", "zh-Hans", "ja-JP"])

        reloaded.ocrPreferredLanguages.removeAll()
        XCTAssertEqual(SettingsStore(defaults: defaults, loginItemStatus: false).ocrPreferredLanguages, [])
    }

    func testMigratesLookupShortcutAndStoresRegionShortcutSeparately() {
        let defaults = makeDefaults()
        defaults.set("rightOption", forKey: AppSettingKey.singleKey)
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(settings.hotkey, .modifier(.rightOption))
        XCTAssertEqual(settings.regionHotkey, .key(code: 0, modifiers: NSEvent.ModifierFlags.option.rawValue))

        let modifiers: NSEvent.ModifierFlags = [.control, .shift, .command]
        let shortcut = HotkeyBinding.key(code: 17, modifiers: modifiers.rawValue)
        settings.hotkey = shortcut
        settings.regionHotkey = .modifier(.leftShift)

        let reloaded = SettingsStore(defaults: defaults, loginItemStatus: false)
        XCTAssertEqual(reloaded.hotkey, shortcut)
        XCTAssertEqual(reloaded.regionHotkey, .modifier(.leftShift))
    }
}

final class ParagraphRegionLoadingOverlayPolicyTests: XCTestCase {
    func testImageTranslationDoesNotShowParagraphLoadingOverlayAfterManualRegionSelection() {
        XCTAssertTrue(
            ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
                presentationMode: .overlayPanel
            )
        )
        XCTAssertFalse(
            ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
                presentationMode: .imageTranslation
            )
        )
    }
}

final class SentenceTranslationServiceSelectionTests: XCTestCase {
    func testNativeTranslationFollowsNativeSourceToggle() {
        let sources = [
            SentenceTranslationSource(id: UUID(), type: .native, isEnabled: false),
            SentenceTranslationSource(id: UUID(), type: .google, isEnabled: true),
        ]

        XCTAssertFalse(SentenceTranslationServiceSelection.isNativeTranslationEnabled(in: sources))
        XCTAssertEqual(
            SentenceTranslationServiceSelection.enabledThirdPartyServices(in: sources).map(\.type),
            [.google]
        )
    }

    func testNativeTranslationIsEnabledOnlyByEnabledNativeSource() {
        let sources = [
            SentenceTranslationSource(id: UUID(), type: .native, isEnabled: true),
            SentenceTranslationSource(id: UUID(), type: .google, isEnabled: false),
        ]

        XCTAssertTrue(SentenceTranslationServiceSelection.isNativeTranslationEnabled(in: sources))
        XCTAssertTrue(SentenceTranslationServiceSelection.enabledThirdPartyServices(in: sources).isEmpty)
    }

    func testParagraphOverlayContentCanHideNativeTranslationSection() {
        let content = ParagraphOverlayContent(
            originalText: "Hello",
            translationState: .loading,
            showsNativeTranslation: false
        )

        XCTAssertFalse(content.showsNativeTranslation)
    }
}

@MainActor
final class SelectedTextLookupRoutingTests: XCTestCase {
    func testInsideSelectionRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testAccessibilitySnapshotWithoutBoundsButKnownRangeRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: nil,
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testAccessibilitySnapshotWithoutBoundsAndUnknownRangeFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: NSNotFound, length: 11),
            bounds: nil,
            sourceAppIdentifier: "com.example.Unknown"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testMouseOutsideBoundsWithKnownRangeRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testMouseNearSelectionEdgeRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 96, y: 110),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testOversizedSelectionBoundsWithKnownRangeRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 1400, height: 700),
            sourceAppIdentifier: "com.microsoft.teams2"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testClipboardSnapshotWithoutBoundsRoutesToSelectedTextTranslation() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: NSNotFound, length: 11),
            bounds: nil,
            sourceAppIdentifier: "com.tencent.xinWeChat",
            source: .clipboard
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 260, y: 200),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .selectedTextSentence(snapshot))
    }

    func testExplicitEmptyRangeRejectsStaleTextEvenWhenMouseIsInsideBounds() {
        let snapshot = SelectedTextSnapshot(
            text: "Editor returned its current line", selectedRange: NSRange(location: 10, length: 0),
            bounds: CGRect(x: 100, y: 100, width: 300, height: 24),
            sourceAppIdentifier: "com.apple.Notes"
        )
        XCTAssertEqual(SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110), isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true, selectionSnapshot: snapshot
        ), .ocrWord)
        XCTAssertFalse(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("emptySelection"))
    }

    func testEditorWholeLineCopyIsNotAcceptedAsSelectedText() {
        XCTAssertTrue(ClipboardFallbackPolicy.isEmptySelectionCopy(
            editorMetadata: Data(#"{"version":1,"isFromEmptySelection":true}"#.utf8)
        ))
        for metadata in [nil, Data(), Data("invalid".utf8), Data("[]".utf8),
                         Data(#"{"isFromEmptySelection":false}"#.utf8),
                         Data(#"{"other":true}"#.utf8)] as [Data?] {
            XCTAssertFalse(ClipboardFallbackPolicy.isEmptySelectionCopy(editorMetadata: metadata))
        }
    }

    func testClipboardFallbackRequiresPasteboardChange() {
        XCTAssertFalse(
            ClipboardFallbackPolicy.shouldReadCopiedText(
                originalChangeCount: 12,
                currentChangeCount: 12
            )
        )
        XCTAssertTrue(
            ClipboardFallbackPolicy.shouldReadCopiedText(
                originalChangeCount: 12,
                currentChangeCount: 13
            )
        )
    }

    func testClipboardFallbackCanRecoverGeometricallyRejectedAccessibilitySnapshots() {
        XCTAssertTrue(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("missingBounds"))
        XCTAssertTrue(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("untrustedBounds"))
        XCTAssertTrue(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("mouseOutsideSelection"))
        XCTAssertFalse(ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection("nonMeaningfulText"))
    }

    func testInvisibleSelectedTextFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "\u{200B}\u{FFFC}",
            selectedRange: NSRange(location: 0, length: 2),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.microsoft.teams2"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testMissingAccessibilityFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: false,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }

    func testDisabledSelectedTextFeatureFallsBackToOcrWord() {
        let snapshot = SelectedTextSnapshot(
            text: "Hello world",
            selectedRange: NSRange(location: 0, length: 11),
            bounds: CGRect(x: 100, y: 100, width: 120, height: 24),
            sourceAppIdentifier: "com.apple.TextEdit"
        )

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: CGPoint(x: 140, y: 110),
            isSelectedTextTranslationEnabled: false,
            hasAccessibilityPermission: true,
            selectionSnapshot: snapshot
        )

        XCTAssertEqual(intent, .ocrWord)
    }
}

final class LearningExportServiceTests: XCTestCase {
    private struct StubRecord: LearningExportRecord {
        var exportWord: String
        var exportSourceLanguageIdentifier: String?
        var exportDefinitionText: String?
        var exportLookupCount: Int
        var exportReviewStage: Int
        var exportIsMastered: Bool
    }

    func testExportRowCanBeBuiltFromRecord() {
        let record = StubRecord(
            exportWord: "apple",
            exportSourceLanguageIdentifier: "en",
            exportDefinitionText: "n. 苹果",
            exportLookupCount: 4,
            exportReviewStage: 2,
            exportIsMastered: false
        )

        let row = LearningExportRow(record: record)

        XCTAssertEqual(row.word, "apple")
        XCTAssertEqual(row.sourceLanguageName, LocalizationManager.shared.locale.localizedString(forIdentifier: "en"))
        XCTAssertEqual(row.definitionText, "n. 苹果")
        XCTAssertEqual(row.lookupCount, 4)
        XCTAssertEqual(row.reviewStage, 2)
        XCTAssertFalse(row.isMastered)
    }

    func testAnkiTSVExportEscapesTabsAndNewlines() {
        let rows = [
            LearningExportRow(
                word: "hello",
                sourceLanguageName: "English",
                definitionText: "int. 你好\nused as a greeting\twith tab",
                lookupCount: 3,
                reviewStage: 1,
                isMastered: false
            ),
        ]

        let output = LearningExportService.export(rows: rows, format: .ankiTSV)

        XCTAssertEqual(
            output,
            "Word\tLanguage\tDefinition\tLookup Count\tReview Stage\tMastered\nhello\tEnglish\tint. 你好<br>used as a greeting with tab\t3\t1\tfalse\n"
        )
    }

    func testPlainTextExportWritesOneWordPerLine() {
        let rows = [
            LearningExportRow(
                word: "apple",
                sourceLanguageName: "English",
                definitionText: "n. apple",
                lookupCount: 3,
                reviewStage: 1,
                isMastered: false
            ),
            LearningExportRow(
                word: "banana",
                sourceLanguageName: "English",
                definitionText: "n. banana",
                lookupCount: 1,
                reviewStage: 0,
                isMastered: false
            ),
        ]

        let output = LearningExportService.export(rows: rows, format: .plainText)

        XCTAssertEqual(output, "apple\nbanana\n")
    }

    func testCSVExportQuotesCommaQuoteAndNewline() {
        let rows = [
            LearningExportRow(
                word: "quote",
                sourceLanguageName: "English",
                definitionText: "say, \"hello\"\nagain",
                lookupCount: 2,
                reviewStage: 0,
                isMastered: true
            ),
        ]

        let output = LearningExportService.export(rows: rows, format: .csv)

        XCTAssertEqual(
            output,
            "Word,Language,Definition,Lookup Count,Review Stage,Mastered\nquote,English,\"say, \"\"hello\"\"\nagain\",2,0,true\n"
        )
    }
}

final class OnlineDictionaryServiceTests: XCTestCase {
    func testGoogleResponseErrorDetectsBlockedHtmlPage() {
        let html = #"""
        <html>
        <body>
        Our systems have detected unusual traffic from your computer network.
        Please try your request again later.
        </body>
        </html>
        """#

        let error = OnlineDictionaryService.googleResponseError(
            data: Data(html.utf8),
            mimeType: "text/html"
        )

        XCTAssertEqual(error, .blockedByGoogle)
    }

    func testGoogleResponseErrorIgnoresJsonPayload() {
        let data = Data(
            #"""
            {
              "sentences": [{ "trans": "host" }]
            }
            """#.utf8
        )

        let error = OnlineDictionaryService.googleResponseError(
            data: data,
            mimeType: "application/json"
        )

        XCTAssertNil(error)
    }

    func testGoogleResponseParsesGroupedDefinitions() {
        let data = Data(
            #"""
            {
              "sentences": [{ "trans": "苹果", "orig": "apple" }],
              "dict": [
                {
                  "pos": "noun",
                  "terms": ["苹果", "苹"]
                }
              ],
              "definitions": [
                {
                  "pos": "noun",
                  "entry": [
                    {
                      "gloss": "the round fruit of a tree",
                      "definition_id": "def-1"
                    }
                  ]
                }
              ],
              "examples": {
                "example": [
                  {
                    "text": "an <b>apple</b> pie",
                    "definition_id": "def-1"
                  }
                ]
              }
            }
            """#.utf8
        )

        let direction = GoogleDictionaryLookup(detectedLanguage: "en", target: .simplifiedChinese)!
        let result = OnlineDictionaryService.parseGoogleResponse(data, word: "apple", direction: direction)
        let entry = result?.entry
        XCTAssertNil(result?.plainTranslation)

        XCTAssertEqual(entry?.source, .googleTranslate)
        XCTAssertEqual(entry?.definitions.count, 1)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "noun")
        XCTAssertEqual(entry?.definitions.first?.translation, "苹果；苹")
        XCTAssertEqual(entry?.definitions.first?.examples, ["an apple pie"])
    }

    func testFreeDictionaryRequestReturnsOriginalEnglishEntry() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FreeDictionaryURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let service = OnlineDictionaryService(session: session)

        let entry = await service.lookupFreeDictionary("  Apple! ")
        XCTAssertEqual(entry?.source, .freeDictionaryAPI)
        XCTAssertEqual(entry?.phonetic, "/ˈæpəl/")
        XCTAssertEqual(entry?.definitions.count, 1)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "noun")
        XCTAssertEqual(entry?.definitions.first?.meaning, "A fruit.")
        XCTAssertNil(entry?.definitions.first?.translation)
        XCTAssertEqual(entry?.definitions.first?.examples, ["She ate an apple."])
        XCTAssertEqual(entry?.synonyms, ["pome"])

        let missing = await service.lookupFreeDictionary("missing")
        let unavailable = await service.lookupFreeDictionary("unavailable")
        XCTAssertNil(missing)
        XCTAssertNil(unavailable)
    }

    func testYoudaoHTMLParsesChineseGlossesAndPhonetics() {
        let html = #"""
        <div id="ec" class="trans-container ec ">
            <h2>
                <div>
                    <span>英<span class="phonetic">[wɜːd]</span></span>
                    <span>美<span class="phonetic">[wɜːrd]</span></span>
                </div>
            </h2>
            <ul>
                <li>n. 字，词，单词</li>
                <li>v. 措辞，用词</li>
            </ul>
        </div>
        """#

        let entry = OnlineDictionaryService.parseYoudaoHTML(html, word: "word", route: .init(mode: .english, fromChinese: false))

        XCTAssertEqual(entry?.source, .youdaoDictionary)
        XCTAssertEqual(entry?.phonetic, "英 [wɜːd] 美 [wɜːrd]")
        XCTAssertEqual(entry?.definitions.count, 2)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "n")
        XCTAssertEqual(entry?.definitions.first?.translation, "字，词，单词")
        XCTAssertEqual(entry?.definitions.last?.partOfSpeech, "v")
        XCTAssertEqual(entry?.definitions.last?.translation, "措辞，用词")
    }

    func testYoudaoHTMLParsesBracketedChinesePartOfSpeech() {
        let html = #"""
        <div id="ec" class="trans-container ec ">
            <ul>
                <li>【名】(Even)（美、挪）埃旺（人名）</li>
            </ul>
        </div>
        """#

        let entry = OnlineDictionaryService.parseYoudaoHTML(html, word: "even", route: .init(mode: .english, fromChinese: false))

        XCTAssertEqual(entry?.definitions.count, 1)
        XCTAssertEqual(entry?.definitions.first?.partOfSpeech, "n")
        XCTAssertEqual(entry?.definitions.first?.translation, "(Even)（美、挪）埃旺（人名）")
    }
}

final class YoudaoDictionaryRouteTests: XCTestCase {
    func testUsesOnlyCompatibleDirectionsForUncertainWords() {
        XCTAssertEqual(YoudaoDictionaryRoute.candidates(word: "chat", language: nil, chineseTargets: []), [
            .init(mode: .english, fromChinese: false), .init(mode: .french, fromChinese: false),
        ])
        XCTAssertEqual(YoudaoDictionaryRoute.candidates(word: "猫", language: nil, chineseTargets: [.japanese]), [
            .init(mode: .japanese, fromChinese: true), .init(mode: .japanese, fromChinese: false),
        ])
        XCTAssertEqual(YoudaoDictionaryRoute.candidates(word: "ねこ", language: nil, chineseTargets: [.english]), [
            .init(mode: .japanese, fromChinese: false),
        ])
        XCTAssertEqual(YoudaoDictionaryRoute.candidates(word: "고양이", language: nil, chineseTargets: []), [
            .init(mode: .korean, fromChinese: false),
        ])
        XCTAssertTrue(YoudaoDictionaryRoute.candidates(word: "gato", language: "es", chineseTargets: []).isEmpty)
        XCTAssertTrue(YoudaoDictionaryRoute.candidates(word: "птица", language: nil, chineseTargets: []).isEmpty)
    }

    func testBasicDefinitionsForAllEightDirections() {
        let cases: [(YoudaoDictionaryRoute.Mode, Bool, String, String, String)] = [
            (.english, false, "ec", "<li>n. 鸟</li>", "鸟"),
            (.english, true, "ce", "<a href='link:bird'>bird</a> ; <a href='link:fowl'>fowl</a>", "bird"),
            (.japanese, false, "jc", "<li class='mcols-layout'><div><p>猫</p></div></li>", "猫"),
            (.japanese, true, "cj", "<li class='mcols-layout'><p>図書館</p></li>", "図書館"),
            (.korean, false, "kc", "<li class='mcols-layout'><div><p>猫咪</p></div></li>", "猫咪"),
            (.korean, true, "ck", "<li class='mcols-layout'><p>도서관</p></li>", "도서관"),
            (.french, false, "fc", "<li>n. 猫科</li>", "猫科"),
            (.french, true, "cf", "<li><a href='link:word'>bibliothèque</a></li>", "bibliothèque"),
        ]

        for (mode, fromChinese, section, item, expected) in cases {
            let html = "<div id='\(section)'><ul>\(item)<li class='secondary mcols-layout'>example</li></ul></div>"
            let route = YoudaoDictionaryRoute(mode: mode, fromChinese: fromChinese)
            let entry = OnlineDictionaryService.parseYoudaoHTML(html, word: "sample", route: route)
            XCTAssertEqual(entry?.definitions.first?.translation, expected, section)
            XCTAssertFalse(entry?.definitions.contains { $0.translation == "example" } ?? true, section)
            XCTAssertNil(OnlineDictionaryService.parseYoudaoHTML(
                html, word: "sample", route: .init(mode: mode, fromChinese: !fromChinese)
            ), section)
        }
    }

    @MainActor
    func testYoudaoRequestSendsOnlyTheWordAndModeAndToleratesNetworkFailure() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [YoudaoDictionaryURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let service = OnlineDictionaryService(session: session)

        async let english = service.lookupYoudao("chat", mode: .english)
        async let french = service.lookupYoudao("chat", mode: .french)
        let (englishHTML, frenchHTML) = await (english, french)
        XCTAssertEqual(englishHTML.flatMap {
            OnlineDictionaryService.parseYoudaoHTML($0, word: "chat", route: .init(mode: .english, fromChinese: false))
        }?.definitions.first?.translation, "聊天")
        XCTAssertNil(frenchHTML)

        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await service.lookupYoudao("chat", mode: .english)
        }.value
        XCTAssertNil(cancelled)
    }

    func testMissingBasicGlossDoesNotReadOtherSections() {
        let html = "<div id='cj'><div></div></div><div id='web_trans'><ul><li>鳥</li></ul></div>"
        XCTAssertNil(OnlineDictionaryService.parseYoudaoHTML(
            html, word: "鸟", route: .init(mode: .japanese, fromChinese: true)
        ))
    }
}

private final class YoudaoDictionaryURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "m.youdao.com", url.path == "/dict",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.count == 2,
              query.contains(URLQueryItem(name: "q", value: "chat")),
              query.contains(URLQueryItem(name: "le", value: "eng")),
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("<div id='ec'><ul><li>v. 聊天</li></ul></div>".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class FreeDictionaryURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        XCTAssertEqual(url.host, "api.dictionaryapi.dev")
        XCTAssertNil(url.query)

        let status: Int
        let body: String
        switch url.path {
        case "/api/v2/entries/en/apple":
            status = 200
            body = #"""
            [{"word":"apple","phonetics":[{"text":"/ˈæpəl/"}],"meanings":[
              {"partOfSpeech":"noun","synonyms":["pome"],"definitions":[
                {"definition":"A fruit.","example":"She ate an apple."}
              ]}
            ]}]
            """#
        case "/api/v2/entries/en/missing":
            status = 404
            body = #"{"title":"No Definitions Found"}"#
        case "/api/v2/entries/en/unavailable":
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        default:
            XCTFail("Unexpected free dictionary request: \(url)")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class GoogleDictionaryLookupTests: XCTestCase {
    func testKnownUnknownAndUnsupportedLanguagesHaveDistinctRouting() throws {
        XCTAssertEqual(GoogleDictionaryLanguage.allCases.count, 14)
        let known = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: "zh-Hans", target: .english))
        XCTAssertEqual(known.sourceCode, "zh-CN")
        let unknown = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: nil, target: .traditionalChinese))
        XCTAssertEqual(unknown.sourceCode, "auto")
        XCTAssertEqual(unknown.target.rawValue, "zh-TW")
        XCTAssertNil(GoogleDictionaryLookup(detectedLanguage: "nl", target: .english))
    }

    func testPlainTranslationAndOriginalDefinitionRemainSeparate() throws {
        let direction = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: nil, target: .simplifiedChinese))
        let data = Data(#"""
        {
          "src":"fr",
          "sentences":[{"trans":"猫"}],
          "definitions":[{"pos":"noun","entry":[{"gloss":"animal domestique"}]}]
        }
        """#.utf8)
        let result = try XCTUnwrap(OnlineDictionaryService.parseGoogleResponse(data, word: "chat", direction: direction))

        XCTAssertEqual(result.detectedSource, "fr")
        XCTAssertEqual(result.plainTranslation, "猫")
        XCTAssertEqual(result.entry.definitions.first?.meaning, "animal domestique")
        XCTAssertNil(result.entry.definitions.first?.translation)
    }

    func testSameLanguageSuppressesTheEchoAndPreservesDefinitions() throws {
        let direction = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: "en", target: .english))
        let data = Data(#"""
        {"src":"en","sentences":[{"trans":"Apple"}],"definitions":[{"pos":"noun","entry":[{"gloss":"a fruit"}]}]}
        """#.utf8)
        let result = try XCTUnwrap(OnlineDictionaryService.parseGoogleResponse(data, word: "apple", direction: direction))
        XCTAssertEqual(result.entry.definitions.first?.meaning, "a fruit")
        XCTAssertNil(result.plainTranslation)
    }

    @MainActor
    func testRequestsUseDictionaryCodesAndFailIndependently() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GoogleDictionaryURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let service = OnlineDictionaryService(session: session)
        let toChinese = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: "en", target: .simplifiedChinese))
        let toEnglish = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: "zh-Hans", target: .english))
        let automatic = try XCTUnwrap(GoogleDictionaryLookup(detectedLanguage: nil, target: .simplifiedChinese))
        let apple = try await service.lookupGoogle("apple", direction: toChinese)
        let reverseApple = try await service.lookupGoogle("苹果", direction: toEnglish)
        let chat = try await service.lookupGoogle("chat", direction: automatic)
        XCTAssertEqual(apple?.plainTranslation, "苹果")
        XCTAssertEqual(reverseApple?.plainTranslation, "apple")
        XCTAssertEqual(chat?.detectedSource, "en")
        XCTAssertEqual(chat?.plainTranslation, "聊天")

        do {
            _ = try await service.lookupGoogle("unavailable", direction: toChinese)
            XCTFail("Expected network failure")
        } catch let error as OnlineDictionaryError {
            XCTAssertEqual(error, .unavailable)
        }

        let cancelled = await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            do {
                _ = try await service.lookupGoogle("apple", direction: toChinese)
                return false
            } catch {
                return error is CancellationError
            }
        }.value
        XCTAssertTrue(cancelled)
    }
}

private final class GoogleDictionaryURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "translate.google.com", url.path == "/translate_a/single",
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        func value(_ key: String) -> String? { query.first { $0.name == key }?.value }
        let payload: (String, String)
        switch (value("q"), value("sl"), value("tl")) {
        case ("apple", "en", "zh-CN"): payload = ("en", "苹果")
        case ("苹果", "zh-CN", "en"): payload = ("zh-CN", "apple")
        case ("chat", "auto", "zh-CN"): payload = ("en", "聊天")
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            "Content-Type": "application/json",
        ]) else { return }
        let body = Data(#"{"src":"\#(payload.0)","sentences":[{"trans":"\#(payload.1)"}]}"#.utf8)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class SystemDictionaryTests: XCTestCase {
    private let english = SystemDictionary(id: "english", name: "English", sourceLanguages: ["en"])
    private let bilingual = SystemDictionary(id: "bilingual", name: "English–Chinese", sourceLanguages: ["en", "zh-Hans"])
    private let traditional = SystemDictionary(id: "traditional", name: "Traditional Chinese", sourceLanguages: ["zh-Hant"])
    private let french = SystemDictionary(id: "french", name: "French", sourceLanguages: ["fr"])

    func testWholeTermLookupInInstalledOxfordDictionaries() async throws {
        let service = SystemDictionaryService()
        let bilingualID = "com.apple.dictionary.zh_CN-en.OCD"
        let selectedIDs: Set<String> = ["com.apple.dictionary.NOAD", bilingualID]
        let installed = await service.catalog() ?? []
        guard selectedIDs.isSubset(of: Set(installed.map(\.id))) else {
            throw XCTSkip("The test requires the New Oxford American and Oxford Chinese dictionaries")
        }

        for term in ["proceedings", "look up"] {
            let matches = await service.lookup(term, language: "en", selectedIDs: selectedIDs, requiresWholeTerm: true)
            XCTAssertEqual(Set(matches.map(\.dictionary.id)), selectedIDs, term)
            XCTAssertTrue(matches.allSatisfy { !$0.formattedEntries.isEmpty }, term)
        }

        let chineseMatches = await service.lookup("进行", language: "en", selectedIDs: selectedIDs, requiresWholeTerm: true)
        XCTAssertEqual(chineseMatches.map(\.dictionary.id), [bilingualID])
        let fallbackMatches = await service.lookup("proceedings", language: "ru", selectedIDs: selectedIDs, requiresWholeTerm: true)
        XCTAssertEqual(Set(fallbackMatches.map(\.dictionary.id)), selectedIDs)

        for term in ["invalidation proceedings", "The apple is fresh.", "apple in the basket", "apple."] {
            let matches = await service.lookup(term, language: "en", selectedIDs: selectedIDs, requiresWholeTerm: true)
            XCTAssertTrue(matches.isEmpty, term)
        }
    }

    func testWholeTermLookupSkipsUnselectedUnavailableAndCancelledDictionaries() async {
        let service = SystemDictionaryService()
        let unselected = await service.lookup("apple", language: "en", selectedIDs: [], requiresWholeTerm: true)
        XCTAssertTrue(unselected.isEmpty)
        let unavailable = await service.lookup("apple", language: "en", selectedIDs: ["missing"], requiresWholeTerm: true)
        XCTAssertTrue(unavailable.isEmpty)

        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await service.lookup(
                "apple", language: "en", selectedIDs: ["com.apple.dictionary.NOAD"], requiresWholeTerm: true
            )
        }
        let cancelled = await task.value
        XCTAssertTrue(cancelled.isEmpty)
    }

    func testFormattedEntryKeepsHeadwordPronunciationAndSenseStructure() throws {
        let markup = """
        <!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.1//EN" "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd">
        <html xmlns:d="urn:dictionary"><head><style>ignored</style></head><body><d:entry>
        <span class="hw">sample</span><span class="syl_txt">duplicate</span>
        <span class="prx">/ˈsæmpəl/</span>
        <span class="gramb"><span class="ps">noun</span>
        <span class="semb"><span class="sn">1</span><b>a specimen</b>
        <span class="exg">an <a href="https://example.com/">example</a></span></span>
        <span class="semb"><span class="sn">2</span>a portion</span></span>
        </d:entry></body></html>
        """
        let entry = try XCTUnwrap(SystemDictionaryEntry.parse(markup))
        XCTAssertEqual(entry.runs.map(\.text).joined(), "sample /ˈsæmpəl/\n\nnoun\n1 a specimen\nan example\n2 a portion")
        XCTAssertTrue(entry.runs.contains { $0.style == .headword && $0.text == "sample" })
        XCTAssertTrue(entry.runs.contains { $0.style == .pronunciation && $0.text.contains("sæmpəl") })
        XCTAssertTrue(entry.runs.contains { $0.style == .emphasis && $0.text.contains("a specimen") })
        XCTAssertTrue(entry.runs.contains { $0.style == .example && $0.text == "an example" })
    }

    func testMalformedOrExternalEntityMarkupIsRejected() {
        XCTAssertNil(SystemDictionaryEntry.parse("<entry><span>partial</entry>"))
        XCTAssertNil(SystemDictionaryEntry.parse("<entry> </entry>"))
        XCTAssertNil(SystemDictionaryEntry.parse("""
        <!DOCTYPE entry [<!ENTITY secret SYSTEM "file:///private/etc/passwd">]>
        <entry>&secret;</entry>
        """))
    }

    func testRegionalAndChineseScriptsNormalizeForLookup() {
        XCTAssertEqual(SystemDictionary.sourceLanguageCode("en_US"), "en")
        XCTAssertEqual(SystemDictionary.sourceLanguageCode("zh_CN"), "zh-Hans")
        XCTAssertEqual(SystemDictionary.sourceLanguageCode("zh_TW"), "zh-Hant")
        XCTAssertEqual(SystemDictionary.sourceLanguageCode("zh-Hant"), "zh-Hant")
        XCTAssertNil(SystemDictionary.sourceLanguageCode("und"))
    }

    func testKnownLanguageQueriesSelectedBooksInCatalogOrderAndKeepsTheirDefinitions() {
        var queries: [String] = []
        let matches = SystemDictionaryService.matches(
            in: [english, traditional, bilingual, french],
            selectedIDs: [bilingual.id, english.id, traditional.id, "unavailable"],
            language: "en-GB"
        ) { id in
            queries.append(id)
            return id == self.english.id ? "  a warm-blooded vertebrate  " : "鸟 niǎo"
        }

        XCTAssertEqual(queries, [english.id, bilingual.id])
        XCTAssertEqual(matches.map(\.dictionary.id), [english.id, bilingual.id])
        XCTAssertEqual(matches.map(\.definition), ["a warm-blooded vertebrate", "鸟 niǎo"])
    }

    func testBilingualBookMatchesEitherSourceAndChineseScriptsStayDistinct() {
        let selected = Set([bilingual.id, traditional.id])
        for (language, expected) in [("en", bilingual.id), ("zh-Hans", bilingual.id), ("zh-Hant", traditional.id)] {
            let matches = SystemDictionaryService.matches(
                in: [bilingual, traditional],
                selectedIDs: selected,
                language: language
            ) { _ in "definition" }
            XCTAssertEqual(matches.map(\.dictionary.id), [expected])
        }
    }

    func testLanguageWithoutSelectedBooksFallsBackInCatalogOrder() {
        var queries: [String] = []
        let matches = SystemDictionaryService.matches(
            in: [english, traditional, bilingual],
            selectedIDs: [english.id, bilingual.id],
            language: "pl"
        ) { id in
            queries.append(id)
            return "definition"
        }

        XCTAssertEqual(queries, [english.id, bilingual.id])
        XCTAssertEqual(matches.map(\.dictionary.id), queries)
    }

    func testEmptyPreferredResultsQueryOnlyRemainingSelectedBooks() {
        let catalog = [english, traditional, french, bilingual]
        let selected = Set([english.id, french.id, bilingual.id])
        for fallbackDefinition in [nil, "definition"] as [String?] {
            var queries: [String] = []
            let matches = SystemDictionaryService.matches(in: catalog, selectedIDs: selected, language: "fr") { id in
                queries.append(id)
                return id == self.french.id ? " \n " : fallbackDefinition
            }

            XCTAssertEqual(queries, [french.id, english.id, bilingual.id])
            XCTAssertEqual(matches.map(\.dictionary.id), fallbackDefinition == nil ? [] : [english.id, bilingual.id])
        }
    }

    func testUnknownLanguageQueriesAllSelectedBooksAndHidesMissingDefinitions() {
        var queries: [String] = []
        let matches = SystemDictionaryService.matches(
            in: [english, bilingual, french, traditional],
            selectedIDs: [english.id, bilingual.id, french.id],
            language: nil
        ) { id in
            queries.append(id)
            return id == self.bilingual.id ? nil : "definition"
        }

        XCTAssertEqual(queries, [english.id, bilingual.id, french.id])
        XCTAssertEqual(matches.map(\.dictionary.id), [english.id, french.id])
    }

    func testContextDisambiguatesShortWordsWithoutBorrowingAnIncompatibleScript() throws {
        func detect(_ word: String, in line: String) throws -> String? {
            let range = try XCTUnwrap(line.range(of: word))
            return OCRWordLanguage.detectLanguage(of: word, context: .init(line: line, range: range))
        }
        XCTAssertNil(OCRWordLanguage.detectLanguage(of: "chat", context: nil))
        XCTAssertEqual(try detect("bird", in: "A small bird landed on the fence."), "en")
        XCTAssertEqual(try detect("chat", in: "Le chat dort sur la chaise."), "fr")
        XCTAssertEqual(try detect("鳥", in: "これは鳥です。"), "ja")
        XCTAssertEqual(try detect("鸟", in: "窗外的小鸟正在树上唱歌。"), "zh-Hans")
        XCTAssertNil(try detect("bird", in: "屏幕上的 bird 出现在句子中。"))
    }

    func testCancelledLookupDoesNotCallDictionary() async {
        let dictionary = english
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return SystemDictionaryService.matches(in: [dictionary], selectedIDs: [dictionary.id], language: "en") { _ in
                XCTFail("A cancelled request must not start a dictionary lookup")
                return nil
            }
        }
        let matches = await task.value
        XCTAssertTrue(matches.isEmpty)
    }

    func testCancellationDuringPreferredLookupPreventsFallback() async {
        let catalog = [english, french]
        let selected = Set(catalog.map(\.id))
        let task = Task {
            SystemDictionaryService.matches(in: catalog, selectedIDs: selected, language: "fr") { id in
                XCTAssertEqual(id, self.french.id)
                withUnsafeCurrentTask { $0?.cancel() }
                return nil
            }
        }
        let matches = await task.value
        XCTAssertTrue(matches.isEmpty)
    }

}

@MainActor
final class CredentialEditingTests: XCTestCase {
    private enum TestError: Error { case denied }

    func testRenderingInactiveEditorDoesNotReadOrWriteCredentials() {
        var reads = 0
        var writes = 0
        let host = NSHostingView(rootView: CredentialEditor(
            state: .constant(CredentialEditingState()),
            placeholder: "Required",
            load: { reads += 1; return "existing-key" },
            write: { _ in writes += 1; return true }
        ))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: 100)
        host.layoutSubtreeIfNeeded()
        _ = host.fittingSize
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(writes, 0)
    }

    func testEditReadsOnceAndCancelDoesNotChangeStoredCredential() {
        var state = CredentialEditingState()
        var reads = 0
        var stored = "existing-key"
        let load = { reads += 1; return stored }
        state.beginEditing(load: load)
        state.beginEditing(load: load)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(state.text, stored)
        state.text = "unsaved-change"
        state.cancel()
        XCTAssertEqual(stored, "existing-key")
        XCTAssertFalse(state.isEditing)
        XCTAssertEqual(state.text, "")
        XCTAssertFalse(state.save { stored = $0; return true })
        XCTAssertEqual(stored, "existing-key")
    }

    func testDeniedReadCannotSaveOrEraseAnExistingCredential() {
        var state = CredentialEditingState()
        var stored = "existing-key"
        state.beginEditing { throw TestError.denied }
        XCTAssertFalse(state.isEditing)
        XCTAssertEqual(state.failure, .read)
        XCTAssertFalse(state.save { stored = $0; return true })
        XCTAssertEqual(stored, "existing-key")
        state.beginEditing { stored }
        XCTAssertTrue(state.isEditing)
        XCTAssertNil(state.failure)
        XCTAssertEqual(state.text, stored)
    }

    func testSaveFailureKeepsDraftAndSuccessfulRetryClearsIt() {
        var state = CredentialEditingState()
        var stored = "existing-key"
        state.beginEditing { stored }
        state.text = "replacement-key"
        XCTAssertFalse(state.save { _ in false })
        XCTAssertTrue(state.isEditing)
        XCTAssertEqual(state.failure, .save)
        XCTAssertEqual(state.text, "replacement-key")
        XCTAssertEqual(stored, "existing-key")
        XCTAssertTrue(state.save { stored = $0; return true })
        XCTAssertEqual(stored, "replacement-key")
        XCTAssertFalse(state.isEditing)
        XCTAssertEqual(state.text, "")
        XCTAssertNil(state.failure)
    }

    func testClearingCredentialRequiresExplicitSave() {
        var state = CredentialEditingState()
        var stored = "existing-key"
        state.beginEditing { stored }
        state.text = ""
        XCTAssertEqual(stored, "existing-key")
        state.cancel()
        XCTAssertEqual(stored, "existing-key")
        state.beginEditing { stored }
        state.text = ""
        XCTAssertTrue(state.save { stored = $0; return true })
        XCTAssertEqual(stored, "")
    }

    func testNewCredentialStartsEmptyAndWritesOnlyWhenSaved() {
        var state = CredentialEditingState()
        var writes: [String] = []
        state.beginEditing { nil }
        XCTAssertTrue(state.isEditing)
        XCTAssertEqual(state.text, "")
        state.text = "new-token"
        XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(state.save { writes.append($0); return true })
        XCTAssertEqual(writes, ["new-token"])
    }
}

@MainActor
final class DictionaryConfigurationLookupTests: XCTestCase {
    func testNoEnabledDictionaryPromptsInsteadOfStartingCapture() async throws {
        try await checkLookup(enabled: [], selectedIDs: [], configured: false)
    }

    func testSystemDictionaryWithoutSpecificSelectionPrompts() async throws {
        try await checkLookup(enabled: [.system], selectedIDs: [], configured: false)
    }

    func testDisabledSystemSelectionsAndGoogleWithoutTargetDoNotCount() async throws {
        try await checkLookup(enabled: [], selectedIDs: ["fixture-dictionary"], configured: false)
        try await checkLookup(enabled: [.google], selectedIDs: [], googleTarget: nil, configured: false)
    }

    func testConfiguredSystemOrOnlineDictionaryCanProceedToCaptureCheck() async throws {
        try await checkLookup(enabled: [.system], selectedIDs: ["fixture-dictionary"], configured: true)
        for source in [DictionarySource.SourceType.youdao, .google, .freeDictionaryAPI] {
            try await checkLookup(enabled: [source], selectedIDs: [], configured: true)
        }
    }

    private func checkLookup(
        enabled: [DictionarySource.SourceType],
        selectedIDs: Set<String>,
        googleTarget: GoogleDictionaryLanguage? = .english,
        configured: Bool
    ) async throws {
        let suite = "DictionaryConfigurationLookupTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.dictionarySources = settings.dictionarySources.map { original in
            var source = original
            source.isEnabled = enabled.contains(source.type)
            return source
        }
        settings.selectedSystemDictionaryIDs = selectedIDs
        settings.googleDictionaryTarget = googleTarget
        XCTAssertEqual(settings.hasConfiguredWordDictionary, configured)

        let container = try ModelContainer(
            for: WordRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let permissions = PermissionManager()
        XCTAssertFalse(permissions.status.screenRecording)
        XCTAssertFalse(permissions.status.accessibility)
        let model = AppModel(
            settings: settings, permissions: permissions,
            modelContext: container.mainContext, startsSystemServices: false
        )
        defer { model.dismissOverlay() }
        await model.startWordLookupForTesting()
        let message = configured
            ? L("Enable Screen Recording")
            : L("Choose dictionaries in Settings > Services > Word. For System Dictionary, select specific dictionaries.")
        XCTAssertEqual(model.overlayState, .error(message))
        XCTAssertEqual(try container.mainContext.fetchCount(FetchDescriptor<WordRecord>()), 0)
    }
}

@MainActor
final class LocalizationCoverageTests: XCTestCase {
    func testLanguageSwitchingUsesSelectedBundleAndPreservesFormatArguments() throws {
        let suite = "LocalizationCoverageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = LocalizationManager(defaults: defaults)
        let cases: [(AppLanguage, String, String, String)] = [
            (.english, "App Language", "API Key Optional", "Exported 42 words"),
            (.chineseSimplified, "应用语言", "API Key 可选", "已导出 42 个单词"),
            (.chineseTraditional, "應用語言", "API Key 可選", "已匯出 42 個單字"),
            (.japanese, "アプリの言語", "API キーは任意", "42 語を書き出しました"),
            (.korean, "앱 언어", "API 키 선택 사항", "단어 42개를 내보냈습니다"),
        ]
        // Repeat in reverse to catch a bundle cached from the previous selection.
        for (language, title, credentialLabel, count) in cases + cases.reversed() {
            manager.setLanguage(language)
            XCTAssertEqual(manager.locale.identifier, language.rawValue)
            XCTAssertEqual(manager.localizedString("App Language"), title)
            XCTAssertEqual(manager.localizedString("API Key Optional"), credentialLabel)
            XCTAssertEqual(manager.localizedString("Exported %lld words", 42), count)
            let formatted = manager.localizedString("%@ rejected the request (code %lld: %@).", ["Provider", 401, "Detail"])
            XCTAssertTrue(formatted.contains("Provider"))
            XCTAssertTrue(formatted.contains("401"))
            XCTAssertTrue(formatted.contains("Detail"))
        }
    }

    func testSavedLanguageIsRestoredAndSystemModeClearsAppOverride() throws {
        let suite = "LocalizationCoverageTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(AppLanguage.japanese.rawValue, forKey: AppSettingKey.appLanguage)
        let manager = LocalizationManager(defaults: defaults)
        XCTAssertEqual(manager.currentLanguage, .japanese)
        XCTAssertEqual(manager.localizedString("Model"), "モデル")
        XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages"), ["ja"])
        manager.setLanguage(.system)
        XCTAssertNil(defaults.persistentDomain(forName: suite)?["AppleLanguages"])
        XCTAssertNotEqual(manager.localizedString("Model"), "")
    }

    func testAccentMarkersAreLocalizedWithoutChangingPhoneticContent() {
        XCTAssertEqual(DictionaryPhoneticDisplay.text("英 [wɜːd] 美 [wɜːrd]"), "\(L("UK")) [wɜːd] \(L("US")) [wɜːrd]")
        XCTAssertEqual(DictionaryPhoneticDisplay.text("美 /test/"), "\(L("US")) /test/")
        XCTAssertEqual(DictionaryPhoneticDisplay.text("/test/"), "/test/")
    }
}
