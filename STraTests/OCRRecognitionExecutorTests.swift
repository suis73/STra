import CoreGraphics
import CoreText
import Vision
import XCTest
@testable import STra

@MainActor
final class OCRRecognitionExecutorTests: XCTestCase {
    func testCancelledAccurateCallIgnoringCancellationDoesNotBlockNextLookup() async throws {
        let started = expectation(description: "Accurate recognizer is stalled")
        let nextFinished = expectation(description: "Next lookup finishes before stalled call returns")
        let release = DispatchSemaphore(value: 0)
        let stub = OCRRecognizerStub { call, _, _, _ in
            if call == 1 {
                started.fulfill()
                _ = release.wait(timeout: .now() + 3)
            }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let first = Task { try await executor.recognize(in: image, preferredLanguages: ["en-US"]) }
        await fulfillment(of: [started], timeout: 2)
        first.cancel()
        let next = Task {
            defer { nextFinished.fulfill() }
            return try await executor.recognize(in: image, preferredLanguages: ["en-US"])
        }
        await fulfillment(of: [nextFinished], timeout: 0.5)
        release.signal()
        _ = try? await first.value
        _ = try await next.value
        XCTAssertEqual(stub.modes, [.accurate, .fast])
    }

    func testFastFallbackFiltersPreferencesAndNextLookupStartsAccurate() async throws {
        let stub = OCRRecognizerStub { call, _, mode, _ in
            if call == 1 && mode == .accurate { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let preferences = ["ja-JP", "fr-FR", "en-US", "missing"]
        _ = try await executor.recognize(in: image, preferredLanguages: preferences)
        _ = try await executor.recognize(in: image, preferredLanguages: preferences)
        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate])
        XCTAssertEqual(stub.languages, [
            ["ja-JP", "fr-FR", "en-US"], ["fr-FR", "en-US"], ["ja-JP", "fr-FR", "en-US"],
        ])
    }

    func testEmptyPreferencesKeepVisionDefaultsInBothModes() async throws {
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { throw Self.engineFailure }
            return []
        }
        _ = try await stub.executor().recognize(in: makeImage(), preferredLanguages: [])
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        XCTAssertEqual(stub.languages, [[], []])
    }

    func testRejectedLanguageCombinationRetriesWithDefaultsInSameMode() async throws {
        let stub = OCRRecognizerStub { _, languages, _, _ in
            if !languages.isEmpty {
                throw NSError(domain: VNErrorDomain, code: VNErrorCode.invalidArgument.rawValue)
            }
            return []
        }
        _ = try await stub.executor().recognize(
            in: makeImage(), preferredLanguages: ["zh-Hans", "ja-JP"]
        )
        XCTAssertEqual(stub.modes, [.accurate, .accurate])
        XCTAssertEqual(stub.languages, [["zh-Hans", "ja-JP"], []])
    }

