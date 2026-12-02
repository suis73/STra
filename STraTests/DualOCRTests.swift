import AppKit
import CoreText
import XCTest
@testable import STra

@MainActor
final class DualOCRTests: XCTestCase {
    func testBundledLocalOCRRecognizesTextWithoutVision() async throws {
        let width = 1_200
        let height = 120
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.textPosition = CGPoint(x: 20, y: 45)
        let sample = NSAttributedString(string: "The quick brown fox jumps over the lazy dog.", attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 36, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ])
        CTLineDraw(CTLineCreateWithAttributedString(sample), context)
        let image = try XCTUnwrap(context.makeImage())
        let lines = await LocalOCREngine().recognizeRegion(in: image)
        let text = try XCTUnwrap(lines).map(\.text).joined(separator: " ")
        XCTAssertTrue(text.lowercased().contains("quick brown fox"), text)
    }

    private func arbitration() -> OCRArbitration<String> {
        OCRArbitration { $0.isEmpty ? nil : $0 }
    }

    func testVisionWinsBeforePreferenceDeadline() {
        var race = arbitration()
        guard case .wait = race.receive(.local("bird")),
              case .finish("birds") = race.receive(.vision("birds")) else {
            return XCTFail("Vision should win inside the preference window")
        }
    }

    func testLocalCanAppearOnDeadlineOrLater() {
        var early = arbitration()
        guard case .wait = early.receive(.local("bird")),
              case .show("bird") = early.receive(.preferenceExpired) else {
            return XCTFail("Local should appear when the preference window expires")
        }

        var late = arbitration()
        guard case .wait = late.receive(.preferenceExpired),
              case .show("bird") = late.receive(.local("bird")) else {
            return XCTFail("Local should appear as soon as it is eligible")
        }
    }

    func testValidationPreservesEquivalentTextAndCorrectsDifferences() {
        var race = arbitration()
        _ = race.receive(.preferenceExpired)
        _ = race.receive(.local("café  bird"))
        guard case .finish("café  bird") = race.receive(.vision("cafe\u{301}\nbird")) else {
            return XCTFail("Equivalent text should preserve the provisional lookup")
        }

        var different = arbitration()
        _ = different.receive(.preferenceExpired)
        _ = different.receive(.local("bird"))
        guard case .finish("Bird!") = different.receive(.vision("Bird!")) else {
            return XCTFail("Case and punctuation changes should correct the lookup")
        }
    }

    func testValidationTimeoutAndEmptyVisionKeepProvisionalText() {
        for event: OCRArbitration<String>.Event in [.validationExpired, .vision("")] {
            var race = arbitration()
            _ = race.receive(.preferenceExpired)
            _ = race.receive(.local("bird"))
            guard case .finish("bird") = race.receive(event) else {
                return XCTFail("Keep eligible provisional text if Vision cannot verify it")
            }
        }
    }

    func testUnknownScriptMustUseVision() {
        var race = arbitration()
        _ = race.receive(.preferenceExpired)
        guard case .wait = race.receive(.local(nil)),
              case .finish("한국어") = race.receive(.vision("한국어")) else {
            return XCTFail("Ineligible local OCR should never be shown")
        }
    }

    func testUnusableVisionLeavesLocalAsFinalResult() {
        var race = arbitration()
        _ = race.receive(.local("bird"))
        _ = race.receive(.vision(""))
        guard case .finishWithLocal("bird") = race.receive(.preferenceExpired) else {
            return XCTFail("A finished Vision request cannot verify eligible local text")
        }
    }

    func testCommitCanOnlyResolveOnce() async {
        let commit = OCRPresentationCommit()
        commit.resolve(accept: true)
        commit.resolve(accept: false)
        let accepted = await commit.accepted()
        XCTAssertTrue(accepted)
    }

    func testOnlyAcceptedVersionRunsCopySpeechAndLearning() async {
        let discarded = OCRPresentationCommit()
        let accepted = OCRPresentationCommit()
        var copied: [String] = []
        var spoken: [String] = []
        var learned: [String] = []

        for (word, commit) in [("bird", discarded), ("birds", accepted)] {
            commit.resolve(accept: word == "birds")
            await LearningLookupPersistenceCoordinator.run(
                recordLookup: {
                    guard await commit.accepted() else { return }
                    copied.append(word)
                    spoken.append(word)
                    learned.append(word)
                },
                awaitResults: {},
                isCurrent: { word == "birds" },
                makeFinalCommit: { nil },
                updateDefinition: { _ in XCTFail("No definition in this test") }
            )
        }

        XCTAssertEqual(copied, ["birds"])
        XCTAssertEqual(spoken, ["birds"])
        XCTAssertEqual(learned, ["birds"])
    }

    func testClosingLookupPreventsLateVisionCorrection() async {
        let (displayed, notification) = AsyncStream<Void>.makeStream()
        let task = Task {
            await DualOCR.run(
                timing: OCRTiming(preference: 0),
                text: { $0 },
                vision: {
                    try? await Task.sleep(for: .seconds(5))
                    return "corrected"
                },
                local: { "provisional" },
                show: { _ in notification.yield(()) }
            )
        }
        for await _ in displayed { break }
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
    }
}
