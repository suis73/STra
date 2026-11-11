import Foundation

nonisolated enum GoogleDictionaryLanguage: String, CaseIterable, Sendable {
    case simplifiedChinese = "zh-CN"
    case traditionalChinese = "zh-TW"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"
    case french = "fr"
    case german = "de"
    case spanish = "es"
    case italian = "it"
    case portuguese = "pt"
    case russian = "ru"
    case arabic = "ar"
    case thai = "th"
    case vietnamese = "vi"

    init?(identifier: String) {
        let language = Locale.Language(identifier: identifier)
        if language.languageCode?.identifier == "zh" {
            self = language.script?.identifier == "Hant" ? .traditionalChinese : .simplifiedChinese
        } else if let code = language.languageCode?.identifier, let value = Self(rawValue: code) {
            self = value
        } else {
            return nil
        }
    }

    func label(locale: Locale) -> String {
        let identifier = switch self {
        case .simplifiedChinese: "zh-Hans"
        case .traditionalChinese: "zh-Hant"
        default: rawValue
        }
        return locale.localizedString(forIdentifier: identifier) ?? identifier
    }
}

nonisolated struct GoogleDictionaryLookup: Equatable, Sendable {
    let source: GoogleDictionaryLanguage?
    let target: GoogleDictionaryLanguage

    var sourceCode: String { source?.rawValue ?? "auto" }

    init?(detectedLanguage: String?, target: GoogleDictionaryLanguage) {
        source = detectedLanguage.flatMap(GoogleDictionaryLanguage.init(identifier:))
        guard detectedLanguage == nil || source != nil else { return nil }
        self.target = target
    }
}

nonisolated struct GoogleDictionaryResult: Equatable, Sendable {
    let entry: DictionaryEntry
    let detectedSource: String?
    let plainTranslation: String?
}
