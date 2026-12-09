import Foundation
import NaturalLanguage

struct LookupLanguagePair: Equatable {
    static let automaticSourceIdentifier = "auto"

    static let selectableLanguages: [(id: String, name: String)] = [
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"),
        ("ja", "日本語"), ("ko", "한국어"), ("fr", "Français"), ("de", "Deutsch"),
        ("es", "Español"), ("it", "Italiano"), ("pt", "Português"), ("ru", "Русский"),
        ("ar", "العربية"), ("th", "ไทย"), ("vi", "Tiếng Việt"),
    ]

    let sourceIdentifier: String
    let targetIdentifier: String

    var key: String {
        "\(sourceIdentifier)->\(targetIdentifier)"
    }

    var sourceLanguage: Locale.Language {
        Locale.Language(identifier: sourceIdentifier)
    }

    var isAutomaticSource: Bool {
        sourceIdentifier == Self.automaticSourceIdentifier
    }

    var knownSourceIdentifier: String? {
        isAutomaticSource ? nil : sourceIdentifier
    }

    var translationSource: Locale.Language? {
        knownSourceIdentifier.map { Locale.Language(identifier: $0) }
    }

    var targetLanguage: Locale.Language {
        Locale.Language(identifier: targetIdentifier)
    }

    var targetIsEnglish: Bool {
        targetLanguage.minimalIdentifier == "en"
    }

    var targetIsChinese: Bool {
        targetLanguage.minimalIdentifier == "zh"
    }

    var isSameLanguage: Bool {
        !isAutomaticSource && sourceLanguage.minimalIdentifier == targetLanguage.minimalIdentifier
    }

    static func fixed(sourceIdentifier: String, targetIdentifier: String) -> LookupLanguagePair {
        LookupLanguagePair(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: targetIdentifier
        )
    }

    func reversed() -> LookupLanguagePair {
        LookupLanguagePair(
            sourceIdentifier: targetIdentifier,
            targetIdentifier: sourceIdentifier
        )
    }

    func directionalPair(targeting requestedTargetIdentifier: String) -> LookupLanguagePair {
        let requestedTargetLanguage = Locale.Language(identifier: requestedTargetIdentifier)

        if requestedTargetLanguage.minimalIdentifier == sourceLanguage.minimalIdentifier {
            return LookupLanguagePair(
                sourceIdentifier: targetIdentifier,
                targetIdentifier: requestedTargetIdentifier
            )
        }

        if requestedTargetLanguage.minimalIdentifier == targetLanguage.minimalIdentifier {
            return LookupLanguagePair(
                sourceIdentifier: sourceIdentifier,
                targetIdentifier: requestedTargetIdentifier
            )
        }

        return LookupLanguagePair(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: requestedTargetIdentifier
        )
    }
}

enum OCRTokenScript: Equatable {
    case chinese
    case english
    case mixed
    case unknown
}

enum OCRTokenClassifier {
    private static let englishLetterSet = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")

    static func classify(_ token: String) -> OCRTokenScript {
        var hanCount = 0
        var englishCount = 0

        for scalar in token.unicodeScalars {
            if scalar.properties.isIdeographic {
                hanCount += 1
            } else if englishLetterSet.contains(scalar) {
                englishCount += 1
            }
        }

        if hanCount > 0 && englishCount == 0 {
            return .chinese
        }

        if englishCount > 0 && hanCount == 0 {
            return .english
        }

        if hanCount > 0 && englishCount > 0 {
            return .mixed
        }

        return .unknown
    }
}

enum LookupLanguagePairResolver {
    private static let ignoredObservedTextPatterns: [NSRegularExpression] = [
        unsafeRegex(#"https?://\S+|www\.\S+"#),
        unsafeRegex(#"@[A-Za-z0-9_]+"#),
        unsafeRegex(#"\b\d+(?:[._:/-]\d+)*\b"#),
    ]

    static func resolve(
        configuredPair: LookupLanguagePair,
        observedText: String,
        bidirectionalEnabled: Bool,
        detectedLanguage: String? = nil
    ) -> LookupLanguagePair {
        if configuredPair.isAutomaticSource {
            return .fixed(
                sourceIdentifier: detectedLanguage
                    ?? OCRWordLanguage.detectLanguage(of: observedText, context: nil)
                    ?? LookupLanguagePair.automaticSourceIdentifier,
                targetIdentifier: configuredPair.targetIdentifier
            )
        }

        guard bidirectionalEnabled, supportsBidirectionalDetection(for: configuredPair) else {
            return configuredPair
        }

        let language = detectedLanguage
            ?? NLLanguageRecognizer.dominantLanguage(for: filteredObservedText(from: observedText))?.rawValue
        guard let language = language.flatMap(SystemDictionary.sourceLanguageCode),
              language != SystemDictionary.sourceLanguageCode(configuredPair.sourceIdentifier),
              language == SystemDictionary.sourceLanguageCode(configuredPair.targetIdentifier) else {
            return configuredPair
        }
        return configuredPair.reversed()
    }

    static func supportsBidirectionalDetection(for pair: LookupLanguagePair) -> Bool {
        guard !pair.isAutomaticSource,
              pair.targetIdentifier != LookupLanguagePair.automaticSourceIdentifier,
              let source = SystemDictionary.sourceLanguageCode(pair.sourceIdentifier),
              let target = SystemDictionary.sourceLanguageCode(pair.targetIdentifier) else {
            return false
        }
        return source != target
    }

    private static func filteredObservedText(from observedText: String) -> String {
        ignoredObservedTextPatterns.reduce(observedText) { partialResult, regex in
            let range = NSRange(partialResult.startIndex..<partialResult.endIndex, in: partialResult)
            return regex.stringByReplacingMatches(
                in: partialResult,
                options: [],
                range: range,
                withTemplate: " "
            )
        }
    }

    private static func unsafeRegex(_ pattern: String) -> NSRegularExpression {
        do {
            return try NSRegularExpression(pattern: pattern)
        } catch {
            preconditionFailure(error.localizedDescription)
        }
    }
}

enum ImageSentenceTranslationLanguagePairResolver {
    static func resolveManualRegionPair(
        configuredPair: LookupLanguagePair,
        bidirectionalEnabled: Bool,
        recognizeText: () async throws -> String
    ) async -> LookupLanguagePair {
        guard configuredPair.isAutomaticSource || (
            bidirectionalEnabled && LookupLanguagePairResolver.supportsBidirectionalDetection(for: configuredPair)
        ) else { return configuredPair }
        do {
            return resolveManualRegionPair(
                recognizedText: try await recognizeText(),
                configuredPair: configuredPair,
                bidirectionalEnabled: bidirectionalEnabled
            )
        } catch {
            return configuredPair
        }
    }

    static func resolveManualRegionPair(
        recognizedText: String,
        configuredPair: LookupLanguagePair,
        bidirectionalEnabled: Bool
    ) -> LookupLanguagePair {
        let trimmedText = recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            return configuredPair
        }

        return LookupLanguagePairResolver.resolve(
            configuredPair: configuredPair,
            observedText: trimmedText,
            bidirectionalEnabled: bidirectionalEnabled
        )
    }
}