    func testRejectedCombinationRetryIsBoundedByTheSameAttempt() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, languages, mode, _ in
            if mode == .accurate {
                if !languages.isEmpty {
                    throw NSError(domain: VNErrorDomain, code: VNErrorCode.invalidArgument.rawValue)
                }
                _ = release.wait(timeout: .now() + 3)
            }
            return []
        }
        _ = try await stub.executor(accurateTimeout: 0.05).recognize(
            in: makeImage(), preferredLanguages: ["ja-JP", "en-US"]
        )
        XCTAssertEqual(stub.modes, [.accurate, .accurate, .fast])
        XCTAssertEqual(stub.languages, [["ja-JP", "en-US"], [], ["en-US"]])
    }

    func testEmptyAccurateResultDoesNotTriggerFallback() async throws {
        let stub = OCRRecognizerStub { _, _, _, _ in [] }
        _ = try await stub.executor().recognize(in: makeImage(), preferredLanguages: ["en-US"])
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testUnrelatedAndCancellationErrorsDoNotTriggerFallback() async throws {
        let errors: [Error] = [
            NSError(domain: VNErrorDomain, code: VNErrorCode.invalidImage.rawValue),
            NSError(domain: VNErrorDomain, code: VNErrorCode.requestCancelled.rawValue),
            CancellationError(),
        ]
        for expected in errors {
            let stub = OCRRecognizerStub { _, _, _, _ in throw expected }
            do {
                _ = try await stub.executor().recognize(in: makeImage(), preferredLanguages: ["en-US"])
                XCTFail("Expected error")
            } catch {
                XCTAssertEqual(stub.modes, [.accurate])
            }
        }
    }

    func testFailedFallbackStillAllowsAnotherAccurateAttempt() async throws {
        let stub = OCRRecognizerStub { _, _, _, _ in throw Self.engineFailure }
        let executor = stub.executor()
        for _ in 0..<2 {
            do {
                _ = try await executor.recognize(in: makeImage(), preferredLanguages: ["en-US"])
                XCTFail("Expected error")
            } catch {}
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast, .accurate, .fast])
    }

    func testCancellationBetweenAccurateFailureAndFallbackStopsRetry() async throws {
        let stub = OCRRecognizerStub { _, _, _, cancellation in
            cancellation.cancel()
            throw Self.engineFailure
        }
        do {
            _ = try await stub.executor().recognize(in: makeImage(), preferredLanguages: ["en-US"])
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testActiveCancellationReachesVisionRequestAndSuppressesSuccess() async throws {
        let started = expectation(description: "Vision started")
        let release = DispatchSemaphore(value: 0)
        let request = OCRCancellationSpyRequest()
        let stub = OCRRecognizerStub { _, _, _, cancellation in
            try cancellation.register(request)
            defer { cancellation.unregister() }
            started.fulfill()
            guard release.wait(timeout: .now() + 3) == .success else { throw Self.engineFailure }
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let task = Task { try await executor.recognize(in: image, preferredLanguages: ["en-US"]) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        XCTAssertTrue(request.wasCancelled)
        release.signal()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation rather than stale success")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testAccurateTimeoutFallsBackWithoutWaitingForPhysicalCallToExit() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { _ = release.wait(timeout: .now() + 3) }
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05)
        _ = try await executor.recognize(in: makeImage(), preferredLanguages: ["en-US"])
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        XCTAssertEqual(stub.maximumConcurrentAttempts, 2)
    }

    func testAccurateRecognitionCanFinishAfterFastFallbackTimesOut() async throws {
        let releaseAccurate = DispatchSemaphore(value: 0)
        let releaseFast = DispatchSemaphore(value: 0)
        defer { releaseAccurate.signal(); releaseFast.signal() }
        let stub = OCRRecognizerStub { _, _, mode, cancellation in
            if mode == .fast {
                _ = releaseFast.wait(timeout: .now() + 3)
                return []
            }
            _ = releaseAccurate.wait(timeout: .now() + 3)
            try cancellation.checkCancellation()
            return [VNRecognizedTextObservation(boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1))]
        }
        let executor = stub.executor(accurateTimeout: 0.05, fastTimeout: 0.05, accurateCompletionTimeout: 1)
        let result = try await executor.recognize(in: makeImage(), preferredLanguages: ["en-US"]) { mode in
            XCTAssertEqual(mode, .fast)
            releaseAccurate.signal()
        }

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(stub.modes, [.accurate, .fast])
    }

    func testFastResultDoesNotWaitForExtendedAccurateDeadline() async throws {
        let releaseAccurate = DispatchSemaphore(value: 0)
        defer { releaseAccurate.signal() }
        let accurateRequest = OCRCancellationSpyRequest()
        let stub = OCRRecognizerStub { _, _, mode, cancellation in
            if mode == .accurate {
                try cancellation.register(accurateRequest)
                defer { cancellation.unregister() }
                _ = releaseAccurate.wait(timeout: .now() + 3)
                return []
            }
            return [VNRecognizedTextObservation(boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1))]
        }
        let executor = stub.executor(accurateTimeout: 0.05, accurateCompletionTimeout: 1)
        let result = try await executor.recognize(in: makeImage(), preferredLanguages: ["en-US"]) { mode in
            XCTFail("Unexpected OCR failure in \(mode)")
        }

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        XCTAssertTrue(accurateRequest.wasCancelled)
    }

    func testStalledAccurateLaneCannotAccumulateWorkers() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { _ = release.wait(timeout: .now() + 3) }
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05)
        let image = try makeImage()
        for _ in 0..<10 {
            _ = try await executor.recognize(in: image, preferredLanguages: ["en-US"])
        }
        XCTAssertEqual(stub.modes.filter { $0 == .accurate }.count, 1)
        XCTAssertEqual(stub.modes.filter { $0 == .fast }.count, 10)
        XCTAssertEqual(stub.maximumConcurrentAttempts, 2)
    }

    func testUnsupportedLanguageTimesOutWithoutEnglishFallback() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, _, _ in
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        do {
            _ = try await stub.executor(accurateTimeout: 0.05).recognize(in: makeImage(), preferredLanguages: ["zh-Hans"])
            XCTFail("Expected accurate timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.accurate))
        }
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testBothStalledEnginesStayBoundedAndFailPromptly() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal(); release.signal() }
        let stub = OCRRecognizerStub { _, _, _, _ in
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        let executor = stub.executor(accurateTimeout: 0.05, fastTimeout: 0.05)
        let image = try makeImage()
        do {
            _ = try await executor.recognize(in: image, preferredLanguages: ["en-US"])
            XCTFail("Expected fast timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.fast))
        }
        for _ in 0..<10 {
            do {
                _ = try await executor.recognize(in: image, preferredLanguages: ["en-US"])
                XCTFail("Expected busy fast lane")
            } catch {
                XCTAssertEqual(error as? OCRExecutionError, .busy(.fast))
            }
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        XCTAssertEqual(stub.maximumConcurrentAttempts, 2)
    }

    func testCancellationFinishesBeforeUncooperativeRecognizerReturns() async throws {
        let started = expectation(description: "Recognizer started")
        let cancelled = expectation(description: "Cancellation delivered without waiting for Vision")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stub = OCRRecognizerStub { _, _, _, _ in
            started.fulfill()
            _ = release.wait(timeout: .now() + 3)
            return []
        }
        let executor = stub.executor()
        let image = try makeImage()
        let task = Task {
            do {
                _ = try await executor.recognize(in: image, preferredLanguages: ["en-US"])
                XCTFail("Expected cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
            cancelled.fulfill()
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        await fulfillment(of: [cancelled], timeout: 0.5)
        await task.value
        XCTAssertEqual(stub.modes, [.accurate])
    }

    func testLanguageCapabilityQueryIsCoveredByFastTimeout() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let executor = OCRRecognitionExecutor(
            fastTimeout: 0.05,
            supportedLanguages: { mode in
                guard mode == .fast else { return ["en-US"] }
                _ = release.wait(timeout: .now() + 3)
                return ["en-US"]
            },
            recognizer: { _, _, _, _ in throw Self.engineFailure }
        )
        do {
            _ = try await executor.recognize(in: makeImage(), preferredLanguages: ["en-US"])
            XCTFail("Expected metadata query timeout")
        } catch {
            XCTAssertEqual(error as? OCRExecutionError, .timedOut(.fast))
        }
    }

    func testEngineClassifierHandlesWrappedFailureAndRejectsWrappedCancellation() {
        XCTAssertTrue(OCRRecognitionExecutor.isEngineFailure(NSError(
            domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: Self.engineFailure]
        )))
        XCTAssertFalse(OCRRecognitionExecutor.isEngineFailure(NSError(
            domain: VNErrorDomain, code: VNErrorCode.operationFailed.rawValue,
            userInfo: [NSUnderlyingErrorKey: NSError(domain: VNErrorDomain, code: VNErrorCode.requestCancelled.rawValue)]
        )))
    }

    nonisolated private static var engineFailure: NSError {
        NSError(domain: "TextRecognition.CRImageReaderError", code: 1)
    }

    private func makeImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(context.makeImage())
    }
}

@MainActor
final class OCRPreparationTests: XCTestCase {
    func testEachTimedOutLaneRecoversOnceAfterItsOwnRequestExits() async throws {
        let accurateRelease = DispatchSemaphore(value: 0)
        let fastRelease = DispatchSemaphore(value: 0)
        defer {
            accurateRelease.signal()
            fastRelease.signal()
        }
        let recoveredAccurate = expectation(description: "Accurate recovery")
        let recoveredFast = expectation(description: "Fast recovery")
        recoveredAccurate.assertForOverFulfill = true
        recoveredFast.assertForOverFulfill = true

        let stub = OCRRecognizerStub { call, _, mode, _ in
            switch call {
            case 1:
                XCTAssertEqual(mode, .accurate)
                _ = accurateRelease.wait(timeout: .now() + 3)
            case 2:
                XCTAssertEqual(mode, .fast)
                _ = fastRelease.wait(timeout: .now() + 3)
            case 3, 4:
                if mode == .accurate {
                    recoveredAccurate.fulfill()
                } else {
                    recoveredFast.fulfill()
                }
                return [VNRecognizedTextObservation(boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1))]
            default:
                XCTAssertEqual(mode, .accurate)
            }
            return []
        }
        let service = OCRService(recognitionExecutor: stub.executor(accurateTimeout: 0.05, fastTimeout: 0.05))
        let image = try OCRService.preparationImage(language: "en")
        let languages = ["en-US"]

        do {
            _ = try await service.recognizeLines(in: image, preferredLanguages: languages)
            XCTFail("Expected fast timeout")
        } catch let error as OCRExecutionError {
            XCTAssertEqual(error, .timedOut(.fast))
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast])
        do {
            _ = try await service.recognizeLines(in: image, preferredLanguages: languages)
            XCTFail("Both lanes are still busy")
        } catch let error as OCRExecutionError {
            XCTAssertEqual(error, .busy(.fast))
        }
        XCTAssertEqual(stub.modes, [.accurate, .fast])

        fastRelease.signal()
        await fulfillment(of: [recoveredFast], timeout: 1)
        XCTAssertEqual(stub.modes, [.accurate, .fast, .fast])

        accurateRelease.signal()
        await fulfillment(of: [recoveredAccurate], timeout: 1)
        let ready = expectation(description: "Recovery publishes accurate readiness")
        let check = Task {
            while !service.isPrepared(preferredLanguages: languages), !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(5))
            }
            if !Task.isCancelled { ready.fulfill() }
        }
        defer { check.cancel() }
        await fulfillment(of: [ready], timeout: 1)
        _ = try await service.recognizeLines(in: image, preferredLanguages: languages)
        XCTAssertEqual(stub.modes, [.accurate, .fast, .fast, .accurate, .accurate])
    }

    func testWakeInvalidatesCachedProfilesAndOnlyPreparesCurrentLanguagesOnce() async throws {
        let (release, gate) = AsyncStream<Void>.makeStream()
        defer { gate.finish() }
        let started = expectation(description: "Wake preparation")
        started.assertForOverFulfill = true
        let original = ["en-US"]
        let current = ["ja-JP"]
        let service = OCRService { languages in
            if languages == current {
                started.fulfill()
                for await _ in release {}
            } else {
                XCTAssertEqual(languages, original)
            }
        }
        try await service.waitForPreparation(preferredLanguages: original) {}
        XCTAssertTrue(service.isPrepared(preferredLanguages: original))

        service.suspendPreparationForSleep()
        service.suspendPreparationForSleep()
        XCTAssertFalse(service.isPrepared(preferredLanguages: original))
        service.resumePreparationAfterWake(preferredLanguages: current)
        service.resumePreparationAfterWake(preferredLanguages: current)
        await fulfillment(of: [started], timeout: 1)
        XCTAssertFalse(service.isPrepared(preferredLanguages: current))

        gate.finish()
        try await service.waitForPreparation(preferredLanguages: current) {}
        XCTAssertTrue(service.isPrepared(preferredLanguages: current))
        XCTAssertFalse(service.isPrepared(preferredLanguages: original))
    }

    func testAccurateEngineErrorTriggersRecoveryEvenWhenFastFallbackSucceeds() async throws {
        let recovery = expectation(description: "Accurate engine recovery")
        recovery.assertForOverFulfill = true
        let wordImage = try XCTUnwrap(OCRService.preparationImage(language: "en").cropping(
            to: CGRect(x: 0, y: 0, width: 320, height: 100)
        ))
        let executor = OCRRecognitionExecutor { image, _, mode, _ in
            if mode == .fast {
                XCTAssertEqual(image.width, 320)
                return []
            }
            if image.width == 320 {
                throw NSError(domain: VNErrorDomain, code: VNErrorCode.internalError.rawValue)
            }
            recovery.fulfill()
            return []
        }
        let service = OCRService(recognitionExecutor: executor)

        let result = try await service.recognizeLines(in: wordImage, preferredLanguages: [])
        XCTAssertTrue(result.isEmpty)
        await fulfillment(of: [recovery], timeout: 1)
    }

    func testStartupAndBothOCRCallersSharePreparationThenRecognizeTheirSavedImages() async throws {
        let (release, gate) = AsyncStream<Void>.makeStream()
        let started = expectation(description: "Startup began preparing")
        started.assertForOverFulfill = true
        let wordRecognized = expectation(description: "Original word image reached Vision")
        let regionRecognized = expectation(description: "Original region image reached Vision")
        let executor = OCRRecognitionExecutor(recognizer: { image, _, mode, _ in
            XCTAssertEqual(mode, .accurate)
            switch image.width {
            case 320: wordRecognized.fulfill()
            case 640: regionRecognized.fulfill()
            default: XCTFail("Unexpected image width \(image.width)")
            }
            return []
        })
        let service = OCRService(recognitionExecutor: executor) { _ in
            started.fulfill()
            for await _ in release {}
        }
        defer { gate.finish() }
        service.startPreparation(preferredLanguages: ["en-US"])
        await fulfillment(of: [started], timeout: 2)
        XCTAssertFalse(service.isPrepared(preferredLanguages: ["en-US"]))

        let wordImage = try OCRService.preparationImage(language: "en").cropping(
            to: CGRect(x: 0, y: 0, width: 320, height: 100)
        )
        let regionImage = try OCRService.preparationImage(language: "en")
        let wordWaiting = expectation(description: "Word lookup waiting")
        let regionWaiting = expectation(description: "Region lookup waiting")
        let word = Task {
            try await service.waitForPreparation(preferredLanguages: ["en-US"]) { wordWaiting.fulfill() }
        }
        let region = Task {
            try await service.waitForPreparation(preferredLanguages: ["en-US"]) { regionWaiting.fulfill() }
        }
        await fulfillment(of: [wordWaiting, regionWaiting], timeout: 2)
        gate.finish()
        try await word.value
        try await region.value
        _ = try await service.recognizeWords(in: XCTUnwrap(wordImage), preferredLanguages: ["en-US"])
        _ = try await service.recognizeLines(in: regionImage, preferredLanguages: ["en-US"])
        await fulfillment(of: [wordRecognized, regionRecognized], timeout: 2)
        XCTAssertTrue(service.isPrepared(preferredLanguages: ["en-US"]))
        try await service.waitForPreparation(preferredLanguages: ["en-US"]) { XCTFail("Ready preferences must not wait") }
    }

    func testCancelledWaiterDoesNotCancelPreparationAndReorderedProfileWaitsItsTurn() async throws {
        let (releaseFirst, firstGate) = AsyncStream<Void>.makeStream()
        let firstStarted = expectation(description: "Original preferences started")
        let reorderedStarted = expectation(description: "Reordered preferences started")
        let original = ["en-US", "ja-JP"]
        let reordered = ["ja-JP", "en-US"]
        let service = OCRService { languages in
            if languages == original {
                firstStarted.fulfill()
                for await _ in releaseFirst {}
            } else {
                XCTAssertEqual(languages, reordered)
                reorderedStarted.fulfill()
            }
        }
        defer { firstGate.finish() }
        service.startPreparation(preferredLanguages: original)
        await fulfillment(of: [firstStarted], timeout: 2)
        let oldWaiting = expectation(description: "Old request waiting")
        let oldLookup = Task {
            try await service.waitForPreparation(preferredLanguages: original) { oldWaiting.fulfill() }
            XCTFail("Cancelled lookup resumed")
        }
        let newWaiting = expectation(description: "Reordered request waiting")
        let newLookup = Task {
            try await service.waitForPreparation(preferredLanguages: reordered) {
                XCTAssertFalse(service.isPrepared(preferredLanguages: reordered))
                newWaiting.fulfill()
            }
        }
        await fulfillment(of: [oldWaiting, newWaiting], timeout: 2)
        oldLookup.cancel()
        do {
            try await oldLookup.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertFalse(service.isPrepared(preferredLanguages: original))
        XCTAssertFalse(service.isPrepared(preferredLanguages: reordered))
        firstGate.finish()
        await fulfillment(of: [reorderedStarted], timeout: 2)
        try await newLookup.value
        XCTAssertTrue(service.isPrepared(preferredLanguages: original))
        XCTAssertTrue(service.isPrepared(preferredLanguages: reordered))
    }

    func testWaitDeadlineAllowsRecognitionAndFailedPreparationDoesNotRepeat() async throws {
        let (release, gate) = AsyncStream<Void>.makeStream()
        let called = expectation(description: "Preparation called once")
        called.assertForOverFulfill = true
        let stub = OCRRecognizerStub { _, _, mode, _ in
            if mode == .accurate { throw OCRExecutionError.timedOut(.accurate) }
            return []
        }
        let service = OCRService(recognitionExecutor: stub.executor(), preparationWait: .milliseconds(50)) { _ in
            called.fulfill()
            for await _ in release {}
            throw OCRExecutionError.timedOut(.accurate)
        }
        defer { gate.finish() }
        try await service.waitForPreparation(preferredLanguages: ["en-US"]) {}
        await fulfillment(of: [called], timeout: 2)
        XCTAssertFalse(service.isPrepared(preferredLanguages: ["en-US"]))
        _ = try await service.recognizeLines(in: OCRService.preparationImage(language: "en"), preferredLanguages: ["en-US"])
        XCTAssertEqual(stub.modes, [.accurate, .fast])

        try await service.waitForPreparation(preferredLanguages: ["en-US"]) {
            XCTFail("Another lookup must not wait again while the same preparation is stalled")
        }
        gate.finish()
        try await service.waitForPreparation(preferredLanguages: ["en-US"]) { XCTFail("Failed preferences must not wait again") }
        XCTAssertFalse(service.isPrepared(preferredLanguages: ["en-US"]))
    }
}

