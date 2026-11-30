import CoreText
import CoreGraphics
import Foundation
import NaturalLanguage
import OSLog
import Vision

struct RecognizedWord: Equatable, Sendable {
    struct Context: Equatable, Sendable {
        let line: String
        let range: Range<String.Index>
    }

    var text: String
    var boundingBox: CGRect
    var context: Context? = nil
}

struct RecognizedTextLine: Equatable, Sendable {
    var text: String
    var boundingBox: CGRect
}

final class OCRService {
    private nonisolated static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "STra",
        category: "OCR"
    )

    private let recognitionExecutor: OCRRecognitionExecutor
    private let prepareVision: @Sendable ([String]) async throws -> Void
    private let preparationWait: Duration
    private var preparationResults: [[String]: Bool] = [:]
    private var expiredPreparationWaits: Set<[String]> = []
    private var preparationTasks: [OCRRecognitionMode: Task<Void, Never>] = [:]
    private var preparationWaiters: [UUID: AsyncStream<Void>.Continuation] = [:]
    private var preparationGeneration = 0
    private var isPreparationSuspended = false

    init(
        recognitionExecutor: OCRRecognitionExecutor = OCRRecognitionExecutor(accurateCompletionTimeout: 20),
        preparationWait: Duration = .seconds(60),
        prepareVision: (@Sendable ([String]) async throws -> Void)? = nil
    ) {
        self.recognitionExecutor = recognitionExecutor
        self.preparationWait = preparationWait
        self.prepareVision = prepareVision ?? { try await recognitionExecutor.prepare(preferredLanguages: $0) }
    }

    func isPrepared(preferredLanguages: [String]) -> Bool {
        preparationResults[preferredLanguages] == true
    }

    func startPreparation(preferredLanguages: [String]) {
        guard preparationResults[preferredLanguages] == nil else { return }
        startPreparation(preferredLanguages: preferredLanguages, mode: .accurate)
    }

    func suspendPreparationForSleep() {
        guard !isPreparationSuspended else { return }
        isPreparationSuspended = true
        preparationGeneration += 1
        preparationResults.removeAll()
        expiredPreparationWaits.removeAll()
        for task in preparationTasks.values { task.cancel() }
        preparationTasks.removeAll()
        for waiter in preparationWaiters.values { waiter.finish() }
    }

    func resumePreparationAfterWake(preferredLanguages: [String], eagerly: Bool = true) {
        guard isPreparationSuspended else { return }
        isPreparationSuspended = false
        if eagerly { startPreparation(preferredLanguages: preferredLanguages) }
    }

    private func startPreparation(preferredLanguages: [String], mode: OCRRecognitionMode) {
        guard !isPreparationSuspended, preparationTasks[mode] == nil else { return }
        let generation = preparationGeneration
        preparationTasks[mode] = Task(priority: .utility) { [weak self, prepareVision, recognitionExecutor] in
            let ready: Bool
            do {
                if mode == .accurate {
                    try await prepareVision(preferredLanguages)
                } else {
                    try await recognitionExecutor.prepare(preferredLanguages: preferredLanguages, mode: mode)
                }
                ready = true
            } catch {
                guard !Task.isCancelled else { return }
                Self.logger.warning(
                    "Vision OCR preparation failed mode=\(mode.rawValue, privacy: .public) preferred=\(preferredLanguages.joined(separator: ","), privacy: .public): \(String(describing: error), privacy: .public)"
                )
                ready = false
            }
            guard let self, self.preparationGeneration == generation else { return }
            self.preparationTasks[mode] = nil
            if ready {
                Self.logger.info("Vision OCR preparation completed mode=\(mode.rawValue, privacy: .public)")
            }
            if mode == .accurate {
                self.preparationResults[preferredLanguages] = ready
                self.expiredPreparationWaits.remove(preferredLanguages)
                for waiter in self.preparationWaiters.values { waiter.yield(()) }
            }
        }
    }

    func waitForPreparation(preferredLanguages: [String], onWait: () -> Void) async throws {
        try Task.checkCancellation()
        guard !isPreparationSuspended else { throw CancellationError() }
        guard preparationResults[preferredLanguages] == nil else { return }
        startPreparation(preferredLanguages: preferredLanguages)
        guard !expiredPreparationWaits.contains(preferredLanguages) else { return }
        let generation = preparationGeneration

        let id = UUID()
        let (updates, waiter) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        preparationWaiters[id] = waiter
        let deadline = Task { [preparationWait] in
            try await Task.sleep(for: preparationWait)
            waiter.finish()
        }
        defer {
            deadline.cancel()
            waiter.finish()
            preparationWaiters.removeValue(forKey: id)
        }

        onWait()
        for await _ in updates {
            try Task.checkCancellation()
            guard generation == preparationGeneration else { throw CancellationError() }
            if preparationResults[preferredLanguages] != nil { return }
            startPreparation(preferredLanguages: preferredLanguages)
        }
        try Task.checkCancellation()
        guard generation == preparationGeneration else { throw CancellationError() }
        if preparationResults[preferredLanguages] == nil {
            // Keep background preparation pending without delaying every later lookup.
            expiredPreparationWaits.insert(preferredLanguages)
        }
    }

    nonisolated private static func preparationKey(_ language: String) -> String {
        language.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-").lowercased()
    }

    nonisolated static func preparationImage(language: String) throws -> CGImage {
        let sample: String
        switch preparationKey(language) {
        case "zh-hans", "zh-cn", "zh": sample = "文字识别示例"
        case "zh-hant", "zh-tw", "zh-hk": sample = "文字辨識範例"
        default:
            switch Locale.Language(identifier: language).languageCode?.identifier {
            case "ja": sample = "文字認識のサンプルです"
            case "ko": sample = "문자 인식 예제입니다"
            case "fr": sample = "Exemple de reconnaissance"
            case "de": sample = "Beispiel für Texterkennung"
            case "es": sample = "Ejemplo de reconocimiento"
            case "it": sample = "Esempio di riconoscimento"
            case "pt": sample = "Exemplo de reconhecimento"
            case "ru": sample = "Пример распознавания текста"
            case "ar": sample = "مثال للتعرف على النص"
            case "th": sample = "ตัวอย่างการรู้จำข้อความ"
            case "vi": sample = "Ví dụ nhận dạng văn bản"
            default: sample = "Hello translation"
            }
        }

        let bounds = CGRect(x: 0, y: 0, width: 640, height: 100)
        guard let context = CGContext(
            data: nil, width: Int(bounds.width), height: Int(bounds.height),
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw CocoaError(.fileReadUnknown) }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(bounds)
        context.textPosition = CGPoint(x: 20, y: 38)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 32, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: sample, attributes: attributes)), context)
        guard let image = context.makeImage() else { throw CocoaError(.fileReadUnknown) }
        return image
    }

    func recognizeWords(in image: CGImage, preferredLanguages: [String]) async throws -> [RecognizedWord] {
        let observations = try await recognizeObservations(in: image, preferredLanguages: preferredLanguages)
        return OCRService.extractWords(from: observations)
    }

    func recognizeLines(in image: CGImage, preferredLanguages: [String]) async throws -> [RecognizedTextLine] {
        let observations = try await recognizeObservations(in: image, preferredLanguages: preferredLanguages)
        return OCRService.extractLines(from: observations)
    }

    private func recognizeObservations(
        in image: CGImage,
        preferredLanguages: [String]
    ) async throws -> [VNRecognizedTextObservation] {
        let generation = preparationGeneration
        return try await recognitionExecutor.recognize(in: image, preferredLanguages: preferredLanguages) { [weak self] mode in
            guard let self, !Task.isCancelled, !self.isPreparationSuspended,
                  self.preparationGeneration == generation, self.preparationTasks[mode] == nil else { return }
            if mode == .accurate {
                // Let foreground requests continue through the fast fallback while accurate OCR recovers.
                self.preparationResults[preferredLanguages] = false
            }
            self.startPreparation(preferredLanguages: preferredLanguages, mode: mode)
        }
    }

    nonisolated static func normalizedImageForVision(_ image: CGImage) -> CGImage {
        guard image.width > 0, image.height > 0 else {
            logger.error("OCR received an invalid image size")
            return image
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)

        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            logger.error("OCR image normalization could not create bitmap context")
            return image
        }

        context.interpolationQuality = .high
        context.draw(image, in: bounds)
        guard let normalizedImage = context.makeImage() else {
            logger.error("OCR image normalization could not create CGImage")
            return image
        }

        return normalizedImage
    }

    nonisolated private static func extractWords(
        from observations: [VNRecognizedTextObservation]
    ) -> [RecognizedWord] {
        #if DEBUG
        print("[OCR] ========== New OCR Result ==========")
        print("[OCR] Total observations: \(observations.count)")
        #endif

        var words: [RecognizedWord] = []
        for (obsIndex, observation) in observations.enumerated() {
            guard let candidate = observation.topCandidates(1).first else {
                continue
            }
            let text = candidate.string
            let refinedRanges = tokenRanges(in: text)

            #if DEBUG
            print("[OCR] Observation \(obsIndex): '\(text)', tokenized into \(refinedRanges.count) parts")
            for (i, range) in refinedRanges.enumerated() {
                print("[OCR]   Token \(i): '\(text[range])'")
            }
            #endif

            words.append(contentsOf: recognizedWords(
                from: observation,
                candidate: candidate,
                refinedRanges: refinedRanges
            ))
        }
        return words
    }

    nonisolated private static func recognizedWords(
        from observation: VNRecognizedTextObservation,
        candidate: VNRecognizedText,
        refinedRanges: [Range<String.Index>]
    ) -> [RecognizedWord] {
        let text = candidate.string
        let textBoundingBox = observation.boundingBox
        let allowsFallbackDrift = containsHanAndLatin(in: text)

        return refinedRanges.compactMap { refinedRange in
            let substring = text[refinedRange]
            guard containsLetter(in: substring) else {
                return nil
            }

            let preciseBox = preciseBoundingBox(for: refinedRange, in: candidate)
            let fallbackBox = boundingBoxByCharacterRatio(textBoundingBox, text: text, for: refinedRange)
            guard let boundingBox = resolvedTokenBoundingBox(
                preciseBox: preciseBox,
                fallbackBox: fallbackBox,
                parentBox: textBoundingBox,
                isSubrange: refinedRange != text.startIndex..<text.endIndex,
                allowsFallbackDrift: allowsFallbackDrift
            ) else {
                return nil
            }

            #if DEBUG
            print("[OCR]   '\(substring)' box: x=\(String(format: "%.4f", boundingBox.minX)), w=\(String(format: "%.4f", boundingBox.width))")
            #endif

            return RecognizedWord(
                text: String(substring),
                boundingBox: boundingBox,
                context: RecognizedWord.Context(line: text, range: refinedRange)
            )
        }
    }

    nonisolated static func extractLines(from observations: [VNRecognizedTextObservation]) -> [RecognizedTextLine] {
        observations.compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else {
                return nil
            }

            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                return nil
            }

            return RecognizedTextLine(text: text, boundingBox: observation.boundingBox)
        }
    }

    nonisolated static func recognizedText(from lines: [RecognizedTextLine]) -> String {
        lines
            .sorted { lhs, rhs in
                if abs(lhs.boundingBox.midY - rhs.boundingBox.midY) > 0.005 {
                    return lhs.boundingBox.midY > rhs.boundingBox.midY
                }
                return lhs.boundingBox.minX < rhs.boundingBox.minX
            }
            .map(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static let tokenCharacterSet = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    nonisolated private static let letterSet = CharacterSet.letters

    nonisolated static func tokenTexts(in text: String) -> [String] {
        tokenRanges(in: text).map { String(text[$0]) }
    }

    nonisolated static func tokenRanges(in text: String) -> [Range<String.Index>] {
        guard !text.isEmpty else { return [] }

        let fullRange = text.startIndex..<text.endIndex
        let tokenizerRanges = tokenizerWordRanges(in: text)

        guard !tokenizerRanges.isEmpty else {
            return scriptAwareTokenRanges(in: text, range: fullRange)
        }

        let tokenizerDerivedRanges = tokenizerRanges.flatMap { range in
            // Keep kanji and kana together only within an existing word boundary.
            scriptAwareTokenRanges(in: text, range: range, joinsKanaWithHan: true)
        }
        let scriptDerivedRanges = scriptAwareTokenRanges(in: text, range: fullRange)
        return mergedTokenRanges(
            preferredRanges: tokenizerDerivedRanges,
            fallbackRanges: scriptDerivedRanges
        )
    }

    nonisolated private static func tokenizerWordRanges(in text: String) -> [Range<String.Index>] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        if containsHanAndLatin(in: text), NLLanguageRecognizer.dominantLanguage(for: text) != .japanese {
            // A Latin word can make the tokenizer split adjacent Chinese text into single characters.
            tokenizer.setLanguage(.simplifiedChinese)
        }

        var ranges: [Range<String.Index>] = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            ranges.append(range)
            return true
        }
        return ranges
    }

    nonisolated private static func mergedTokenRanges(
        preferredRanges: [Range<String.Index>],
        fallbackRanges: [Range<String.Index>]
    ) -> [Range<String.Index>] {
        var merged: [Range<String.Index>] = []

        func appendNonOverlapping(_ ranges: [Range<String.Index>]) {
            for range in ranges {
                guard !merged.contains(where: { $0.overlaps(range) }) else { continue }
                merged.append(range)
            }
        }

        appendNonOverlapping(preferredRanges)
        appendNonOverlapping(fallbackRanges)

        return merged.sorted { lhs, rhs in
            lhs.lowerBound < rhs.lowerBound
        }
    }

    nonisolated private enum TokenKind {
        case latin
        case hanOrKana
        case otherLetter
    }

    nonisolated private static func scriptAwareTokenRanges(
        in text: String,
        range: Range<String.Index>,
        joinsKanaWithHan: Bool = false
    ) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var tokenStart: String.Index?
        var currentKind: TokenKind?

        func appendCurrentToken(endingAt end: String.Index) {
            guard let start = tokenStart, start < end, let kind = currentKind else { return }
            let tokenRange = start..<end
            switch kind {
            case .latin:
                ranges.append(contentsOf: refinedLatinTokenRanges(in: text[tokenRange]))
            case .hanOrKana, .otherLetter:
                ranges.append(tokenRange)
            }
        }

        var index = range.lowerBound
        while index < range.upperBound {
            let kind = tokenKind(for: text[index], joinsKanaWithHan: joinsKanaWithHan)

            if let kind {
                if tokenStart == nil {
                    tokenStart = index
                    currentKind = kind
                } else if currentKind != kind {
                    appendCurrentToken(endingAt: index)
                    tokenStart = index
                    currentKind = kind
                }
            } else {
                appendCurrentToken(endingAt: index)
                tokenStart = nil
                currentKind = nil
            }

            index = text.index(after: index)
        }

        appendCurrentToken(endingAt: range.upperBound)
        return ranges
    }

    nonisolated private static func tokenKind(for character: Character, joinsKanaWithHan: Bool) -> TokenKind? {
        if character.unicodeScalars.contains(where: { $0.properties.isIdeographic }) {
            return .hanOrKana
        }

        if isTokenCharacter(character) {
            return .latin
        }

        if character.unicodeScalars.contains(where: { letterSet.contains($0) }) {
            if joinsKanaWithHan,
               String(character).range(of: #"[\p{scx=Hiragana}\p{scx=Katakana}]"#, options: .regularExpression) != nil {
                return .hanOrKana
            }
            return .otherLetter
        }

        return nil
    }

    nonisolated private static func refinedLatinTokenRanges(in token: Substring) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        let indices = Array(token.indices)
        var tokenStart: String.Index?
        var previousCharacter: Character?

        for (position, index) in indices.enumerated() {
            let currentCharacter = token[index]
            let nextCharacter = position + 1 < indices.count ? token[indices[position + 1]] : nil

            if isTokenCharacter(currentCharacter) {
                if tokenStart == nil {
                    tokenStart = index
                } else if let previousCharacter, shouldSplitCamelCase(previous: previousCharacter, current: currentCharacter, next: nextCharacter) {
                    if let start = tokenStart {
                        ranges.append(start..<index)
                    }
                    tokenStart = index
                }
                previousCharacter = currentCharacter
            } else {
                if let start = tokenStart {
                    ranges.append(start..<index)
                    tokenStart = nil
                }
                previousCharacter = nil
            }
        }

        if let start = tokenStart {
            ranges.append(start..<token.endIndex)
        }

        return ranges
    }

    // 使用简单的字符比例计算边界框（最稳定的方法）
    nonisolated private static func boundingBoxByCharacterRatio(_ textBox: CGRect, text: String, for range: Range<String.Index>) -> CGRect? {
        let totalCount = text.count
        guard totalCount > 0 else { return nil }
        guard range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return nil }

        let startOffset = text.distance(from: text.startIndex, to: range.lowerBound)
        let endOffset = text.distance(from: text.startIndex, to: range.upperBound)

        guard endOffset > startOffset else { return nil }

        let startFraction = CGFloat(startOffset) / CGFloat(totalCount)
        let endFraction = CGFloat(endOffset) / CGFloat(totalCount)

        let x = textBox.minX + textBox.width * startFraction
        let width = textBox.width * (endFraction - startFraction)

        guard width > 0 else { return nil }

        return CGRect(x: x, y: textBox.minY, width: width, height: textBox.height)
    }

    nonisolated private static func preciseBoundingBox(
        for range: Range<String.Index>,
        in candidate: VNRecognizedText
    ) -> CGRect? {
        let preciseObservation = (try? candidate.boundingBox(for: range)) ?? nil
        return preciseObservation?.boundingBox
    }

    nonisolated static func resolvedTokenBoundingBox(
        preciseBox: CGRect?,
        fallbackBox: CGRect?,
        parentBox: CGRect,
        isSubrange: Bool = false,
        allowsFallbackDrift: Bool = false
    ) -> CGRect? {
        if let preciseBox, isValidTokenBoundingBox(preciseBox, within: parentBox) {
            if isSubrange,
               let fallbackBox,
               !isCompatibleSubrangeBoundingBox(
                preciseBox,
                fallbackBox: fallbackBox,
                parentBox: parentBox,
                allowsFallbackDrift: allowsFallbackDrift
               ) {
                return fallbackBox
            }

            return preciseBox
        }

        return fallbackBox
    }

    nonisolated private static func isValidTokenBoundingBox(_ box: CGRect, within parentBox: CGRect) -> Bool {
        guard box.width > 0, box.height > 0 else {
            return false
        }

        let containmentTolerance: CGFloat = 0.02
        let expandedParent = parentBox.insetBy(dx: -containmentTolerance, dy: -containmentTolerance)
        let topRight = CGPoint(x: box.maxX, y: box.maxY)

        return expandedParent.contains(box.origin)
            && expandedParent.contains(topRight)
    }

    nonisolated private static func isCompatibleSubrangeBoundingBox(
        _ box: CGRect,
        fallbackBox: CGRect,
        parentBox: CGRect,
        allowsFallbackDrift: Bool
    ) -> Bool {
        guard box.width > 0, fallbackBox.width > 0, parentBox.width > 0 else {
            return false
        }

        let coversMostOfParent = box.width >= parentBox.width * 0.8
        if coversMostOfParent && box.width > fallbackBox.width * 1.8 {
            return false
        }

        if allowsFallbackDrift {
            return box.width <= fallbackBox.width * 1.5
        }

        let horizontalEdgeTolerance = max(parentBox.width * 0.01, fallbackBox.width * 0.35)
        guard box.minX >= fallbackBox.minX - horizontalEdgeTolerance,
              box.maxX <= fallbackBox.maxX + horizontalEdgeTolerance else {
            return false
        }

        let horizontalOverlap = max(0, min(box.maxX, fallbackBox.maxX) - max(box.minX, fallbackBox.minX))
        let horizontalOverlapRatio = horizontalOverlap / min(box.width, fallbackBox.width)

        return horizontalOverlapRatio >= 0.35
    }

    // 使用 Core Text 测量实际字符宽度来计算边界框（备用方法）
    nonisolated private static func boundingBoxBySplittingWithCoreText(_ textBox: CGRect, text: String, for range: Range<String.Index>) -> CGRect? {
        guard range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else {
            return nil
        }

        // 使用系统字体来估算字符宽度
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font]

        // 计算整个字符串的宽度
        let fullAttrString = CFAttributedStringCreate(nil, text as CFString, attributes as CFDictionary)!
        let fullLine = CTLineCreateWithAttributedString(fullAttrString)
        let fullWidth = CTLineGetTypographicBounds(fullLine, nil, nil, nil)

        guard fullWidth > 0 else { return nil }

        // 计算前缀字符串的宽度
        let prefixRange = text.startIndex..<range.lowerBound
        let prefixString = String(text[prefixRange])
        var prefixWidth: Double = 0
        if !prefixString.isEmpty {
            let prefixAttrString = CFAttributedStringCreate(nil, prefixString as CFString, attributes as CFDictionary)!
            let prefixLine = CTLineCreateWithAttributedString(prefixAttrString)
            prefixWidth = CTLineGetTypographicBounds(prefixLine, nil, nil, nil)
        }

        // 计算目标子串的宽度
        let substring = String(text[range])
        let subAttrString = CFAttributedStringCreate(nil, substring as CFString, attributes as CFDictionary)!
        let subLine = CTLineCreateWithAttributedString(subAttrString)
        let subWidth = CTLineGetTypographicBounds(subLine, nil, nil, nil)

        guard subWidth > 0 else { return nil }

        let startFraction = CGFloat(prefixWidth / fullWidth)
        let widthFraction = CGFloat(subWidth / fullWidth)

        let x = textBox.minX + textBox.width * startFraction
        let width = textBox.width * widthFraction

        return CGRect(x: x, y: textBox.minY, width: width, height: textBox.height)
    }

    // 检查两个边界框是否相似（用于判断 Vision 是否返回了精确的子范围边界框）
    nonisolated private static func areBoundingBoxesSimilar(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = 0.02) -> Bool {
        abs(lhs.origin.x - rhs.origin.x) <= tolerance
            && abs(lhs.origin.y - rhs.origin.y) <= tolerance
            && abs(lhs.size.width - rhs.size.width) <= tolerance
            && abs(lhs.size.height - rhs.size.height) <= tolerance
    }

    nonisolated private static func isTokenCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.contains { tokenCharacterSet.contains($0) }
    }


    nonisolated private static func shouldSplitCamelCase(previous: Character, current: Character, next: Character?) -> Bool {
        let previousIsLowercase = isLowercaseLetter(previous)
        let previousIsUppercase = isUppercaseLetter(previous)
        let currentIsUppercase = isUppercaseLetter(current)
        let nextIsLowercase = next.map(isLowercaseLetter) ?? false

        if previousIsLowercase && currentIsUppercase {
            return true
        }

        if previousIsUppercase && currentIsUppercase && nextIsLowercase {
            return true
        }

        return false
    }

    nonisolated private static func isUppercaseLetter(_ character: Character) -> Bool {
        character.unicodeScalars.contains { CharacterSet.uppercaseLetters.contains($0) }
    }

    nonisolated private static func isLowercaseLetter(_ character: Character) -> Bool {
        character.unicodeScalars.contains { CharacterSet.lowercaseLetters.contains($0) }
    }

    nonisolated private static func containsLetter(in token: Substring) -> Bool {
        token.unicodeScalars.contains { letterSet.contains($0) || $0.properties.isIdeographic }
    }

    nonisolated private static func containsHanAndLatin(in text: String) -> Bool {
        var hasHan = false
        var hasLatin = false

        for scalar in text.unicodeScalars {
            if scalar.properties.isIdeographic {
                hasHan = true
            }
            if tokenCharacterSet.contains(scalar) {
                hasLatin = true
            }
            if hasHan && hasLatin {
                return true
            }
        }

        return false
    }

    nonisolated static func selectWord(from words: [RecognizedWord], normalizedPoint: CGPoint) -> RecognizedWord? {
        if let strictMatch = nearestWord(from: words, normalizedPoint: normalizedPoint, tolerance: 0) {
            return strictMatch
        }

        return nearestWord(from: words, normalizedPoint: normalizedPoint, tolerance: 0.004)
    }

    nonisolated private static func nearestWord(
        from words: [RecognizedWord],
        normalizedPoint: CGPoint,
        tolerance: CGFloat
    ) -> RecognizedWord? {
        let candidates = words.filter { word in
            let hitBox = word.boundingBox.insetBy(dx: -tolerance, dy: -tolerance)
            return hitBox.contains(normalizedPoint)
        }

        guard !candidates.isEmpty else { return nil }

        return candidates.min { lhs, rhs in
            let lhsDistance = hypot(lhs.boundingBox.midX - normalizedPoint.x, lhs.boundingBox.midY - normalizedPoint.y)
            let rhsDistance = hypot(rhs.boundingBox.midX - normalizedPoint.x, rhs.boundingBox.midY - normalizedPoint.y)
            return lhsDistance < rhsDistance
        }
    }
}

