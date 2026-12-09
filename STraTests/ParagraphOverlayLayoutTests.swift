import AppKit
import SwiftData
import XCTest
@testable import STra

@MainActor
final class OverlayDraggingTests: XCTestCase {
    func testDragHandleHitTestingUsesSuperviewCoordinatesAndAcceptsFirstClick() {
        let parent = NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
        let handle = OverlayDragHandleView(frame: CGRect(x: 40, y: 300, width: 220, height: 34))
        parent.addSubview(handle)
        handle.update(isEnabled: true, onDragBegin: {}, onDragEnd: {})
        XCTAssertTrue(handle.acceptsFirstMouse(for: nil))
        XCTAssertTrue(handle.hitTest(CGPoint(x: 100, y: 310)) === handle)
        XCTAssertNil(handle.hitTest(CGPoint(x: 10, y: 10)))
        handle.update(isEnabled: false, onDragBegin: {}, onDragEnd: {})
        XCTAssertNil(handle.hitTest(CGPoint(x: 100, y: 310)))
    }

    func testWordAndUnpinnedSentenceKeepDraggedPositionAcrossResultUpdates() async throws {
        let suite = "OverlayDraggingTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let container = try ModelContainer(for: WordRecord.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
        let controller = model.overlayWindowController
        defer { controller.hide() }
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let anchor = CGPoint(x: screen.midX - 200, y: screen.midY)
        for isSentence in [false, true] {
            controller.hide()
            model.overlayState = isSentence
                ? .paragraphResult(.init(originalText: "Hello", translationState: .loading))
                : .result(.init(word: "Hello", phonetic: nil, dictionarySections: [
                    .init(sourceType: .freeDictionaryAPI, state: .loading),
                ]))
            controller.show(at: anchor)
            let window = try XCTUnwrap(controller.window)
            XCTAssertTrue(window.isMovable)
            let original = window.frame
            let movedOrigin = CGPoint(x: original.minX + 120, y: original.minY + 40)
            model.beginOverlayDrag()
            XCTAssertTrue(controller.isManualPositioningActive)
            XCTAssertFalse(model.isParagraphOverlayPinned)
            window.setFrameOrigin(movedOrigin)
            controller.refreshLayoutIfNeeded(at: CGPoint(x: screen.minX + 100, y: screen.minY + 100))
            XCTAssertEqual(window.frame.origin, movedOrigin)
            model.endOverlayDrag()
            XCTAssertFalse(controller.isManualPositioningActive)
            XCTAssertTrue(controller.hasManualPosition)
            model.overlayState = isSentence
                ? .paragraphResult(.init(originalText: "Hello", translationState: .ready("你好")))
                : .result(.init(word: "Hello", phonetic: nil, dictionarySections: [
                    .init(sourceType: .freeDictionaryAPI, state: .ready(.init(
                        word: "Hello", phonetic: nil,
                        definitions: [.init(partOfSpeech: "", field: nil, meaning: "A greeting", translation: nil, examples: [])],
                        source: .freeDictionaryAPI, synonyms: []
                    ))),
                ]))
            controller.refreshLayoutIfNeeded(at: anchor)
            await Task.yield()
            XCTAssertEqual(window.frame.minX, movedOrigin.x, accuracy: 0.5)
            XCTAssertEqual(window.frame.minY, movedOrigin.y, accuracy: 0.5)
            XCTAssertFalse(model.isParagraphOverlayPinned)
            XCTAssertFalse(OverlayOutsideClickDismissalPolicy.shouldDismiss(
                mouseLocation: CGPoint(x: window.frame.midX, y: window.frame.midY),
                tapOverlayFrame: window.frame,
                isSentenceTranslationPresented: isSentence,
                isParagraphOverlayPinned: false,
                isRegionInteractionActive: false,
                protectedFrames: []
            ))
            XCTAssertTrue(OverlayOutsideClickDismissalPolicy.shouldDismiss(
                mouseLocation: CGPoint(x: original.minX + 10, y: original.midY),
                tapOverlayFrame: window.frame,
                isSentenceTranslationPresented: isSentence,
                isParagraphOverlayPinned: false,
                isRegionInteractionActive: false,
                protectedFrames: []
            ))
            controller.hide()
            XCTAssertFalse(controller.hasManualPosition)
        }
    }