/// Explicit integration suite, run separately from deterministic recovery tests.
@MainActor
final class OCRVisionIntegrationTests: XCTestCase {
    func testVisionRecognizesSyntheticEnglish() async throws {
        let executor = OCRRecognitionExecutor()
        try await executor.prepare(preferredLanguages: ["en-US"])
        let observations = try await executor.recognize(in: makeTextImage(), preferredLanguages: ["en-US"])
        assertRecognizedHello(observations)
    }

    func testRealFastVisionRecognizesWhileAccurateWorkerIgnoresCancellation() async throws {
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let executor = OCRRecognitionExecutor(
            accurateTimeout: 0.05,
            recognizer: { image, preferredLanguages, mode, cancellation in
                if mode == .accurate {
                    _ = release.wait(timeout: .now() + 3)
                    return []
                }
                return try OCRRecognitionExecutor.performRecognition(
                    image: image, preferredLanguages: preferredLanguages, mode: mode, cancellation: cancellation
                )
            }
        )
        let observations = try await executor.recognize(in: makeTextImage(), preferredLanguages: ["en-US"])
        assertRecognizedHello(observations)
    }

    func testAutomaticVisionRecognizesMixedPreferencesAndAnUnlistedLanguage() async throws {
        let executor = OCRRecognitionExecutor(accurateTimeout: 60)
        let preferences = ["ja-JP", "zh-Hans", "en-US"]
        for (sample, expected) in [
            ("The small blue bird flies", "small blue bird"),
            ("文件 File 設定", "文件"),
            ("今日は晴れです", "晴れ"),
            ("Сегодня хорошая погода", "хорошая погода"),
        ] {
            let observations = try await executor.recognize(
                in: makeTextImage(sample), preferredLanguages: preferences
            )
            let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
            XCTAssertTrue(text.contains(expected), "Expected \(expected) in \(text)")
        }
    }