nonisolated enum OCRWordLanguage {
    static func detectLanguage(of word: String, context: RecognizedWord.Context?) -> String? {
        let wordScores = languageScores(for: word)
        if let context, context.line != word {
            let scripts = (wordScores + languageScores(for: context.line)).compactMap {
                Locale.Language(identifier: $0.0.rawValue).script?.identifier
            }
            if let script = scripts.first(where: { isCompatible(word, with: $0) }) {
                let before = context.line[..<context.range.lowerBound].reversed().prefix {
                    !$0.isLetter || isCompatible(String($0), with: script)
                }
                let after = context.line[context.range.upperBound...].prefix {
                    !$0.isLetter || isCompatible(String($0), with: script)
                }
                let nearbyText = String(before.reversed()) + word + String(after)
                if nearbyText != word,
                   let language = confidentLanguage(in: languageScores(for: nearbyText), minimumConfidence: 0.60) {
                    return language
                }
            }
        }
        return confidentLanguage(in: wordScores, minimumConfidence: 0.80)
    }

    private static func languageScores(for text: String) -> [(NLLanguage, Double)] {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.languageHypotheses(withMaximum: 6)
            .sorted { $0.value > $1.value }
            .map { ($0.key, $0.value) }
    }

    private static func confidentLanguage(
        in scores: [(NLLanguage, Double)],
        minimumConfidence: Double
    ) -> String? {
        // Short homographs often have several plausible readings. Leave them undetermined.
        guard let (language, confidence) = scores.first,
              confidence >= minimumConfidence,
              confidence - (scores.dropFirst().first?.1 ?? 0) >= 0.25 else { return nil }
        return SystemDictionary.sourceLanguageCode(language.rawValue)
    }

    private static func isCompatible(_ text: String, with script: String) -> Bool {
        let scripts: String
        switch script {
        case "Hans", "Hant", "Hani", "Jpan", "Kore":
            scripts = #"\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{sc=Hangul}"#
        default:
            scripts = "\\p{sc=\(script)}"
        }
        return text.range(of: "^[\(scripts)\\p{M}\\P{L}]+$", options: .regularExpression) != nil
    }
}