    func testInPlaceImageKeepsDraggedFrameWhenTranslationArrivesAndResetsForNextLookup() throws {
        let controller = InPlaceImageTranslationWindowController()
        defer { controller.hide() }
        let sourceRect = CGRect(x: 200, y: 250, width: 300, height: 100)
        controller.show(content: .init(state: .loading, sourceRect: sourceRect))
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.isMovable)
        XCTAssertFalse(window.ignoresMouseEvents)
        controller.beginManualPositioning()
        let moved = sourceRect.offsetBy(dx: 120, dy: 60)
        window.setFrame(moved, display: true)
        controller.show(content: .init(state: .failed("Test result"), sourceRect: sourceRect))
        XCTAssertEqual(window.frame, moved)
        controller.endManualPositioning()
        controller.show(content: .init(state: .ready(Data()), sourceRect: sourceRect))
        XCTAssertEqual(window.frame, moved)
        controller.hide()
        controller.show(content: .init(state: .loading, sourceRect: sourceRect))
        XCTAssertEqual(window.frame, sourceRect)
    }
}

@MainActor
final class ParagraphOverlayScrollTests: XCTestCase {
    func testUnanchoredSentenceResultsStayOnScreenAndScrollToTheLastService() async throws {
        let screen = try XCTUnwrap(NSScreen.main).visibleFrame
        let suite = "ParagraphOverlayScrollTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = SettingsStore(defaults: defaults, loginItemStatus: false)
        let container = try ModelContainer(
            for: WordRecord.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(settings: settings, modelContext: container.mainContext, startsSystemServices: false)
        let controller = model.overlayWindowController
        defer { controller.hide() }
        let anchor = CGPoint(x: screen.midX, y: screen.midY)
        model.overlayState = .paragraphResult(ParagraphOverlayContent(translationState: .ready("Short translation")))
        controller.show(at: anchor)
        await Task.yield()

        let longText = Array(repeating: "This is a long translated paragraph that must remain readable.", count: 100).joined(separator: "\n")
        model.overlayState = .paragraphResult(ParagraphOverlayContent(
            translationState: .ready(longText),
            serviceResults: [.init(sourceType: .google, modelName: nil, state: .ready("Last service translation"))]
        ))
        await Task.yield()
        controller.refreshLayoutIfNeeded(at: anchor)
        let window = try XCTUnwrap(controller.window)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(window.frame.height, screen.height)
        XCTAssertGreaterThanOrEqual(window.frame.minY, screen.minY)
        XCTAssertLessThanOrEqual(window.frame.maxY, screen.maxY)

        func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { scrollView(in: $0) }.first
        }
        let scroll = try XCTUnwrap(scrollView(in: XCTUnwrap(window.contentView)))
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.frame.height, scroll.contentView.bounds.height)
        let bottom = document.bounds.maxY - scroll.contentView.bounds.height
        scroll.contentView.scroll(to: CGPoint(x: 0, y: bottom))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertEqual(scroll.contentView.bounds.maxY, document.bounds.maxY, accuracy: 1)

        controller.beginManualPositioning()
        controller.endManualPositioning()
        controller.refreshLayoutIfNeeded(at: anchor)
        XCTAssertGreaterThanOrEqual(window.frame.minY, screen.minY)
        XCTAssertLessThanOrEqual(window.frame.maxY, screen.maxY)

        model.overlayState = .paragraphResult(ParagraphOverlayContent(translationState: .ready("Short again")))
        await Task.yield()
        controller.refreshLayoutIfNeeded(at: anchor)
        XCTAssertLessThan(window.frame.height, screen.height / 2)
        XCTAssertNil(scrollView(in: try XCTUnwrap(window.contentView)))
    }
}