    func testVisionWordFindsBothInstalledEnglishDictionaries() async throws {
        let service = SystemDictionaryService()
        let dictionaryIDs: Set<String> = ["com.apple.dictionary.NOAD", "com.apple.dictionary.zh_CN-en.OCD"]
        let installed = await service.catalog() ?? []
        guard dictionaryIDs.isSubset(of: Set(installed.map(\.id))) else {
            throw XCTSkip("The test requires the New Oxford American and Oxford Chinese dictionaries")
        }
        let executor = OCRRecognitionExecutor()
        try await executor.prepare(preferredLanguages: [])
        let ocr = OCRService(recognitionExecutor: executor)
        let words = try await ocr.recognizeWords(in: makeTextImage("The small blue bird flies."), preferredLanguages: [])
        let word = try XCTUnwrap(words.first { $0.text == "bird" })
        let context = try XCTUnwrap(word.context)
        XCTAssertTrue(context.line.contains("small blue bird"))
        let language = OCRWordLanguage.detectLanguage(of: word.text, context: context)
        XCTAssertEqual(language, "en")
        let matches = await service.lookup(word.text, language: language, selectedIDs: dictionaryIDs)

        XCTAssertEqual(Set(matches.map(\.dictionary.id)), dictionaryIDs)
        XCTAssertTrue(matches.first { $0.dictionary.id == "com.apple.dictionary.NOAD" }?.definition.contains("vertebrate") == true)
        XCTAssertTrue(matches.first { $0.dictionary.id == "com.apple.dictionary.zh_CN-en.OCD" }?.definition.contains("鸟") == true)
    }

