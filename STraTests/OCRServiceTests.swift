import XCTest
@testable import STra

final class OCRServiceTests: XCTestCase {
    func testTokenTextsExtractsEnglishAndChineseWithoutLanguageHint() {
        let tokens = OCRService.tokenTexts(in: "HelloWorld 你好")

        XCTAssertEqual(tokens, ["Hello", "World", "你好"])
    }

    func testTokenTextsUsesChineseWordBoundariesForChineseSentence() {
        let sentence = "为什么很多人不相信农村老年人要养老金只有200块"
        let tokens = OCRService.tokenTexts(in: sentence)

        XCTAssertFalse(tokens.contains(sentence))
        XCTAssertTrue(tokens.contains("为什么"))
        XCTAssertTrue(tokens.contains("农村"))
        XCTAssertTrue(tokens.contains("老年人"))
        XCTAssertTrue(tokens.contains("养老金"))
    }

    func testTokenTextsUsesChineseWordBoundariesInMixedScriptSentence() {
        let sentence = "生产环境的 Mysql 和 Redis 都是部署在哪里的呢"
        let tokens = OCRService.tokenTexts(in: sentence)

        XCTAssertTrue(tokens.contains("Mysql"))
        XCTAssertTrue(tokens.contains("Redis"))
        XCTAssertTrue(tokens.contains("部署"))
    }

    func testTokenTextsUsesChineseWordBoundariesForProductFeatureLabels() {
        let labels = [
            "用户登录": ["用户", "登录"],
            "权限管理": ["权限", "管理"],
            "审计日志管理": ["审计", "日志", "管理"],
            "多数据源管理": ["多", "数据", "源", "管理"],
        ]

        for (label, expectedTokens) in labels {
            let tokens = OCRService.tokenTexts(in: label)

            XCTAssertFalse(tokens.contains(label), "Expected '\(label)' to be split into word tokens")
            for expectedToken in expectedTokens {
                XCTAssertTrue(
                    tokens.contains(expectedToken),
                    "Expected '\(label)' tokens \(tokens) to contain '\(expectedToken)'"
                )
            }
        }
    }

    func testTokenTextsRecoversEnglishWordSkippedByTokenizerInMixedText() {
        let tokens = OCRService.tokenTexts(in: "1.词典选择：Apple Dictionary，原词典内容：")

        XCTAssertTrue(tokens.contains("Apple"))
        XCTAssertTrue(tokens.contains("Dictionary"))
    }

    func testTokenTextsKeepsNonLatinLetterTokens() {
        let tokens = OCRService.tokenTexts(in: "東京 test")

        XCTAssertTrue(tokens.contains("東京"))
        XCTAssertTrue(tokens.contains("test"))
    }

    func testTokenTextsKeepsKanjiAndKanaTogetherWithinJapaneseWords() {
        XCTAssertEqual(OCRService.tokenTexts(in: "食べる・書く"), ["食べる", "書く"])
        XCTAssertEqual(OCRService.tokenTexts(in: "取り消す CancelAction"), ["取り消す", "Cancel", "Action"])
    }

    func testTokenTextsSplitsHyphenatedEnglishKeys() {
        let tokens = OCRService.tokenTexts(in: "embedding-dimension:")

        XCTAssertEqual(tokens, ["embedding", "dimension"])
    }

    func testTokenTextsSplitsCodeLikeValues() {
        XCTAssertEqual(OCRService.tokenTexts(in: "embedding-model:"), ["embedding", "model"])
        XCTAssertEqual(OCRService.tokenTexts(in: "embedding-url:"), ["embedding", "url"])
        XCTAssertEqual(OCRService.tokenTexts(in: "embeddingProvider:"), ["embedding", "Provider"])
        XCTAssertEqual(OCRService.tokenTexts(in: "qwen3-embedding:4b"), ["qwen", "embedding", "b"])
        XCTAssertEqual(OCRService.tokenTexts(in: "http://localhost:11434"), ["http", "localhost"])
    }