final class WordOverlayScrollLayoutTests: XCTestCase {
    func testOnlyOverflowUsesScrollingAndFitsOnOneSideOfTheCursor() {
        let screen = CGRect(x: 800, y: -500, width: 900, height: 800)
        let cursor = CGPoint(x: 1000, y: -100)
        XCTAssertNil(WordOverlayLayout.scrollHeight(naturalHeight: 260, anchor: cursor, screenFrame: screen))

        let height = WordOverlayLayout.scrollHeight(naturalHeight: 1200, anchor: cursor, screenFrame: screen)
        XCTAssertEqual(height, 338)

        let nearTop = CGPoint(x: 1000, y: 280)
        XCTAssertEqual(WordOverlayLayout.scrollHeight(naturalHeight: 1200, anchor: nearTop, screenFrame: screen), 700)
    }
}

final class ParagraphOverlayLayoutTests: XCTestCase {
    func testManualRegionSelectionPresentationKeepsBrowserFocusAndAcceptsInitialClick() {
        XCTAssertFalse(ManualRegionSelectionPresentationPolicy.activatesApplication)
        XCTAssertTrue(ManualRegionSelectionPresentationPolicy.acceptsFirstMouse)
    }

    func testParagraphHighlightResizeGeometryUsesStableScreenDeltaForAllCorners() {
        let startFrame = CGRect(x: 100, y: 200, width: 240, height: 80)
        let minimumSize = CGSize(width: 80, height: 24)
        let screenFrame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let delta = CGSize(width: 30, height: 20)

        XCTAssertEqual(
            ParagraphHighlightResizeGeometry.resizedFrame(
                from: startFrame,
                corner: .topLeft,
                screenDelta: delta,
                minimumSize: minimumSize,
                screenFrame: screenFrame
            ),
            CGRect(x: 130, y: 200, width: 210, height: 100)
        )
        XCTAssertEqual(
            ParagraphHighlightResizeGeometry.resizedFrame(
                from: startFrame,
                corner: .topRight,
                screenDelta: delta,
                minimumSize: minimumSize,
                screenFrame: screenFrame
            ),
            CGRect(x: 100, y: 200, width: 270, height: 100)
        )
        XCTAssertEqual(
            ParagraphHighlightResizeGeometry.resizedFrame(
                from: startFrame,
                corner: .bottomLeft,
                screenDelta: delta,
                minimumSize: minimumSize,
                screenFrame: screenFrame
            ),
            CGRect(x: 130, y: 220, width: 210, height: 60)
        )
        XCTAssertEqual(
            ParagraphHighlightResizeGeometry.resizedFrame(
                from: startFrame,
                corner: .bottomRight,
                screenDelta: delta,
                minimumSize: minimumSize,
                screenFrame: screenFrame
            ),
            CGRect(x: 100, y: 220, width: 270, height: 60)
        )
    }

    func testParagraphHighlightResizeGeometryPreservesOppositeCornerAtMinimumSize() {
        let startFrame = CGRect(x: 100, y: 200, width: 120, height: 60)
        let minimumSize = CGSize(width: 80, height: 24)
        let screenFrame = CGRect(x: 0, y: 0, width: 800, height: 600)

        let frame = ParagraphHighlightResizeGeometry.resizedFrame(
            from: startFrame,
            corner: .topLeft,
            screenDelta: CGSize(width: 100, height: 100),
            minimumSize: minimumSize,
            screenFrame: screenFrame
        )

        XCTAssertEqual(frame, CGRect(x: 140, y: 200, width: 80, height: 160))
    }

    func testParagraphHighlightCornerFeedbackStrengthensHoverAffordance() {
        let normal = ParagraphHighlightCornerFeedback.resolve(
            corner: .topLeft,
            hoveredCorner: nil,
            activeCorner: nil
        )
        let hovered = ParagraphHighlightCornerFeedback.resolve(
            corner: .topLeft,
            hoveredCorner: .topLeft,
            activeCorner: nil
        )

        XCTAssertEqual(normal.lineWidth, 2.5, accuracy: 0.001)
        XCTAssertFalse(normal.showsGrip)
        XCTAssertEqual(hovered.lineWidth, 3.5, accuracy: 0.001)
        XCTAssertTrue(hovered.showsGrip)
        XCTAssertGreaterThan(hovered.opacity, normal.opacity)
    }

