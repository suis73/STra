import SwiftData
import XCTest
@testable import STra

@MainActor
final class LearningServicePaginationTests: XCTestCase {
    func testAutomaticCleanupNeverInheritsMasteredStateFromAnotherLanguage() async throws {
        let context = try makeModelContext()
        let english = WordRecord(word: "chat", definitionText: "conversation", sourceLanguageIdentifier: "en")
        english.markAsMastered()
        context.insert(english)
        try context.save()
        let settings = try makeCleanupSettings()
        settings.learningMaxRecords = 1
        let service = LearningService(modelContext: context, settings: settings)

        await service.recordLookup(word: "chat", definitionText: "猫", sourceLanguageIdentifier: "fr")
        await service.autoCleanupTask?.value

        let remaining = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.sourceLanguageIdentifier, "fr")
        XCTAssertEqual(remaining.first?.definitionText, "猫")
        XCTAssertEqual(remaining.first?.lookupCount, 1)
        XCTAssertEqual(remaining.first?.isMastered, false)
    }

    func testHomographsKeepIndependentDefinitionsCountsAndReviewHistory() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        await service.recordLookup(word: " CHAT ", definitionText: "conversation", sourceLanguageIdentifier: "en")
        let english = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        english.markAsMastered()
        english.reviewStage = 3
        english.lastReviewDate = Date(timeIntervalSince1970: 100)
        try context.save()
        let firstLookup = english.firstLookupDate

        await service.recordLookup(word: "chat", definitionText: "猫", sourceLanguageIdentifier: "fr")
        await service.recordLookup(word: "Chat", sourceLanguageIdentifier: " fr ")
        let records = try context.fetch(FetchDescriptor<WordRecord>())
        let french = try XCTUnwrap(records.first { $0.sourceLanguageIdentifier == "fr" })

        XCTAssertEqual(records.count, 2)
        XCTAssertEqual(english.word, "chat")
        XCTAssertEqual(english.sourceLanguageIdentifier, "en")
        XCTAssertEqual(english.definitionText, "conversation")
        XCTAssertEqual(english.lookupCount, 1)
        XCTAssertEqual(english.firstLookupDate, firstLookup)
        XCTAssertTrue(english.isMastered)
        XCTAssertEqual(english.reviewStage, 3)
        XCTAssertEqual(english.lastReviewDate, Date(timeIntervalSince1970: 100))
        XCTAssertNil(english.nextReviewDate)
        XCTAssertEqual(french.lookupCount, 2)
        XCTAssertEqual(french.definitionText, "猫")
        XCTAssertFalse(french.isMastered)
        XCTAssertEqual(french.reviewStage, 0)
        XCTAssertNil(french.lastReviewDate)
        XCTAssertNotNil(french.nextReviewDate)
    }

    func testDelayedDefinitionsUpdateOnlyTheirExactLanguageIncludingUnknown() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        for language in ["en", "fr"] {
            await service.recordLookup(word: "chat", sourceLanguageIdentifier: language)
        }
        _ = await service.updateDefinition(word: "chat", definitionText: "猫", sourceLanguageIdentifier: "fr")
        _ = await service.updateDefinition(word: "chat", definitionText: "conversation", sourceLanguageIdentifier: "en")
        let inserted = await service.updateDefinition(word: "chat", definitionText: "uncertain", sourceLanguageIdentifier: nil)
        let unchanged = await service.updateDefinition(word: "chat", definitionText: "conversation", sourceLanguageIdentifier: "en")
        let records = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(inserted, .inserted)
        XCTAssertEqual(unchanged, .unchanged)
        XCTAssertEqual(records.first { $0.sourceLanguageIdentifier == "en" }?.definitionText, "conversation")
        XCTAssertEqual(records.first { $0.sourceLanguageIdentifier == "fr" }?.definitionText, "猫")
        XCTAssertEqual(records.first { $0.sourceLanguageIdentifier == nil }?.definitionText, "uncertain")
        XCTAssertTrue(records.allSatisfy { $0.lookupCount == 1 })
    }

    func testHomographRowActionsFiltersAndExportUseIndependentRecords() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)
        await service.recordLookup(word: "chat", definitionText: "conversation", sourceLanguageIdentifier: "en")
        await service.recordLookup(word: "chat", definitionText: "猫", sourceLanguageIdentifier: "fr")
        await service.reloadWords(filter: .all, searchText: "chat")
        XCTAssertEqual(Set(service.visibleRows.map(\.id)).count, 2)
        let frenchRow = try XCTUnwrap(service.visibleRows.first { $0.sourceLanguageName == LearningLanguageDisplay.name(for: "fr") })
        let french = try XCTUnwrap(service.wordRecord(for: frenchRow.id))
        await service.markAsMastered(french)
        XCTAssertTrue(french.isMastered)
        XCTAssertFalse(try XCTUnwrap(service.visibleWords.first { $0.sourceLanguageIdentifier == "en" }).isMastered)

        let exported = await service.exportRows(filter: .all, searchText: "chat")
        XCTAssertEqual(exported.count, 2)
        XCTAssertEqual(Set(exported.map(\.sourceLanguageName)).count, 2)
        await service.reloadWords(filter: .mastered, searchText: "chat", sourceLanguageIdentifier: "fr")
        XCTAssertEqual(service.visibleRows.map(\.id), [frenchRow.id])
        await service.resetReview(french)
        XCTAssertFalse(french.isMastered)
        await service.deleteWord(french)
        let remaining = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(remaining.count, 1)
        XCTAssertEqual(remaining.first?.sourceLanguageIdentifier, "en")
        XCTAssertEqual(remaining.first?.definitionText, "conversation")
    }

    func testConcurrentServicesReuseTheSameSpellingAndLanguageRecord() async throws {
        let context = try makeModelContext()
        let first = LearningService(modelContext: context)
        let second = LearningService(modelContext: context)
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<20 {
                group.addTask { @MainActor in
                    await (index.isMultiple(of: 2) ? first : second).recordLookup(word: " Chat ", sourceLanguageIdentifier: "en")
                }
            }
        }
        let records = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?.lookupCount, 20)
    }

    func testPreviousDiskStoreKeepsAllHistoryAndAllowsNewLanguagesAfterReopening() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("learning.store")
        try autoreleasepool {
            let schema = Schema([PreviousLearningSchema.WordRecord.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            context.insert(PreviousLearningSchema.WordRecord(word: "chat", language: "en", marked: true))
            context.insert(PreviousLearningSchema.WordRecord(word: "東京", language: nil, marked: nil))
            context.insert(PreviousLearningSchema.WordRecord(word: "uncertain", language: "  ", marked: nil))
            try context.save()
        }
        do {
            let schema = Schema([WordRecord.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            let service = LearningService(modelContext: context)
            let legacy = try context.fetch(FetchDescriptor<WordRecord>())
            XCTAssertEqual(legacy.count, 3)
            for record in legacy {
                XCTAssertEqual(record.lookupCount, 9)
                XCTAssertEqual(record.definitionText, "old definition")
                XCTAssertEqual(record.firstLookupDate, Date(timeIntervalSince1970: 100))
                XCTAssertEqual(record.lastLookupDate, Date(timeIntervalSince1970: 200))
                XCTAssertEqual(record.lastReviewDate, Date(timeIntervalSince1970: 300))
                XCTAssertEqual(record.nextReviewDate, Date(timeIntervalSince1970: 400))
                XCTAssertEqual(record.reviewStage, 3)
                XCTAssertTrue(record.isMastered)
            }
            XCTAssertEqual(legacy.first { $0.word == "chat" }?.sourceLanguageIdentifier, "en")
            XCTAssertNil(legacy.first { $0.word == "東京" }?.sourceLanguageIdentifier)
            XCTAssertNil(legacy.first { $0.word == "uncertain" }?.sourceLanguageIdentifier)
            await service.recordLookup(word: "chat", definitionText: "猫", sourceLanguageIdentifier: "fr")
            await service.recordLookup(word: "東京", definitionText: "Tokyo", sourceLanguageIdentifier: "ja")
        }
        let schema = Schema([WordRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        let records = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(records.count, 5)
        XCTAssertEqual(records.filter { $0.lookupCount == 9 && $0.reviewStage == 3 && $0.isMastered }.count, 3)
        XCTAssertEqual(records.filter { $0.lookupCount == 1 && $0.reviewStage == 0 && !$0.isMastered }.count, 2)
        let service = LearningService(modelContext: context)
        await service.recordLookup(word: "chat", sourceLanguageIdentifier: "fr")
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 5)
        XCTAssertEqual(records.first { $0.sourceLanguageIdentifier == "fr" }?.lookupCount, 2)
    }

    func testStartupAutoCleanupUsesAppSettingsAndProtectsUnmasteredAndRecentlyReviewedWords() async throws {
        let context = try makeModelContext()
        let settings = try makeCleanupSettings()
        let expired = WordRecord(word: "expired")
        expired.isMastered = true
        expired.lastLookupDate = .distantPast
        let unmastered = WordRecord(word: "unmastered")
        unmastered.lastLookupDate = .distantPast
        let reviewed = WordRecord(word: "recently-reviewed")
        reviewed.isMastered = true
        reviewed.lastLookupDate = .distantPast
        reviewed.lastReviewDate = Date()
        let recent = WordRecord(word: "recent")
        recent.isMastered = true
        for record in [expired, unmastered, reviewed, recent] { context.insert(record) }
        try context.save()
        let model = AppModel(settings: settings, modelContext: context, startsSystemServices: false)

        model.learningService.scheduleAutoCleanup()
        await model.learningService.autoCleanupTask?.value

        XCTAssertEqual(Set(try context.fetch(FetchDescriptor<WordRecord>()).map(\.word)),
                       ["unmastered", "recently-reviewed", "recent"])
        XCTAssertNil(model.learningService.autoCleanupTask)
    }

    func testNewLookupAutomaticallyRemovesOnlyMasteredWordsAndAllowsOverflow() async throws {
        let context = try makeModelContext()
        try insertWords(count: 4, into: context)
        let mastered = WordRecord(word: "mastered")
        mastered.isMastered = true
        context.insert(mastered)
        try context.save()
        let settings = try makeCleanupSettings()
        settings.learningMaxRecords = 2
        let service = LearningService(modelContext: context, settings: settings)

        await service.recordLookup(word: "new-word", definitionText: "new definition", sourceLanguageIdentifier: "en")
        await service.autoCleanupTask?.value

        let records = try context.fetch(FetchDescriptor<WordRecord>())
        XCTAssertEqual(records.count, 5)
        XCTAssertTrue(records.allSatisfy { !$0.isMastered })
        XCTAssertEqual(records.first { $0.word == "new-word" }?.definitionText, "new definition")
        XCTAssertEqual(records.first { $0.word == "new-word" }?.sourceLanguageIdentifier, "en")
    }

    func testDefinitionInsertionAlsoTriggersAutomaticCleanup() async throws {
        let context = try makeModelContext()
        let expired = WordRecord(word: "expired")
        expired.isMastered = true
        expired.lastLookupDate = .distantPast
        context.insert(expired)
        try context.save()
        let service = LearningService(modelContext: context, settings: try makeCleanupSettings())

        let result = await service.updateDefinition(word: "new-word", definitionText: "definition", sourceLanguageIdentifier: nil)
        await service.autoCleanupTask?.value

        XCTAssertEqual(result, .inserted)
        XCTAssertEqual(try context.fetch(FetchDescriptor<WordRecord>()).map(\.word), ["new-word"])
    }

    func testExistingLookupAndDefinitionUpdateDoNotTriggerAutomaticCleanup() async throws {
        let context = try makeModelContext()
        let expired = WordRecord(word: "expired", definitionText: "definition")
        expired.isMastered = true
        expired.lastLookupDate = .distantPast
        let existing = WordRecord(word: "existing")
        context.insert(expired)
        context.insert(existing)
        try context.save()
        let service = LearningService(modelContext: context, settings: try makeCleanupSettings())

        await service.recordLookup(word: "existing")
        let updated = await service.updateDefinition(word: "existing", definitionText: "changed", sourceLanguageIdentifier: nil)
        let unchanged = await service.updateDefinition(word: "expired", definitionText: "definition", sourceLanguageIdentifier: nil)

        XCTAssertNil(service.autoCleanupTask)
        XCTAssertEqual(updated, .updated)
        XCTAssertEqual(unchanged, .unchanged)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 2)
    }

    func testDisabledAutomaticCleanupSkipsStartupAndBothInsertionPaths() async throws {
        let context = try makeModelContext()
        let expired = WordRecord(word: "expired")
        expired.isMastered = true
        expired.lastLookupDate = .distantPast
        context.insert(expired)
        try context.save()
        let service = LearningService(modelContext: context, settings: try makeCleanupSettings(enabled: false))

        service.scheduleAutoCleanup()
        await service.recordLookup(word: "lookup")
        _ = await service.updateDefinition(word: "definition", definitionText: "meaning", sourceLanguageIdentifier: nil)

        XCTAssertNil(service.autoCleanupTask)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 3)
    }

    func testPendingAutomaticCleanupRechecksSwitchAndRejectsInvalidLimits() async throws {
        let context = try makeModelContext()
        try insertWords(count: 4, into: context)
        let settings = try makeCleanupSettings()
        let service = LearningService(modelContext: context, settings: settings)
        service.scheduleAutoCleanup()
        settings.learningAutoCleanup = false
        await service.autoCleanupTask?.value
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 4)

        settings.learningAutoCleanup = true
        settings.learningMaxRecords = -1
        service.scheduleAutoCleanup()
        await service.autoCleanupTask?.value
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 4)
        XCTAssertFalse(context.hasChanges)
    }

    func testConsecutiveCleanupRequestsShareOneTaskAndReadLatestLimits() async throws {
        let context = try makeModelContext()
        try insertWords(count: 4, into: context)
        let mastered = WordRecord(word: "mastered")
        mastered.isMastered = true
        context.insert(mastered)
        try context.save()
        let settings = try makeCleanupSettings()
        let service = LearningService(modelContext: context, settings: settings)
        service.scheduleAutoCleanup()
        let pending = try XCTUnwrap(service.autoCleanupTask)
        service.scheduleAutoCleanup()
        XCTAssertEqual(service.autoCleanupTask, pending)
        settings.learningMaxRecords = 1
        await pending.value

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 4)
        XCTAssertTrue(try context.fetch(FetchDescriptor<WordRecord>()).allSatisfy { !$0.isMastered })
        XCTAssertNil(service.autoCleanupTask)
    }

    private func makeCleanupSettings(enabled: Bool = true) throws -> SettingsStore {
        let suite = "LearningAutoCleanupTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        settings.learningAutoCleanup = enabled
        settings.learningMaxRecords = 100
        settings.learningCleanupDays = 90
        return settings
    }

    func testInvalidCleanupParametersNeverDeleteAnyRecords() async throws {
        let context = try makeModelContext()
        try insertWords(count: 101, into: context)
        let mastered = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        mastered.isMastered = true
        mastered.lastLookupDate = .distantPast
        try context.save()
        let service = LearningService(modelContext: context)

        for (maxRecords, days) in [(-1, 90), (0, 90), (1, -1), (1, 0), (Int.min, 90), (1, Int.min), (1, Int.max)] {
            do {
                _ = try await service.cleanupOldRecords(maxRecords: maxRecords, cleanupDays: days)
                XCTFail("Invalid cleanup parameters must be rejected: \(maxRecords), \(days)")
            } catch LearningCleanupError.invalidParameters {
            }
            XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 101)
            XCTAssertFalse(context.hasChanges)
        }
    }

    func testValidCleanupStillRemovesOldMasteredAndExcessRecords() async throws {
        let context = try makeModelContext()
        try insertWords(count: 4, into: context)
        let old = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        old.isMastered = true
        old.lastLookupDate = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -100, to: Date()))
        try context.save()
        let service = LearningService(modelContext: context)

        let deleted = try await service.cleanupOldRecords(maxRecords: 2, cleanupDays: 90)

        XCTAssertEqual(deleted, 2)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 2)
    }

    func testLookupInvalidatesPagesAcrossServiceInstancesAndKeepsEveryRecord() async throws {
        let context = try makeModelContext()
        try insertWords(count: 101, into: context)
        let list = LearningService(modelContext: context)
        let lookup = LearningService(modelContext: context)
        await list.reloadWords(filter: .all, searchText: "")
        XCTAssertFalse(list.visibleRows.contains { $0.word == "word-100" })

        await lookup.recordLookup(word: "word-100", sourceLanguageIdentifier: nil)
        XCTAssertTrue(list.isSnapshotStale)
        await list.loadMoreWords()
        XCTAssertEqual(list.visibleRows.count, 100)
        XCTAssertFalse(list.isSnapshotStale)
        while list.hasMoreWords { await list.loadMoreWords() }

        XCTAssertEqual(list.visibleRows.count, 101)
        XCTAssertEqual(Set(list.visibleRows.map(\.id)).count, 101)
        XCTAssertTrue(list.visibleRows.contains { $0.word == "word-100" })
    }

    func testRefreshAfterLookupUpdatesEmptyFilteredSnapshotAndCounts() async throws {
        let context = try makeModelContext()
        let list = LearningService(modelContext: context)
        let lookup = LearningService(modelContext: context)
        await list.reloadWords(filter: .all, searchText: "bon", sourceLanguageIdentifier: "fr")
        XCTAssertFalse(list.hasMoreWords)
        await lookup.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")
        await lookup.recordLookup(word: "hello", sourceLanguageIdentifier: "en")
        await list.refreshIfNeeded()

        XCTAssertEqual(list.visibleRows.map(\.word), ["bonjour"])
        XCTAssertEqual(list.totalWordCount, 2)
        XCTAssertEqual(list.availableLanguageIdentifiers, ["en", "fr"])
        XCTAssertFalse(list.isSnapshotStale)
    }

    func testReloadLoadsFirstPageAndLoadMoreAppendsRemainingRecords() async throws {
        let context = try makeModelContext()
        try insertWords(count: 125, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertEqual(service.visibleRows.map(\.id), service.visibleWords.map(\.persistentModelID))
        XCTAssertTrue(service.hasMoreWords)

        await service.loadMoreWords()

        XCTAssertEqual(service.visibleWords.count, 125)
        XCTAssertEqual(service.visibleRows.map(\.id), service.visibleWords.map(\.persistentModelID))
        XCTAssertFalse(service.hasMoreWords)
    }

    func testLoadMoreCanAppendMultiplePages() async throws {
        let context = try makeModelContext()
        try insertWords(count: 275, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertTrue(service.hasMoreWords)

        await service.loadMoreWords()
        XCTAssertEqual(service.visibleWords.count, 200)
        XCTAssertEqual(service.visibleRows.count, 200)
        XCTAssertTrue(service.hasMoreWords)

        await service.loadMoreWords()
        XCTAssertEqual(service.visibleWords.count, 275)
        XCTAssertEqual(service.visibleRows.map(\.id), service.visibleWords.map(\.persistentModelID))
        XCTAssertFalse(service.hasMoreWords)
    }

    func testLargeStoreStillLoadsOnlyTheFirstPageInitially() async throws {
        let context = try makeModelContext()
        try insertWords(count: 5_000, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertEqual(service.visibleRows.count, 100)
        XCTAssertTrue(service.hasMoreWords)
    }

    func testSearchFindsRecordOutsideInitialPage() async throws {
        let context = try makeModelContext()
        try insertWords(count: 100, into: context)
        let needle = WordRecord(word: "needle")
        needle.lookupCount = 0
        context.insert(needle)
        try context.save()

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "needle")

        XCTAssertEqual(service.visibleWords.map(\.word), ["needle"])
    }

    func testLoadMoreSkipsWhileAlreadyLoading() async throws {
        let context = try makeModelContext()
        try insertWords(count: 125, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        service.isLoadingPage = true

        await service.loadMoreWords()

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertTrue(service.hasMoreWords)
    }

    func testDeleteReloadsRemainingWords() async throws {
        let context = try makeModelContext()
        try insertWords(count: 12, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        let deletedWord = try XCTUnwrap(service.visibleWords.first)

        await service.deleteWord(deletedWord)

        XCTAssertEqual(service.visibleWords.count, 11)
        XCTAssertFalse(service.visibleWords.contains { $0.word == deletedWord.word })
    }

    func testSortsSameLookupCountByLastLookupDateDescending() async throws {
        let context = try makeModelContext()
        let older = WordRecord(word: "older")
        older.lookupCount = 3
        older.lastLookupDate = Date(timeIntervalSince1970: 100)
        context.insert(older)

        let newer = WordRecord(word: "newer")
        newer.lookupCount = 3
        newer.lastLookupDate = Date(timeIntervalSince1970: 200)
        context.insert(newer)

        try context.save()

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.map(\.word), ["newer", "older"])
    }

    func testSortUsesWordAsStableTieBreaker() async throws {
        let context = try makeModelContext()
        let sharedDate = Date(timeIntervalSince1970: 100)

        let zulu = WordRecord(word: "zulu")
        zulu.lookupCount = 3
        zulu.lastLookupDate = sharedDate
        context.insert(zulu)

        let alpha = WordRecord(word: "alpha")
        alpha.lookupCount = 3
        alpha.lastLookupDate = sharedDate
        context.insert(alpha)

        try context.save()

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.map(\.word), ["alpha", "zulu"])
    }

    func testExportIncludesAllMatchingRecordsBeyondVisiblePage() async throws {
        let context = try makeModelContext()
        try insertWords(count: 125, into: context)

        let service = LearningService(modelContext: context)
        await service.reloadWords(filter: .all, searchText: "")
        let exportRows = await service.exportRows(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 100)
        XCTAssertEqual(exportRows.count, 125)
    }

    func testFiltersReturnExpectedRecords() async throws {
        let context = try makeModelContext()

        let mastered = WordRecord(word: "mastered")
        mastered.isMastered = true
        mastered.nextReviewDate = nil
        context.insert(mastered)

        let pending = WordRecord(word: "pending")
        pending.nextReviewDate = Date(timeIntervalSinceNow: -60)
        context.insert(pending)

        let future = WordRecord(word: "future")
        future.nextReviewDate = Date(timeIntervalSinceNow: 60 * 60 * 24)
        context.insert(future)

        try context.save()

        let service = LearningService(modelContext: context)

        await service.reloadWords(filter: .mastered, searchText: "")
        XCTAssertEqual(service.visibleWords.map(\.word), ["mastered"])

        await service.reloadWords(filter: .pendingReview, searchText: "")
        XCTAssertEqual(service.visibleWords.map(\.word), ["pending"])
    }

    func testRecordLookupStoresSourceLanguage() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "hello", sourceLanguageIdentifier: "en")
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.first?.sourceLanguageIdentifier, "en")
    }

    func testUnknownLookupLanguageKeepsSeparateRecordAndPreservesPreviousLabel() async throws {
        let context = try makeModelContext()
        let record = WordRecord(word: "12345", sourceLanguageIdentifier: "en")
        context.insert(record)
        try context.save()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "12345", sourceLanguageIdentifier: nil)
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(record.sourceLanguageIdentifier, "en")
        XCTAssertEqual(record.lookupCount, 1)
        XCTAssertEqual(service.visibleWords.count, 2)
        let unknown = try XCTUnwrap(service.visibleWords.first { $0.sourceLanguageIdentifier == nil })
        XCTAssertEqual(unknown.lookupCount, 1)
        XCTAssertEqual(WordRecordRowModel(record: unknown, now: Date()).sourceLanguageName, L("Unknown"))
    }

    func testExistingStoreMigratesWithoutLosingLearningHistory() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("learning.store")
        try autoreleasepool {
            let schema = Schema([LegacyLearningSchema.WordRecord.self])
            let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
            let context = ModelContext(container)
            context.insert(LegacyLearningSchema.WordRecord())
            try context.save()
        }

        let schema = Schema([WordRecord.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, url: url))
        let context = ModelContext(container)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<WordRecord>()).first)
        XCTAssertNil(record.usesDetectedSourceLanguage)
        XCTAssertEqual(record.sourceLanguageIdentifier, "en")

        _ = LearningService(modelContext: context)

        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 1)
        XCTAssertEqual(record.sourceLanguageIdentifier, "en")
        XCTAssertEqual(record.usesDetectedSourceLanguage, true)
        XCTAssertEqual(record.definitionText, "greeting")
        XCTAssertEqual(record.lookupCount, 9)
        XCTAssertEqual(record.reviewStage, 3)
        XCTAssertTrue(record.isMastered)
    }

    func testLegacyNormalizationPreservesLabelsAndNeverTransfersUnknownHistory() async throws {
        let context = try makeModelContext()
        let japanese = WordRecord(word: "こんにちは", definitionText: "greeting", sourceLanguageIdentifier: "en")
        let ambiguous = WordRecord(word: "東京", sourceLanguageIdentifier: nil)
        let unknown = WordRecord(word: "12345", sourceLanguageIdentifier: nil)
        let contextual = WordRecord(word: "漢字", sourceLanguageIdentifier: "ja")
        for record in [japanese, ambiguous, unknown] {
            record.usesDetectedSourceLanguage = nil
        }
        japanese.lookupCount = 7
        japanese.reviewStage = 2
        japanese.isMastered = true
        let firstLookup = japanese.firstLookupDate
        let lastLookup = japanese.lastLookupDate
        let nextReview = japanese.nextReviewDate
        for record in [japanese, ambiguous, unknown, contextual] { context.insert(record) }
        try context.save()
        let service = LearningService(modelContext: context)

        service.normalizeLegacyLanguageLabels()
        await service.refreshAvailableLanguageIdentifiers()
        await service.reloadWords(filter: .all, searchText: "", sourceLanguageIdentifier: "ja")

        XCTAssertEqual(japanese.sourceLanguageIdentifier, "en")
        XCTAssertNil(ambiguous.sourceLanguageIdentifier)
        XCTAssertNil(unknown.sourceLanguageIdentifier)
        XCTAssertEqual(contextual.sourceLanguageIdentifier, "ja")
        XCTAssertEqual(service.availableLanguageIdentifiers, ["en", "ja"])
        XCTAssertEqual(Set(service.visibleWords.map(\.word)), ["漢字"])
        XCTAssertEqual(japanese.definitionText, "greeting")
        XCTAssertEqual(japanese.lookupCount, 7)
        XCTAssertEqual(japanese.reviewStage, 2)
        XCTAssertTrue(japanese.isMastered)
        XCTAssertEqual(japanese.firstLookupDate, firstLookup)
        XCTAssertEqual(japanese.lastLookupDate, lastLookup)
        XCTAssertEqual(japanese.nextReviewDate, nextReview)

        // A later known-language lookup creates its own history.
        await service.recordLookup(word: "東京", sourceLanguageIdentifier: "ja")
        service.normalizeLegacyLanguageLabels()
        XCTAssertNil(ambiguous.sourceLanguageIdentifier)
        XCTAssertEqual(ambiguous.lookupCount, 1)
    }

    func testLanguageFilterReturnsMatchingRecords() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "en"))
        context.insert(WordRecord(word: "你好", sourceLanguageIdentifier: "zh-Hans"))
        context.insert(WordRecord(word: "legacy"))
        try context.save()

        let service = LearningService(modelContext: context)

        await service.reloadWords(filter: .all, searchText: "", sourceLanguageIdentifier: "zh-Hans")

        XCTAssertEqual(service.visibleWords.map(\.word), ["你好"])
    }

    func testAvailableLanguageIdentifiersExcludeLegacyUnknownRecords() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "en"))
        context.insert(WordRecord(word: "legacy"))
        try context.save()

        let service = LearningService(modelContext: context)
        await service.refreshAvailableLanguageIdentifiers()

        XCTAssertEqual(service.availableLanguageIdentifiers, ["en"])
    }

    func testRecordLookupDoesNotRefreshLanguageSnapshot() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "en"))
        try context.save()
        let service = LearningService(modelContext: context)
        await service.refreshAvailableLanguageIdentifiers()

        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")

        XCTAssertEqual(service.availableLanguageIdentifiers, ["en"])
    }

    func testExplicitLanguageRefreshSeesNewLookupLanguage() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")
        XCTAssertTrue(service.availableLanguageIdentifiers.isEmpty)

        await service.refreshAvailableLanguageIdentifiers()

        XCTAssertEqual(service.availableLanguageIdentifiers, ["fr"])
    }

    func testRecordLookupAtFiveThousandRecordsUpdatesOnlyTargetWord() async throws {
        let context = try makeModelContext()
        try insertWords(count: 5_000, into: context)
        let untouchedDescriptor = FetchDescriptor<WordRecord>(
            predicate: #Predicate { $0.word == "word-4999" }
        )
        let targetDescriptor = FetchDescriptor<WordRecord>(
            predicate: #Predicate { $0.word == "word-0" }
        )
        let untouched = try XCTUnwrap(context.fetch(untouchedDescriptor).first)
        let target = try XCTUnwrap(context.fetch(targetDescriptor).first)
        let originalCount = untouched.lookupCount
        let targetOriginalCount = target.lookupCount
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "word-0", sourceLanguageIdentifier: nil)

        XCTAssertEqual(untouched.lookupCount, originalCount)
        XCTAssertEqual(target.lookupCount, targetOriginalCount + 1)
        XCTAssertNil(target.sourceLanguageIdentifier)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<WordRecord>()), 5_000)
    }

    func testRecordLookupPreservesExistingAndNewWordLanguageSemantics() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", sourceLanguageIdentifier: "fr"))
        try context.save()
        let service = LearningService(modelContext: context)

        await service.recordLookup(word: "hello", sourceLanguageIdentifier: "en")
        await service.recordLookup(word: "bonjour", sourceLanguageIdentifier: "fr")
        await service.reloadWords(filter: .all, searchText: "")

        XCTAssertEqual(service.visibleWords.count, 3)
        let english = try XCTUnwrap(service.visibleWords.first { $0.word == "hello" && $0.sourceLanguageIdentifier == "en" })
        let french = try XCTUnwrap(service.visibleWords.first { $0.word == "hello" && $0.sourceLanguageIdentifier == "fr" })
        XCTAssertEqual(english.lookupCount, 1)
        XCTAssertEqual(french.lookupCount, 1)
    }

    func testIdenticalDefinitionUpdateReportsUnchanged() async throws {
        let context = try makeModelContext()
        context.insert(WordRecord(word: "hello", definitionText: "greeting"))
        try context.save()
        let service = LearningService(modelContext: context)

        let result = await service.updateDefinition(
            word: "hello",
            definitionText: "  greeting  ",
            sourceLanguageIdentifier: nil
        )

        XCTAssertEqual(result, .unchanged)
    }

    func testDefinitionUpdateReportsInsertedUpdatedAndUnchanged() async throws {
        let context = try makeModelContext()
        let service = LearningService(modelContext: context)

        let inserted = await service.updateDefinition(word: "hello", definitionText: "greeting", sourceLanguageIdentifier: nil)
        let updated = await service.updateDefinition(word: "hello", definitionText: "salutation", sourceLanguageIdentifier: nil)
        let unchanged = await service.updateDefinition(word: "hello", definitionText: nil, sourceLanguageIdentifier: nil)

        XCTAssertEqual(inserted, .inserted)
        XCTAssertEqual(updated, .updated)
        XCTAssertEqual(unchanged, .unchanged)
        await service.reloadWords(filter: .all, searchText: "hello")
        XCTAssertEqual(service.visibleWords.first?.definitionText, "salutation")
    }

    func testWordRecordDefinitionMutationReportsNoOp() {
        let record = WordRecord(word: "hello", definitionText: "greeting")

        XCTAssertFalse(record.updateDefinition(nil))
        XCTAssertFalse(record.updateDefinition("  greeting  "))
        XCTAssertTrue(record.updateDefinition("salutation"))
        XCTAssertEqual(record.definitionText, "salutation")
    }

    private func makeModelContext() throws -> ModelContext {
        let schema = Schema([WordRecord.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return ModelContext(container)
    }

    private func insertWords(count: Int, into context: ModelContext) throws {
        for index in 0..<count {
            let record = WordRecord(word: "word-\(index)")
            record.lookupCount = count - index
            context.insert(record)
        }
        try context.save()
    }
}

private enum LegacyLearningSchema {
    @Model
    final class WordRecord {
        @Attribute(.unique) var word: String
        var lookupCount: Int
        var firstLookupDate: Date
        var lastLookupDate: Date
        var lastReviewDate: Date?
        var nextReviewDate: Date?
        var isMastered: Bool
        var reviewStage: Int
        var definitionText: String?
        var sourceLanguageIdentifier: String?

        init() {
            word = "こんにちは"
            lookupCount = 9
            firstLookupDate = Date(timeIntervalSince1970: 1_700_000_000)
            lastLookupDate = Date(timeIntervalSince1970: 1_700_000_000)
            isMastered = true
            reviewStage = 3
            definitionText = "greeting"
            sourceLanguageIdentifier = "en"
        }
    }
}

private enum PreviousLearningSchema {
    @Model
    final class WordRecord {
        @Attribute(.unique) var word: String
        var lookupCount: Int
        var firstLookupDate: Date
        var lastLookupDate: Date
        var lastReviewDate: Date?
        var nextReviewDate: Date?
        var isMastered: Bool
        var reviewStage: Int
        var definitionText: String?
        var sourceLanguageIdentifier: String?
        var usesDetectedSourceLanguage: Bool?

        init(word: String, language: String?, marked: Bool?) {
            self.word = word
            lookupCount = 9
            firstLookupDate = Date(timeIntervalSince1970: 100)
            lastLookupDate = Date(timeIntervalSince1970: 200)
            lastReviewDate = Date(timeIntervalSince1970: 300)
            nextReviewDate = Date(timeIntervalSince1970: 400)
            isMastered = true
            reviewStage = 3
            definitionText = "old definition"
            sourceLanguageIdentifier = language
            usesDetectedSourceLanguage = marked
        }
    }
}