    func testResolvedTokenBoundingBoxPrefersValidPreciseBox() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.42, y: 0.41, width: 0.08, height: 0.07)
        let fallbackBox = CGRect(x: 0.38, y: 0.40, width: 0.12, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox
        )

        XCTAssertEqual(result, preciseBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenPreciseBoxEscapesParent() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.76, y: 0.41, width: 0.08, height: 0.07)
        let fallbackBox = CGRect(x: 0.52, y: 0.40, width: 0.12, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxKeepsCompatibleSubrangePreciseBox() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.39, y: 0.41, width: 0.20, height: 0.08)
        let fallbackBox = CGRect(x: 0.37, y: 0.40, width: 0.24, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, preciseBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxCoversParent() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = parentBox
        let fallbackBox = CGRect(x: 0.37, y: 0.40, width: 0.24, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxExtendsIntoSuffix() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let preciseBox = CGRect(x: 0.20, y: 0.40, width: 0.32, height: 0.10)
        let fallbackBox = CGRect(x: 0.20, y: 0.40, width: 0.20, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxExtendsIntoPrefix() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let preciseBox = CGRect(x: 0.20, y: 0.40, width: 0.32, height: 0.10)
        let fallbackBox = CGRect(x: 0.34, y: 0.40, width: 0.10, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxFallsBackWhenSubrangePreciseBoxTargetsDifferentSegment() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.60, height: 0.10)
        let preciseBox = CGRect(x: 0.10, y: 0.40, width: 0.27, height: 0.10)
        let fallbackBox = CGRect(x: 0.39, y: 0.40, width: 0.27, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true
        )

        XCTAssertEqual(result, fallbackBox)
    }

    func testResolvedTokenBoundingBoxKeepsPreciseBoxWhenCharacterFallbackDriftsInMixedScriptLine() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let preciseBox = CGRect(x: 0.62, y: 0.41, width: 0.08, height: 0.08)
        let fallbackBox = CGRect(x: 0.52, y: 0.40, width: 0.06, height: 0.10)

        let result = OCRService.resolvedTokenBoundingBox(
            preciseBox: preciseBox,
            fallbackBox: fallbackBox,
            parentBox: parentBox,
            isSubrange: true,
            allowsFallbackDrift: true
        )

        XCTAssertEqual(result, preciseBox)
    }

    func testSelectWordUsesPreciseMixedScriptBoxForChineseWord() {
        let parentBox = CGRect(x: 0.10, y: 0.40, width: 0.80, height: 0.10)
        let deploymentBox = OCRService.resolvedTokenBoundingBox(
            preciseBox: CGRect(x: 0.62, y: 0.41, width: 0.08, height: 0.08),
            fallbackBox: CGRect(x: 0.52, y: 0.40, width: 0.06, height: 0.10),
            parentBox: parentBox,
            isSubrange: true,
            allowsFallbackDrift: true
        )

        let words = [
            RecognizedWord(
                text: "是",
                boundingBox: CGRect(x: 0.54, y: 0.40, width: 0.04, height: 0.10)
            ),
            RecognizedWord(
                text: "部署",
                boundingBox: deploymentBox ?? .zero
            ),
        ]

        let selected = OCRService.selectWord(
            from: words,
            normalizedPoint: CGPoint(x: 0.65, y: 0.45)
        )

        XCTAssertEqual(selected?.text, "部署")
    }

    func testSelectWordPrefersStrictHitBeforeExpandedEarlierWord() {
        let words = [
            RecognizedWord(
                text: "用不了",
                boundingBox: CGRect(x: 0.365, y: 0.40, width: 0.15, height: 0.10)
            ),
            RecognizedWord(
                text: "突然",
                boundingBox: CGRect(x: 0.52, y: 0.40, width: 0.20, height: 0.10)
            ),
        ]

        let selected = OCRService.selectWord(
            from: words,
            normalizedPoint: CGPoint(x: 0.523, y: 0.45)
        )

        XCTAssertEqual(selected?.text, "突然")
    }

    func testSelectWordFallsBackToSmallToleranceWhenCursorIsJustOutsideBox() {
        let words = [
            RecognizedWord(
                text: "突然",
                boundingBox: CGRect(x: 0.52, y: 0.40, width: 0.12, height: 0.10)
            ),
        ]

        let selected = OCRService.selectWord(
            from: words,
            normalizedPoint: CGPoint(x: 0.517, y: 0.45)
        )

        XCTAssertEqual(selected?.text, "突然")
    }

    func testRecognizedRegionTextUsesReadingOrder() {
        let lines = [
            RecognizedTextLine(text: "Second row", boundingBox: CGRect(x: 0.1, y: 0.4, width: 0.4, height: 0.05)),
            RecognizedTextLine(text: "Right fragment", boundingBox: CGRect(x: 0.6, y: 0.7, width: 0.3, height: 0.05)),
            RecognizedTextLine(text: "Left fragment", boundingBox: CGRect(x: 0.1, y: 0.7, width: 0.3, height: 0.05)),
        ]

        XCTAssertEqual(OCRService.recognizedText(from: lines), "Left fragment\nRight fragment\nSecond row")
    }
}
