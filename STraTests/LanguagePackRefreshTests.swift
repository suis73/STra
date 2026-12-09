import Combine
import SwiftData
import Translation
import XCTest
@testable import STra

@available(macOS 15.0, *)
@MainActor
final class LanguagePackRefreshTests: XCTestCase {
    func testReverseUnavailabilityDoesNotChangeForwardReadinessForSameScriptPair() async throws {
        for reverseStatus in [LanguageAvailability.Status.supported, .unsupported] {
            let suite = "BidirectionalForwardReadiness.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
            settings.sourceLanguage = "en"
            settings.targetLanguage = "fr"
            settings.bidirectionalTranslationEnabled = true
            let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
            let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
            var queries = 0
            let manager = LanguagePackManager { source, _ in
                queries += 1
                return source.languageCode?.identifier == "en" ? .installed : reverseStatus
            }
            model.languagePackManager = manager
            XCTAssertEqual(model.requiredLanguagePairsForCurrentSettings().map(\.key), ["en->fr", "fr->en"])

            let status = await model.refreshLanguageAvailabilityStatusForCurrentSettings(retryTransientStatus: true)

            XCTAssertEqual(status, .installed)
            XCTAssertEqual(queries, 2)
            XCTAssertEqual(manager.getStatus(from: "en", to: "fr"), .installed)
            XCTAssertEqual(manager.getStatus(from: "fr", to: "en"), reverseStatus)
        }
    }

    func testNativeForwardAndManualDirectionWorkWhenReverseIsUnsupported() async throws {
        let suite = "BidirectionalNativeForward.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sourceLanguage = "en"
        settings.targetLanguage = "fr"
        settings.bidirectionalTranslationEnabled = true
        settings.playSentencePronunciation = false
        settings.copySentence = false
        settings.sentenceTranslationSources = [.init(id: UUID(), type: .native, isEnabled: true)]
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
        defer { model.dismissOverlay() }
        model.languagePackManager = LanguagePackManager { source, _ in
            source.languageCode?.identifier == "en" ? .installed : .unsupported
        }
        _ = await model.refreshLanguageAvailabilityStatusForCurrentSettings()
        let forwardRequest = expectation(description: "Forward native request")
        let subscription = model.translationBridge.$activeRequest.compactMap { $0 }.sink { request in
            XCTAssertEqual(request.source?.languageCode?.identifier, "en")
            XCTAssertEqual(request.target.languageCode?.identifier, "fr")
            forwardRequest.fulfill()
        }
        let initial = Task { await model.startSelectedTextSentenceLookupForTesting(
            "Please open the settings window and select the translation language."
        ) }
        await fulfillment(of: [forwardRequest], timeout: 2)
        let request = try XCTUnwrap(model.translationBridge.activeRequest)
        model.translationBridge.finishActiveRequest(id: request.id, result: .success("forward result"))
        await initial.value
        subscription.cancel()

        await model.startSelectedTextSentenceLookupForTesting("Veuillez ouvrir les paramètres et choisir la langue de traduction.")
        XCTAssertNil(model.translationBridge.activeRequest)
        guard case .paragraphResult(let reverse) = model.overlayState else { return XCTFail("Expected sentence overlay") }
        XCTAssertEqual(reverse.sourceLanguageIdentifier, "fr")
        XCTAssertEqual(reverse.selectedTargetLanguageIdentifier, "en")
        XCTAssertEqual(reverse.languageOptions.map(\.identifier), ["en", "fr"])
        guard case .failed = reverse.translationState else { return XCTFail("Reverse must keep its own unsupported status") }

        let manualRequest = expectation(description: "Explicit forward overrides Apple French detection")
        let manualSubscription = model.translationBridge.$activeRequest.compactMap { $0 }.sink { request in
            XCTAssertEqual(request.source?.languageCode?.identifier, "en")
            XCTAssertEqual(request.target.languageCode?.identifier, "fr")
            manualRequest.fulfill()
        }
        let completed = expectation(description: "Manual forward completed")
        let resultSubscription = model.$overlayState.sink { state in
            if case .paragraphResult(let content) = state, content.translationState == .ready("manual forward") { completed.fulfill() }
        }
        defer { manualSubscription.cancel(); resultSubscription.cancel() }
        model.translateParagraphOriginal(to: "fr")
        await fulfillment(of: [manualRequest], timeout: 2)
        let manual = try XCTUnwrap(model.translationBridge.activeRequest)
        model.translationBridge.finishActiveRequest(id: manual.id, result: .success("manual forward"))
        await fulfillment(of: [completed], timeout: 2)
        XCTAssertEqual(settings.sourceLanguage, "en")
        XCTAssertEqual(settings.targetLanguage, "fr")
    }

