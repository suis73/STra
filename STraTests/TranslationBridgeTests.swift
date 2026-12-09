import Combine
import XCTest
@testable import STra

@MainActor
final class TranslationBridgeTests: XCTestCase {
    func testTimeoutFinishesWhenSystemTranslationNeverResponds() async {
        let bridge = TranslationBridge()
        let finished = expectation(description: "request timed out")
        let task = Task {
            do {
                _ = try await bridge.translate(text: "hello", source: nil, target: Locale.Language(identifier: "ja"), timeout: 0.02)
                XCTFail("Expected timeout")
            } catch TranslationError.timeout {
                finished.fulfill()
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }

        await fulfillment(of: [finished], timeout: 1)
        XCTAssertNil(bridge.activeRequest)
        bridge.cancelAllPendingRequests()
        await task.value
    }

    func testCancellingActiveRequestPromotesNextAndIgnoresLateResponse() async throws {
        let bridge = TranslationBridge()
        defer { bridge.cancelAllPendingRequests() }
        let cancelled = expectation(description: "active request cancelled")
        let first = Task {
            defer { cancelled.fulfill() }
            do {
                _ = try await bridge.translate(text: "first", source: nil, target: Locale.Language(identifier: "ja"))
                XCTFail("Expected cancellation")
            } catch {
                XCTAssertTrue(error is CancellationError)
            }
        }
        let firstRequest = try await waitForRequest(bridge, text: "first")
        let next = Task { try await bridge.translate(text: "next", source: nil, target: Locale.Language(identifier: "ja")) }
        first.cancel()
        await fulfillment(of: [cancelled], timeout: 1)

        let nextRequest = try await waitForRequest(bridge, text: "next")
        bridge.finishActiveRequest(id: firstRequest.id, result: .success("late response"))
        XCTAssertEqual(bridge.activeRequest?.id, nextRequest.id)
        bridge.finishActiveRequest(id: nextRequest.id, result: .success("translated"))
        let translated = try await next.value
        XCTAssertEqual(translated, "translated")
        await first.value
        XCTAssertNil(bridge.activeRequest)
    }

    func testQueuedRequestCanExpireWithoutBlockingOtherRequests() async throws {
        let bridge = TranslationBridge()
        defer { bridge.cancelAllPendingRequests() }
        let first = Task { try await bridge.translate(text: "first", source: nil, target: Locale.Language(identifier: "ja")) }
        let firstRequest = try await waitForRequest(bridge, text: "first")
        let expired = expectation(description: "queued request expired")
        let queued = Task {
            defer { expired.fulfill() }
            do {
                _ = try await bridge.translate(text: "queued", source: nil, target: Locale.Language(identifier: "ja"), timeout: 0.02)
                XCTFail("Expected timeout")
            } catch {
                XCTAssertTrue(error is TranslationError)
            }
        }
        await fulfillment(of: [expired], timeout: 1)
        XCTAssertEqual(bridge.activeRequest?.id, firstRequest.id)
        bridge.finishActiveRequest(id: firstRequest.id, result: .success("first result"))
        _ = try await first.value
        await queued.value
        XCTAssertNil(bridge.activeRequest)

        let next = Task { try await bridge.translate(text: "next", source: nil, target: Locale.Language(identifier: "ja")) }
        let nextRequest = try await waitForRequest(bridge, text: "next")
        bridge.finishActiveRequest(id: nextRequest.id, result: .success("next result"))
        let translated = try await next.value
        XCTAssertEqual(translated, "next result")
    }

    func testCancellationBeforeEnqueueLeavesNoRequest() async {
        let bridge = TranslationBridge()
        let task = Task { try await bridge.translate(text: "cancelled", source: nil, target: Locale.Language(identifier: "ja")) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertNil(bridge.activeRequest)
    }

    private func waitForRequest(_ bridge: TranslationBridge, text: String) async throws -> TranslationRequest {
        let appeared = expectation(description: "active request: \(text)")
        var request: TranslationRequest?
        let subscription = bridge.$activeRequest.sink {
            guard $0?.text == text else { return }
            request = $0
            appeared.fulfill()
        }
        await fulfillment(of: [appeared], timeout: 1)
        subscription.cancel()
        return try XCTUnwrap(request)
    }
}