    private func makeTextImage(_ text: String = "hello translation") throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 900, height: 140, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 140))
        context.textPosition = CGPoint(x: 30, y: 55)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 48, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        CTLineDraw(CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: attributes)
        ), context)
        return try XCTUnwrap(context.makeImage())
    }

    private func assertRecognizedHello(_ observations: [VNRecognizedTextObservation]) {
        let text = observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        XCTAssertTrue(text.lowercased().contains("hello"), "Expected synthetic text to be recognized, got: \(text)")
    }
}

nonisolated private final class OCRRecognizerStub: @unchecked Sendable {
    private let lock = NSLock()
    private var attempts: [([String], OCRRecognitionMode)] = []
    private var active = 0
    private var maximumActive = 0
    private let action: @Sendable (Int, [String], OCRRecognitionMode, OCRRequestCancellation) throws -> [VNRecognizedTextObservation]

    init(action: @escaping @Sendable (Int, [String], OCRRecognitionMode, OCRRequestCancellation) throws -> [VNRecognizedTextObservation]) {
        self.action = action
    }

    var modes: [OCRRecognitionMode] { lock.withLock { attempts.map(\.1) } }
    var languages: [[String]] { lock.withLock { attempts.map(\.0) } }
    var maximumConcurrentAttempts: Int { lock.withLock { maximumActive } }

    func executor(
        accurateTimeout: TimeInterval = 1,
        fastTimeout: TimeInterval = 2,
        accurateCompletionTimeout: TimeInterval? = nil
    ) -> OCRRecognitionExecutor {
        OCRRecognitionExecutor(
            accurateTimeout: accurateTimeout,
            fastTimeout: fastTimeout,
            accurateCompletionTimeout: accurateCompletionTimeout,
            supportedLanguages: { mode in
                let fast = ["en-US", "fr-FR", "de-DE"]
                return mode == .fast ? fast : fast + ["zh-Hans", "zh-Hant", "ja-JP", "ko-KR"]
            },
            recognizer: { _, language, mode, cancellation in
                let call = self.lock.withLock {
                    self.attempts.append((language, mode))
                    self.active += 1
                    self.maximumActive = max(self.maximumActive, self.active)
                    return self.attempts.count
                }
                defer { self.lock.withLock { self.active -= 1 } }
                return try self.action(call, language, mode, cancellation)
            }
        )
    }
}

nonisolated private final class OCRCancellationSpyRequest: VNRequest, @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    var onCancel: (@Sendable () -> Void)?
    var wasCancelled: Bool { lock.withLock { cancelled } }

    override func cancel() {
        lock.withLock { cancelled = true }
        super.cancel()
        onCancel?()
    }
}