    func testCanonicalLanguageMapsRegionalVariantsWithoutMixingChineseScripts() {
        let languages = ["ar-AE", "en-GB", "en-US", "zh-Hans", "zh-TW"].map { Locale.Language(identifier: $0) }
        XCTAssertEqual(LanguagePackManager.canonicalLanguage(for: "ar", among: languages)?.minimalIdentifier, "ar-AE")
        XCTAssertEqual(LanguagePackManager.canonicalLanguage(for: "en", among: languages)?.minimalIdentifier, "en")
        XCTAssertEqual(LanguagePackManager.canonicalLanguage(for: "zh-Hant", among: languages)?.script?.identifier, "Hant")
        XCTAssertEqual(LanguagePackManager.canonicalLanguage(for: "zh-Hans", among: languages)?.script?.identifier, "Hans")
        XCTAssertNil(LanguagePackManager.canonicalLanguage(for: "ja", among: languages))
    }
    func testDownloadStatusUsesInstalledReferenceAndDoesNotPolluteRuntimePairCache() async {
        let manager = LanguagePackManager(downloadStatusProvider: { source, target in
            let pair = Set([source.minimalIdentifier, target.minimalIdentifier])
            if pair == ["en", "zh"] { return .installed }
            if pair.contains("fr") { return .supported }
            return .unsupported
        }, statusProvider: { _, _ in .unsupported })
        await manager.refreshDownloadStatuses(for: ["en", "zh-Hans", "fr", "ja"])
        XCTAssertEqual(manager.downloadStatus(for: "en"), .installed)
        XCTAssertEqual(manager.downloadStatus(for: "zh-Hans"), .installed)
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .notInstalled)
        XCTAssertEqual(manager.downloadStatus(for: "ja"), .unknown)
        XCTAssertTrue(manager.languageStatuses.isEmpty)
        XCTAssertTrue(manager.checkedLanguagePairs.isEmpty)
        let status = await manager.checkLanguagePairQuiet(from: "fr", to: "en")
        XCTAssertEqual(status, .unsupported)
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .notInstalled)
    }

    func testNoInstalledReferenceLeavesEveryDownloadUnknown() async {
        let manager = LanguagePackManager(downloadStatusProvider: { _, _ in .supported })
        await manager.refreshDownloadStatuses(for: ["en", "zh-Hans", "fr"])
        XCTAssertEqual(manager.downloadStatuses, ["en": .unknown, "zh-Hans": .unknown, "fr": .unknown])
        XCTAssertFalse(manager.isCheckingDownloads)
    }

    func testSameLanguageCannotProveDownloadAndUnsupportedReferenceTriesAnother() async {
        let manager = LanguagePackManager(downloadStatusProvider: { source, target in
            XCTAssertNotEqual(source.minimalIdentifier, target.minimalIdentifier)
            let pair = Set([source.minimalIdentifier, target.minimalIdentifier])
            if pair == ["en", "zh"] { return .installed }
            if pair == ["fr", "zh"] { return .supported }
            return .unsupported
        })
        await manager.refreshDownloadStatuses(for: ["en", "en", "zh-Hans", "fr"])
        XCTAssertEqual(manager.downloadStatuses.count, 3)
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .notInstalled)
    }

    func testReferenceRemovedDuringDownloadProbeLeavesUnknown() async {
        var referenceQueries = 0
        let manager = LanguagePackManager(downloadStatusProvider: { source, target in
            if source.minimalIdentifier == "en" && target.minimalIdentifier == "zh" {
                referenceQueries += 1
                return referenceQueries == 1 ? .installed : .supported
            }
            return .supported
        })
        await manager.refreshDownloadStatuses(for: ["en", "zh-Hans", "fr"])
        XCTAssertEqual(referenceQueries, 2)
        XCTAssertTrue(manager.downloadStatuses.values.allSatisfy { $0 == .unknown })
    }

    func testDownloadRefreshInvalidationDiscardsLateResultAndRefreshesAfterDownload() async {
        let started = expectation(description: "Old download query started")
        var oldQuery: CheckedContinuation<LanguageAvailability.Status, Never>?
        var calls = 0
        let manager = LanguagePackManager(downloadStatusProvider: { _, _ in
            calls += 1
            if calls == 1 {
                return await withCheckedContinuation {
                    oldQuery = $0
                    started.fulfill()
                }
            }
            return .installed
        })
        let oldTask = Task { await manager.refreshDownloadStatuses(for: ["en", "zh-Hans", "fr"]) }
        await fulfillment(of: [started], timeout: 2)
        manager.invalidateStatuses()
        await manager.refreshDownloadStatuses(for: manager.downloadLanguageIdentifiers)
        oldQuery?.resume(returning: .supported)
        await oldTask.value
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .installed)
        XCTAssertFalse(manager.isCheckingDownloads)
    }

    func testDownloadRefreshCachesProbeAndInvalidationRechecksMissingResources() async {
        var downloaded = false
        var calls = 0
        let manager = LanguagePackManager(downloadStatusProvider: { source, target in
            calls += 1
            let pair = Set([source.minimalIdentifier, target.minimalIdentifier])
            return pair.contains("fr") && !downloaded ? .supported : .installed
        })
        await manager.refreshDownloadStatuses(for: ["en", "zh-Hans", "fr"])
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .notInstalled)
        let firstCalls = calls
        await manager.refreshDownloadStatuses(for: ["fr", "en", "zh-Hans"])
        XCTAssertEqual(calls, firstCalls)
        manager.invalidateStatuses()
        downloaded = true
        await manager.refreshDownloadStatuses(for: manager.downloadLanguageIdentifiers)
        XCTAssertGreaterThan(calls, firstCalls)
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .installed)
    }

    func testSettingsDownloadLinkFallsBackAndReportsFailure() {
        let manager = LanguagePackManager()
        var urls: [URL] = []
        XCTAssertTrue(manager.openTranslationSettings { urls.append($0); return urls.count == 2 })
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls.first?.query, "translation")
        XCTAssertNil(urls.last?.query)
        urls.removeAll()
        XCTAssertFalse(manager.openTranslationSettings { urls.append($0); return false })
        XCTAssertEqual(urls.count, 2)
        urls.removeAll()
        XCTAssertTrue(manager.openTranslationSettings { urls.append($0); return true })
        XCTAssertEqual(urls.count, 1)
    }

    func testReturningFromSettingsRefreshesIndependentDownloadCache() async throws {
        let suite = "LanguagePackDownloads.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sourceLanguage = "auto"
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
        var downloaded = false
        let refreshed = expectation(description: "French download refreshed after returning")
        let manager = LanguagePackManager(downloadStatusProvider: { source, target in
            let hasFrench = source.minimalIdentifier == "fr" || target.minimalIdentifier == "fr"
            if hasFrench && downloaded { refreshed.fulfill() }
            return hasFrench && !downloaded ? .supported : .installed
        })
        model.languagePackManager = manager
        await manager.refreshDownloadStatuses(for: ["en", "zh-Hans", "fr"])
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .notInstalled)
        downloaded = true
        model.refreshLanguageAvailabilityAfterActivation()
        await fulfillment(of: [refreshed], timeout: 2)
        for _ in 0..<10 where manager.isCheckingDownloads { await Task.yield() }
        XCTAssertEqual(manager.downloadStatus(for: "fr"), .installed)
        XCTAssertTrue(manager.languageStatuses.isEmpty)
    }

    func testInvalidationDiscardsAnOlderQueryThatFinishesAfterwards() async throws {
        let started = expectation(description: "Old language-pack query started")
        var oldQuery: CheckedContinuation<LanguageAvailability.Status, Never>?
        var queries = 0
        let manager = LanguagePackManager { _, _ in
            queries += 1
            if queries == 1 {
                return await withCheckedContinuation {
                    oldQuery = $0
                    started.fulfill()
                }
            }
            return .installed
        }
        let task = Task { await manager.checkLanguagePairQuiet(from: "fr", to: "zh-Hans") }
        await fulfillment(of: [started], timeout: 2)
        manager.invalidateStatuses()
        oldQuery?.resume(returning: .supported)

        let result = await task.value
        XCTAssertEqual(result, .installed)
        XCTAssertEqual(queries, 2)
        XCTAssertEqual(manager.getStatus(from: "fr", to: "zh-Hans"), .installed)
        XCTAssertEqual(manager.checkedLanguagePairs["fr->zh-Hans"]?.sourceIdentifier, "fr")
    }

    func testReturningWithAutoRefreshesActualPairAndAllowsTranslationAfterDownload() async throws {
        let suite = "LanguagePackRefreshTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sourceLanguage = "auto"
        settings.targetLanguage = "zh-Hans"
        settings.sentenceTranslationSources = [.init(id: UUID(), type: .native, isEnabled: true)]
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
        var queries = 0
        let refreshed = expectation(description: "Previously detected French pair refreshed")
        let manager = LanguagePackManager { source, target in
            queries += 1
            XCTAssertEqual(source.minimalIdentifier, "fr")
            XCTAssertEqual(target.minimalIdentifier, "zh")
            if queries == 2 { refreshed.fulfill() }
            // The system may only observe the completed download on the next lookup.
            return queries > 2 ? .installed : .supported
        }
        model.languagePackManager = manager
        let missing = await model.refreshLanguageAvailabilityStatus(from: "fr", to: "zh-Hans")
        XCTAssertEqual(missing, .supported)
        XCTAssertTrue(model.requiredLanguagePairsForCurrentSettings().isEmpty)

        model.refreshLanguageAvailabilityAfterActivation()
        model.refreshLanguageAvailabilityAfterActivation()
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(manager.getStatus(from: "fr", to: "zh-Hans"), .supported)

        let requestReady = expectation(description: "Native translation allowed by refreshed runtime cache")
        let requestSubscription = model.translationBridge.$activeRequest.compactMap { $0 }.sink { request in
            XCTAssertEqual(request.source?.minimalIdentifier, "fr")
            requestReady.fulfill()
        }
        let translated = expectation(description: "Translation completed")
        let resultSubscription = model.$overlayState.sink { state in
            if case .paragraphResult(let content) = state,
               case .ready("测试译文") = content.translationState {
                translated.fulfill()
            }
        }
        defer {
            requestSubscription.cancel()
            resultSubscription.cancel()
            model.translationBridge.cancelAllPendingRequests()
        }
        model.overlayState = .paragraphResult(.init(
            originalText: "Bonjour, je voudrais réserver une chambre pour deux personnes demain.",
            translationState: .loading
        ))
        model.submitParagraphOriginalText()
        await fulfillment(of: [requestReady], timeout: 2)
        let request = try XCTUnwrap(model.translationBridge.activeRequest)
        XCTAssertEqual(manager.getStatus(from: "fr", to: "zh-Hans"), .installed)
        XCTAssertEqual(queries, 3)
        model.translationBridge.finishActiveRequest(id: request.id, result: .success("测试译文"))
        await fulfillment(of: [translated], timeout: 2)
    }

    func testReturningRefreshesBothConfiguredDirectionsBeforeAnyLookup() async throws {
        let suite = "LanguagePackRefreshTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.sourceLanguage = "en"
        settings.targetLanguage = "zh-Hans"
        settings.bidirectionalTranslationEnabled = true
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
        let refreshed = expectation(description: "Both configured directions refreshed")
        refreshed.expectedFulfillmentCount = 2
        let manager = LanguagePackManager { _, _ in
            refreshed.fulfill()
            return .installed
        }
        model.languagePackManager = manager
        model.refreshLanguageAvailabilityAfterActivation()
        await fulfillment(of: [refreshed], timeout: 2)
        XCTAssertEqual(manager.getStatus(from: "en", to: "zh-Hans"), .installed)
        XCTAssertEqual(manager.getStatus(from: "zh-Hans", to: "en"), .installed)
        XCTAssertFalse(manager.checkedLanguagePairs.keys.contains { $0.contains("auto") })
    }
}