    func testParagraphHighlightCornerFeedbackKeepsDraggingCornerProminent() {
        let feedback = ParagraphHighlightCornerFeedback.resolve(
            corner: .topLeft,
            hoveredCorner: .bottomRight,
            activeCorner: .topLeft
        )

        XCTAssertEqual(feedback.lineWidth, 4, accuracy: 0.001)
        XCTAssertEqual(feedback.gripDiameter, 7, accuracy: 0.001)
        XCTAssertTrue(feedback.showsGrip)
    }

    func testParagraphHighlightResizeHitTestingResolvesAllCornerHoverPoints() {
        let size = CGSize(width: 240, height: 80)
        let handleSize: CGFloat = 36

        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 1, y: 1),
                in: size,
                handleSize: handleSize
            ),
            .topLeft
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 239, y: 1),
                in: size,
                handleSize: handleSize
            ),
            .topRight
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 1, y: 79),
                in: size,
                handleSize: handleSize
            ),
            .bottomLeft
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 239, y: 79),
                in: size,
                handleSize: handleSize
            ),
            .bottomRight
        )
        XCTAssertNil(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 120, y: 40),
                in: size,
                handleSize: handleSize
            )
        )
    }

    func testParagraphHighlightResizeHitTestingClampsCornerRectsInsideOverlay() {
        let size = CGSize(width: 240, height: 80)
        let handleSize: CGFloat = 36

        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.handleRect(
                for: .topLeft,
                in: size,
                handleSize: handleSize
            ),
            CGRect(x: 0, y: 0, width: 36, height: 36)
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.handleRect(
                for: .bottomRight,
                in: size,
                handleSize: handleSize
            ),
            CGRect(x: 204, y: 44, width: 36, height: 36)
        )
    }

    func testParagraphHighlightResizeHitTestingChoosesNearestCornerWhenHotZonesOverlap() {
        let size = CGSize(width: 80, height: 24)
        let handleSize: CGFloat = 36

        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 1, y: 1),
                in: size,
                handleSize: handleSize
            ),
            .topLeft
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 1, y: 23),
                in: size,
                handleSize: handleSize
            ),
            .bottomLeft
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 79, y: 1),
                in: size,
                handleSize: handleSize
            ),
            .topRight
        )
        XCTAssertEqual(
            ParagraphHighlightResizeHitTesting.corner(
                at: CGPoint(x: 79, y: 23),
                in: size,
                handleSize: handleSize
            ),
            .bottomRight
        )
    }

    func testResolveKeepsPanelBelowWhenBelowSideFitsNaturalHeight() {
        let result = ParagraphOverlayLayout.resolve(
            naturalPanelHeight: 240,
            spaceBelow: 520,
            spaceAbove: 180
        )

        XCTAssertEqual(result.placement, .below)
        XCTAssertEqual(
            result.maxPanelHeight,
            520 - ParagraphOverlayLayout.gap - ParagraphOverlayLayout.edgeInset,
            accuracy: 0.001
        )
    }

    func testResolveUsesAboveWhenOnlyAboveSideFitsNaturalHeight() {
        let result = ParagraphOverlayLayout.resolve(
            naturalPanelHeight: 240,
            spaceBelow: 180,
            spaceAbove: 520
        )

        XCTAssertEqual(result.placement, .above)
        XCTAssertEqual(
            result.maxPanelHeight,
            520 - ParagraphOverlayLayout.gap - ParagraphOverlayLayout.edgeInset,
            accuracy: 0.001
        )
    }

    func testResolveChoosesLargerSideWhenNeitherSideFitsNaturalHeight() {
        let result = ParagraphOverlayLayout.resolve(
            naturalPanelHeight: 640,
            spaceBelow: 420,
            spaceAbove: 300
        )

        XCTAssertEqual(result.placement, .below)
        XCTAssertEqual(
            result.maxPanelHeight,
            420 - ParagraphOverlayLayout.gap - ParagraphOverlayLayout.edgeInset,
            accuracy: 0.001
        )
    }

    func testAttributedBuilderUsesHangingIndentForListItems() throws {
        let attributedText = ParagraphTextAttributedStringBuilder.build(
            text: "• Unlimited multi-agent parallel execution",
            font: .systemFont(ofSize: 13, weight: .medium),
            textColor: .labelColor,
            preferredLineHeight: 20
        )

        let style = try XCTUnwrap(
            attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        )

        XCTAssertEqual(style.firstLineHeadIndent, 0, accuracy: 0.001)
        XCTAssertGreaterThan(style.headIndent, 0)
    }

    func testAttributedBuilderKeepsPlainParagraphZeroIndent() throws {
        let attributedText = ParagraphTextAttributedStringBuilder.build(
            text: "Visual interface combined with command-line power",
            font: .systemFont(ofSize: 13, weight: .medium),
            textColor: .labelColor,
            preferredLineHeight: 20
        )

        let style = try XCTUnwrap(
            attributedText.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        )

        XCTAssertEqual(style.firstLineHeadIndent, 0, accuracy: 0.001)
        XCTAssertEqual(style.headIndent, 0, accuracy: 0.001)
    }

    func testParagraphFontSizingAllowsLimitedUpsizingFromPreferredSize() {
        let fontSize = ParagraphFontSizing.optimalFontSize(
            preferredFontSize: 14,
            originalText: "Master Plan",
            containerWidth: 520,
            horizontalPadding: 18
        )

        XCTAssertEqual(
            fontSize,
            min(14 * ParagraphFontSizing.preferredUpscaleFactor, ParagraphFontSizing.maxFontSize),
            accuracy: 0.01
        )
    }

    func testParagraphFontSizingKeepsOriginalLongestLineWithinAvailableWidth() {
        let originalText = "This original line should cap the display size before it wraps in the panel"
        let targetFontSize = min(18 * ParagraphFontSizing.preferredUpscaleFactor, ParagraphFontSizing.maxFontSize)
        let targetWidth = ParagraphFontSizing.maximumLineWidth(
            for: originalText,
            font: .systemFont(ofSize: targetFontSize, weight: .medium)
        )
        let availableWidth = floor(targetWidth * 0.7)
        let containerWidth = availableWidth + 36

        let fontSize = ParagraphFontSizing.optimalFontSize(
            preferredFontSize: 18,
            originalText: originalText,
            containerWidth: containerWidth,
            horizontalPadding: 18
        )

        XCTAssertLessThan(fontSize, targetFontSize)

        let measuredWidth = ParagraphFontSizing.maximumLineWidth(
            for: originalText,
            font: .systemFont(ofSize: fontSize, weight: .medium)
        )
        XCTAssertLessThanOrEqual(measuredWidth, availableWidth + 0.5)
    }

    func testParagraphFontSizingIgnoresTranslationLengthWhenUpsizingOriginalText() {
        let shortOriginal = "Master Plan"
        let fontSize = ParagraphFontSizing.optimalFontSize(
            preferredFontSize: 14,
            originalText: shortOriginal,
            containerWidth: 520,
            horizontalPadding: 18
        )

        XCTAssertGreaterThan(fontSize, 14)
    }

    func testOutsideClickPolicyDismissesPinnedParagraphOverlayOutsideProtectedFrames() {
        let shouldDismiss = OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 500, y: 500),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [
                CGRect(x: 100, y: 100, width: 200, height: 120),
                CGRect(x: 320, y: 100, width: 120, height: 40),
            ]
        )

        XCTAssertTrue(shouldDismiss)
    }

    func testOutsideClickPolicyKeepsOverlayClicks() {
        let shouldDismiss = OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 150, y: 150),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [CGRect(x: 100, y: 100, width: 200, height: 120)]
        )

        XCTAssertFalse(shouldDismiss)
    }

    func testOutsideClickPolicyKeepsParagraphRegionClicks() {
        let paragraphRect = CGRect(x: 320, y: 100, width: 120, height: 40)

        let shouldDismiss = OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 315, y: 118),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [
                CGRect(x: 100, y: 100, width: 200, height: 120),
                paragraphRect,
            ]
        )

        XCTAssertFalse(shouldDismiss)
    }

    func testOutsideClickPolicyKeepsHighlightWindowClicks() {
        let shouldDismiss = OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 330, y: 118),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [CGRect(x: 320, y: 100, width: 120, height: 40)]
        )

        XCTAssertFalse(shouldDismiss)
    }

    func testOutsideClickPolicyDoesNotDismissWhileParagraphRegionIsInteractive() {
        let shouldDismiss = OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 500, y: 500),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: true,
            protectedFrames: []
        )

        XCTAssertFalse(shouldDismiss)
    }

    func testOutsideClickPolicyIgnoresHiddenOrUnpinnedParagraphOverlay() {
        XCTAssertFalse(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 500, y: 500),
            isSentenceTranslationPresented: false,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: []
        ))

        XCTAssertFalse(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 500, y: 500),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: false,
            isRegionInteractionActive: false,
            protectedFrames: []
        ))
    }

    func testOutsideClickPolicyProtectsInPlaceTranslationFrame() {
        let inPlaceFrame = CGRect(x: 420, y: 240, width: 360, height: 100)

        XCTAssertFalse(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 500, y: 280),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [nil, nil, inPlaceFrame]
        ))

        XCTAssertTrue(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 900, y: 500),
            isSentenceTranslationPresented: true,
            isParagraphOverlayPinned: true,
            isRegionInteractionActive: false,
            protectedFrames: [nil, nil, inPlaceFrame]
        ))
    }

    func testPersistentSentencePresentationPolicyPresentsExistingTranslation() {
        XCTAssertEqual(
            PersistentSentencePresentationPolicy.resolve(
                isSentenceTranslationPresented: true,
                hasPendingRegionLookup: false,
                isRegionInteractionActive: false
            ),
            .presentNow
        )
    }

    func testPersistentSentencePresentationPolicyDefersDuringManualSelection() {
        XCTAssertEqual(
            PersistentSentencePresentationPolicy.resolve(
                isSentenceTranslationPresented: false,
                hasPendingRegionLookup: false,
                isRegionInteractionActive: true
            ),
            .deferUntilRegionCompletes
        )
    }

    func testPersistentSentencePresentationPolicyKeepsPendingImageLookup() {
        XCTAssertEqual(
            PersistentSentencePresentationPolicy.resolve(
                isSentenceTranslationPresented: false,
                hasPendingRegionLookup: true,
                isRegionInteractionActive: false
            ),
            .presentNow
        )
    }

    func testPersistentSentencePresentationPolicyDiscardsUnrelatedRelease() {
        XCTAssertEqual(
            PersistentSentencePresentationPolicy.resolve(
                isSentenceTranslationPresented: false,
                hasPendingRegionLookup: false,
                isRegionInteractionActive: false
            ),
            .discard
        )
    }

    func testPersistentOverlayApplicationActivationPolicyDismissesForAnotherApplication() {
        XCTAssertTrue(PersistentOverlayApplicationActivationPolicy.shouldDismiss(
            isPersistentOverlayPresented: true,
            sourceApplicationProcessIdentifier: 100,
            activatedApplicationProcessIdentifier: 200,
            ownApplicationProcessIdentifier: 300
        ))
    }

    func testPersistentOverlayApplicationActivationPolicyKeepsSourceApplication() {
        XCTAssertFalse(PersistentOverlayApplicationActivationPolicy.shouldDismiss(
            isPersistentOverlayPresented: true,
            sourceApplicationProcessIdentifier: 100,
            activatedApplicationProcessIdentifier: 100,
            ownApplicationProcessIdentifier: 300
        ))
    }

    func testPersistentOverlayApplicationActivationPolicyKeepsSTraActivation() {
        XCTAssertFalse(PersistentOverlayApplicationActivationPolicy.shouldDismiss(
            isPersistentOverlayPresented: true,
            sourceApplicationProcessIdentifier: 100,
            activatedApplicationProcessIdentifier: 300,
            ownApplicationProcessIdentifier: 300
        ))
    }

    func testPersistentOverlayApplicationActivationPolicyIgnoresTemporaryOverlay() {
        XCTAssertFalse(PersistentOverlayApplicationActivationPolicy.shouldDismiss(
            isPersistentOverlayPresented: false,
            sourceApplicationProcessIdentifier: 100,
            activatedApplicationProcessIdentifier: 200,
            ownApplicationProcessIdentifier: 300
        ))
    }

    func testOutsideClickDismissesTapOverlayJustBeyondItsFrame() {
        XCTAssertTrue(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 301, y: 150),
            tapOverlayFrame: CGRect(x: 100, y: 100, width: 200, height: 120),
            isSentenceTranslationPresented: false,
            isParagraphOverlayPinned: false,
            isRegionInteractionActive: false,
            protectedFrames: []
        ))
    }

    func testOutsideClickPolicyKeepsTapOverlayClicksInsideTheFrame() {
        XCTAssertFalse(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 150, y: 150),
            tapOverlayFrame: CGRect(x: 100, y: 100, width: 200, height: 120),
            isSentenceTranslationPresented: false,
            isParagraphOverlayPinned: false,
            isRegionInteractionActive: false,
            protectedFrames: []
        ))
    }

    func testOutsideClickPolicyIgnoresTapOverlayBeforeItHasAVisibleFrame() {
        XCTAssertFalse(OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: CGPoint(x: 150, y: 150),
            tapOverlayFrame: nil,
            isSentenceTranslationPresented: false,
            isParagraphOverlayPinned: false,
            isRegionInteractionActive: false,
            protectedFrames: []
        ))
    }

    func testEscapeMonitoringPolicyCoversPersistentParagraphAndTapKeptOverlays() {
        XCTAssertTrue(OverlayEscapeDismissalPolicy.shouldMonitor(
            isParagraphOverlayPresented: true,
            isTapKeptOverlayPresented: false
        ))

        XCTAssertTrue(OverlayEscapeDismissalPolicy.shouldMonitor(
            isParagraphOverlayPresented: false,
            isTapKeptOverlayPresented: true
        ))

        XCTAssertFalse(OverlayEscapeDismissalPolicy.shouldMonitor(
            isParagraphOverlayPresented: false,
            isTapKeptOverlayPresented: false
        ))
    }

    func testParagraphOverlayControlPolicyShowsCloseForTapKeptOverlay() {
        XCTAssertTrue(ParagraphOverlayControlPolicy.showsPinButton(
            isParagraphOverlayMode: true,
            isParagraphOverlayPinned: false,
            isTapKeptOverlay: false
        ))

        XCTAssertFalse(ParagraphOverlayControlPolicy.showsPinButton(
            isParagraphOverlayMode: true,
            isParagraphOverlayPinned: false,
            isTapKeptOverlay: true
        ))

        XCTAssertFalse(ParagraphOverlayControlPolicy.showsPinButton(
            isParagraphOverlayMode: true,
            isParagraphOverlayPinned: true,
            isTapKeptOverlay: false
        ))
    }

    func testWordOverlayHeaderLayoutReservesControlsOutsideIdentityGroup() {
        let metrics = WordOverlayHeaderLayoutPolicy.resolve(
            panelWidth: 380,
            horizontalPadding: 18,
            controlGroupWidth: 54,
            gapBetweenIdentityAndControls: 12
        )

        XCTAssertEqual(metrics.identityGroupMaxWidth, 278, accuracy: 0.001)
        XCTAssertEqual(metrics.titleMaxWidth, 278, accuracy: 0.001)
    }

    func testWordOverlayHeaderLayoutKeepsPhoneticBadgeReadable() {
        let metrics = WordOverlayHeaderLayoutPolicy.resolve(
            panelWidth: 380,
            horizontalPadding: 18,
            controlGroupWidth: 54,
            gapBetweenIdentityAndControls: 12
        )

        XCTAssertFalse(metrics.allowsPhoneticBadgeHorizontalCompression)
    }

    func testWordOverlayHeaderLayoutNormalizesDisplayedPhonetic() {
        XCTAssertEqual(
            WordOverlayHeaderLayoutPolicy.displayedPhonetic("  pəˈtɪkjʊlə  "),
            "pəˈtɪkjʊlə"
        )
        XCTAssertNil(WordOverlayHeaderLayoutPolicy.displayedPhonetic(" \n\t "))
        XCTAssertNil(WordOverlayHeaderLayoutPolicy.displayedPhonetic(nil))
    }

    func testOriginalVisibilityShowsEditableOriginalWhenHideSettingIsOffAndOverlayIsPinned() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true,
            isParagraphOverlayPinned: true,
            hidesOriginalTextSetting: false,
            isOriginalEditorExpanded: false,
            isManualInputFallback: false
        )

        XCTAssertTrue(decision.showsOriginalTextRegion)
        XCTAssertTrue(decision.usesEditableOriginalText)
        XCTAssertFalse(decision.showsOriginalEditorToggle)
        XCTAssertFalse(decision.hidesOriginalTextRegion)
    }

    func testOriginalVisibilityHidesOriginalWhenHideSettingIsOnAndPinnedEditorIsCollapsed() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true,
            isParagraphOverlayPinned: true,
            hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: false,
            isManualInputFallback: false
        )

        XCTAssertFalse(decision.showsOriginalTextRegion)
        XCTAssertFalse(decision.usesEditableOriginalText)
        XCTAssertTrue(decision.showsOriginalEditorToggle)
        XCTAssertTrue(decision.hidesOriginalTextRegion)
    }

    func testOriginalVisibilityShowsEditableFallbackWhenHideSettingIsOnAndPinnedOriginalTextIsMissing() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: false,
            isParagraphOverlayPinned: true,
            hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: false,
            isManualInputFallback: false
        )

        XCTAssertTrue(decision.showsOriginalTextRegion)
        XCTAssertTrue(decision.usesEditableOriginalText)
        XCTAssertFalse(decision.showsOriginalEditorToggle)
        XCTAssertFalse(decision.hidesOriginalTextRegion)
    }

    func testOriginalVisibilityKeepsManualInputFallbackVisibleAfterTextEntry() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true,
            isParagraphOverlayPinned: true,
            hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: false,
            isManualInputFallback: true
        )

        XCTAssertTrue(decision.showsOriginalTextRegion)
        XCTAssertTrue(decision.usesEditableOriginalText)
        XCTAssertFalse(decision.showsOriginalEditorToggle)
        XCTAssertFalse(decision.hidesOriginalTextRegion)
    }

    func testOriginalVisibilityShowsEditableOriginalWhenHideSettingIsOnAndPinnedEditorIsExpanded() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true,
            isParagraphOverlayPinned: true,
            hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: true,
            isManualInputFallback: false
        )

        XCTAssertTrue(decision.showsOriginalTextRegion)
        XCTAssertTrue(decision.usesEditableOriginalText)
        XCTAssertTrue(decision.showsOriginalEditorToggle)
        XCTAssertFalse(decision.hidesOriginalTextRegion)
    }

    func testOriginalVisibilityHidesOriginalWhenHideSettingIsOnAndOverlayIsNotPinned() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true,
            isParagraphOverlayPinned: false,
            hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: true,
            isManualInputFallback: false
        )

        XCTAssertFalse(decision.showsOriginalTextRegion)
        XCTAssertFalse(decision.usesEditableOriginalText)
        XCTAssertFalse(decision.showsOriginalEditorToggle)
        XCTAssertTrue(decision.hidesOriginalTextRegion)
    }

    func testOriginalVisibilityShowsOriginalWhenNoTranslationOutputExists() {
        let decision = ParagraphOriginalVisibilityPolicy.resolve(
            hasOriginalText: true,
            isParagraphOverlayPinned: false,
            hidesOriginalTextSetting: true,
            isOriginalEditorExpanded: false,
            isManualInputFallback: false,
            hasTranslationOutput: false
        )

        XCTAssertTrue(decision.showsOriginalTextRegion)
        XCTAssertFalse(decision.usesEditableOriginalText)
        XCTAssertFalse(decision.showsOriginalEditorToggle)
        XCTAssertFalse(decision.hidesOriginalTextRegion)
    }
}
