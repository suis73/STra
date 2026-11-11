import Foundation

nonisolated struct YoudaoDictionaryRoute: Hashable, Sendable {
    enum Mode: String, CaseIterable, Sendable {
        case english = "eng"
        case japanese = "jap"
        case korean = "ko"
        case french = "fr"

        var language: String {
            switch self {
            case .english: "en"
            case .japanese: "ja"
            case .korean: "ko"
            case .french: "fr"
            }
        }
    }

    let mode: Mode
    let fromChinese: Bool

    var sectionID: String {
        switch (mode, fromChinese) {
        case (.english, false): "ec"
        case (.english, true): "ce"
        case (.japanese, false): "jc"
        case (.japanese, true): "cj"
        case (.korean, false): "kc"
        case (.korean, true): "ck"
        case (.french, false): "fc"
        case (.french, true): "cf"
        }
    }

    func directionLabel(locale: Locale) -> String {
        let chinese = locale.localizedString(forLanguageCode: "zh") ?? "zh"
        let other = locale.localizedString(forLanguageCode: mode.language) ?? mode.language
        return fromChinese ? "\(chinese) → \(other)" : "\(other) → \(chinese)"
    }

    static func candidates(
        word: String,
        language: String?,
        chineseTargets: Set<Mode>
    ) -> [Self] {
        let chineseRoutes = Mode.allCases.filter { chineseTargets.contains($0) }
            .map { Self(mode: $0, fromChinese: true) }

        if let language {
            let code = Locale.Language(identifier: language).languageCode?.identifier
            if code == "zh" { return chineseRoutes }
            guard let mode = Mode.allCases.first(where: { $0.language == code }) else { return [] }
            return [Self(mode: mode, fromChinese: false)]
        }

        let letters = String(word.filter(\.isLetter))
        if letters.range(of: #"^[\p{sc=Latn}\p{M}]+$"#, options: .regularExpression) != nil {
            return [.init(mode: .english, fromChinese: false), .init(mode: .french, fromChinese: false)]
        }
        if letters.range(of: #"^[\p{sc=Han}\p{M}]+$"#, options: .regularExpression) != nil {
            return chineseRoutes + [.init(mode: .japanese, fromChinese: false)]
        }
        if letters.range(of: #"^[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}\p{M}]+$"#, options: .regularExpression) != nil {
            return [.init(mode: .japanese, fromChinese: false)]
        }
        if letters.range(of: #"^[\p{sc=Han}\p{sc=Hangul}\p{M}]+$"#, options: .regularExpression) != nil {
            return [.init(mode: .korean, fromChinese: false)]
        }
        return []
    }
}
