import Foundation

final class OnlineDictionaryService {
    private let session: URLSession

    init(session: URLSession = SharedURLSession.ephemeral) {
        self.session = session
    }

    func lookupYoudao(
        _ word: String,
        mode: YoudaoDictionaryRoute.Mode
    ) async -> String? {
        guard !Task.isCancelled else { return nil }
        var components = URLComponents(string: "https://m.youdao.com/dict")
        components?.queryItems = [
            .init(name: "le", value: mode.rawValue),
            .init(name: "q", value: word),
        ]
        guard let url = components?.url else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://m.youdao.com/", forHTTPHeaderField: "Referer")

        guard let (data, _) = try? await performRequest(request), !Task.isCancelled else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func lookupGoogle(_ word: String, direction: GoogleDictionaryLookup) async throws -> GoogleDictionaryResult? {
        try Task.checkCancellation()

        var components = URLComponents(string: "https://translate.google.com/translate_a/single")
        components?.queryItems = [
            .init(name: "client", value: "gtx"),
            .init(name: "sl", value: direction.sourceCode),
            .init(name: "tl", value: direction.target.rawValue),
            .init(name: "dt", value: "t"),
            .init(name: "dt", value: "bd"),
            .init(name: "dt", value: "md"),
            .init(name: "dt", value: "ex"),
            .init(name: "dj", value: "1"),
            .init(name: "ie", value: "UTF-8"),
            .init(name: "q", value: word),
        ]

        guard let url = components?.url else {
            return nil
        }

        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://translate.google.com/", forHTTPHeaderField: "Referer")

        do {
            let (data, response) = try await performRequest(request)
            try Task.checkCancellation()
            if let responseError = Self.googleResponseError(data: data, mimeType: response.mimeType) {
                throw responseError
            }
            return Self.parseGoogleResponse(data, word: word, direction: direction)
        } catch where Task.isCancelled {
            throw CancellationError()
        } catch let error as OnlineDictionaryError {
            throw error
        } catch {
            throw OnlineDictionaryError.unavailable
        }
    }

    func lookupFreeDictionary(_ word: String) async -> DictionaryEntry? {
        guard !Task.isCancelled, let firstToken = word.split(whereSeparator: { $0.isWhitespace }).first else { return nil }
        let allowed = CharacterSet.letters.union(CharacterSet(charactersIn: "-'"))
        let normalized = firstToken.trimmingCharacters(in: allowed.inverted).lowercased()
        guard !normalized.isEmpty,
              let encodedWord = normalized.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.dictionaryapi.dev/api/v2/entries/en/\(encodedWord)") else {
            return nil
        }

        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

        guard let (data, _) = try? await performRequest(request), !Task.isCancelled else { return nil }
        return Self.parseFreeDictionaryResponse(data, word: normalized)
    }

    private func performRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode),
              !data.isEmpty else {
            throw OnlineDictionaryError.invalidResponse
        }
        return (data, httpResponse)
    }

    nonisolated static func googleResponseError(data: Data, mimeType: String?) -> OnlineDictionaryError? {
        let loweredMimeType = mimeType?.lowercased() ?? ""
        let text = String(data: data.prefix(8192), encoding: .utf8) ?? ""
        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if looksLikeGoogleBlockPage(trimmedText) {
            return .blockedByGoogle
        }

        if loweredMimeType.contains("html") || trimmedText.hasPrefix("<") {
            return .invalidResponse
        }

        return nil
    }

    nonisolated static func parseGoogleResponse(
        _ data: Data,
        word: String,
        direction: GoogleDictionaryLookup
    ) -> GoogleDictionaryResult? {
        guard let response = try? JSONDecoder().decode(GoogleDictionaryResponse.self, from: data) else {
            return nil
        }

        var translationsByPOS: [String: String] = [:]
        for section in response.dict ?? [] {
            let terms = (section.terms ?? [])
                .map(Self.collapseWhitespace)
                .filter { !$0.isEmpty }
            guard !terms.isEmpty else { continue }
            translationsByPOS[Self.normalizedPartOfSpeech(section.pos)] = terms.joined(separator: "；")
        }

        var examplesByDefinitionID: [String: [String]] = [:]
        for example in response.examples?.example ?? [] {
            let text = Self.collapseWhitespace(Self.stripHTML(example.text))
            guard let definitionID = example.definitionID, !text.isEmpty else { continue }
            examplesByDefinitionID[definitionID, default: []].append(text)
        }

        var definitions: [DictionaryEntry.Definition] = []
        for section in response.definitions ?? [] {
            let partOfSpeech = Self.normalizedPartOfSpeech(section.pos)
            let translation = translationsByPOS[partOfSpeech]
            for entry in section.entry {
                let gloss = Self.collapseWhitespace(Self.stripHTML(entry.gloss))
                guard !gloss.isEmpty else { continue }
                let examples = examplesByDefinitionID[entry.definitionID ?? ""] ?? []
                definitions.append(
                    DictionaryEntry.Definition(
                        partOfSpeech: partOfSpeech,
                        field: nil,
                        meaning: gloss,
                        translation: translation,
                        examples: Array(examples.prefix(3))
                    )
                )
            }
        }

        var representedPartsOfSpeech = Set(definitions.map(\.partOfSpeech))
        for section in response.dict ?? [] {
            let partOfSpeech = Self.normalizedPartOfSpeech(section.pos)
            guard let translation = translationsByPOS[partOfSpeech],
                  representedPartsOfSpeech.insert(partOfSpeech).inserted else { continue }
            definitions.append(.init(
                partOfSpeech: partOfSpeech,
                field: nil,
                meaning: translation,
                translation: translation,
                examples: []
            ))
        }

        let reportedSource = response.src?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = direction.source ?? reportedSource.flatMap(GoogleDictionaryLanguage.init(identifier:))
        let translated = Self.collapseWhitespace(response.sentences?.compactMap(\.trans).joined() ?? "")
        let isEcho = source == direction.target
            && translated.compare(word, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        let plainTranslation = translationsByPOS.isEmpty && !translated.isEmpty && !isEcho ? translated : nil
        guard !definitions.isEmpty || plainTranslation != nil else { return nil }

        return GoogleDictionaryResult(
            entry: DictionaryEntry(
                word: word,
                phonetic: nil,
                definitions: definitions,
                source: .googleTranslate,
                synonyms: []
            ),
            detectedSource: reportedSource,
            plainTranslation: plainTranslation
        )
    }

    nonisolated static func parseFreeDictionaryResponse(_ data: Data, word: String) -> DictionaryEntry? {
        guard let response = try? JSONDecoder().decode([FreeDictionaryEntryResponse].self, from: data),
              let first = response.first else {
            return nil
        }

        let phonetic = first.phonetics?
            .compactMap { phonetic in
                let text = phonetic.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return text.isEmpty ? nil : text
            }
            .first

        var definitions: [DictionaryEntry.Definition] = []
        var synonyms: [String] = []

        for meaning in first.meanings ?? [] {
            synonyms.append(contentsOf: meaning.synonyms ?? [])
            for item in meaning.definitions ?? [] {
                synonyms.append(contentsOf: item.synonyms ?? [])
                let meaningText = Self.collapseWhitespace(item.definition)
                guard !meaningText.isEmpty else { continue }
                let example = item.example.map(Self.collapseWhitespace)
                definitions.append(
                    DictionaryEntry.Definition(
                        partOfSpeech: Self.normalizedPartOfSpeech(meaning.partOfSpeech),
                        field: nil,
                        meaning: meaningText,
                        translation: nil,
                        examples: example.map { [$0] } ?? []
                    )
                )
            }
        }

        guard !definitions.isEmpty else {
            return nil
        }

        return DictionaryEntry(
            word: first.word ?? word,
            phonetic: phonetic,
            definitions: definitions,
            source: .freeDictionaryAPI,
            synonyms: Self.uniqueStrings(synonyms)
        )
    }

    nonisolated static func parseYoudaoHTML(
        _ html: String,
        word: String,
        route: YoudaoDictionaryRoute
    ) -> DictionaryEntry? {
        guard let section = youdaoSection(html, id: route.sectionID),
              let list = firstMatch(in: section, pattern: #"(?is)<ul\b[^>]*>(.*?)</ul>"#) else { return nil }

        let phonetic: String?
        if route.mode == .english && !route.fromChinese {
            let uk = firstMatch(in: section, pattern: #"(?s)英\s*<span class="phonetic">\s*([^<]+)\s*</span>"#)
            let us = firstMatch(in: section, pattern: #"(?s)美\s*<span class="phonetic">\s*([^<]+)\s*</span>"#)
            phonetic = joinedPhonetic(uk: uk, us: us)
        } else {
            phonetic = firstMatch(in: section, pattern: #"(?is)<span class="(?:phonetic|grey)">([^<]+)</span>"#)
                .map(stripHTML)
        }

        // Chinese-to-English links are direct children of the list. Japanese and Korean also have
        // separate example rows that do not belong in the basic glosses.
        let itemPattern = route.mode == .english && route.fromChinese
            ? #"(?is)<a\b[^>]*>(.*?)</a>"#
            : #"(?is)<li\b(?![^>]*\bsecondary\b)[^>]*>(.*?)</li>"#
        let definitions = allMatches(in: list, pattern: itemPattern).compactMap { item -> DictionaryEntry.Definition? in
            let text = stripHTML(item)
            guard !text.isEmpty else { return nil }
            let parsesPartOfSpeech = !route.fromChinese && (route.mode == .english || route.mode == .french)
            let (partOfSpeech, translation) = parsesPartOfSpeech ? splitYoudaoDefinitionText(text) : ("", text)
            return .init(
                partOfSpeech: partOfSpeech,
                field: nil,
                meaning: translation,
                translation: translation,
                examples: []
            )
        }

        guard !definitions.isEmpty else { return nil }
        return DictionaryEntry(
            word: word,
            phonetic: phonetic,
            definitions: definitions,
            source: .youdaoDictionary,
            synonyms: []
        )
    }

    private nonisolated static func youdaoSection(_ html: String, id: String) -> String? {
        let pattern = #"(?is)<div\b[^>]*\sid\s*=\s*["']\#(id)["'][^>]*>"#
        guard let opening = html.range(of: pattern, options: .regularExpression),
              let divs = try? NSRegularExpression(pattern: #"(?i)</?div\b[^>]*>"#) else { return nil }
        var depth = 1
        var end: String.Index?
        divs.enumerateMatches(in: html, range: NSRange(opening.upperBound..<html.endIndex, in: html)) { match, _, stop in
            guard let match, let range = Range(match.range, in: html) else { return }
            depth += html[range].hasPrefix("</") ? -1 : 1
            if depth == 0 {
                end = range.lowerBound
                stop.pointee = true
            }
        }
        guard let end else { return nil }
        return String(html[opening.upperBound..<end])
    }

    nonisolated private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0.0.0 Safari/537.36"

    nonisolated private static func joinedPhonetic(uk: String?, us: String?) -> String? {
        var parts: [String] = []
        if let uk = uk?.trimmingCharacters(in: .whitespacesAndNewlines), !uk.isEmpty {
            parts.append("英 \(uk)")
        }
        if let us = us?.trimmingCharacters(in: .whitespacesAndNewlines), !us.isEmpty {
            parts.append("美 \(us)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    nonisolated private static func splitYoudaoDefinitionText(_ text: String) -> (String, String) {
        if let match = firstMatchGroups(
            in: text,
            pattern: #"^([A-Za-z]{1,8})\.\s*(.+)$"#
        ), match.count == 2 {
            let partOfSpeech = normalizedPartOfSpeech(match[0].replacingOccurrences(of: ".", with: ""))
            let translation = collapseWhitespace(match[1])
            return (partOfSpeech, translation)
        }

        if let match = firstMatchGroups(
            in: text,
            pattern: #"^【([^】]+)】\s*(.+)$"#
        ), match.count == 2 {
            let partOfSpeech = normalizedYoudaoPartOfSpeech(match[0])
            let translation = collapseWhitespace(match[1])
            return (partOfSpeech, translation)
        }

        return ("", text)
    }

    nonisolated private static func normalizedYoudaoPartOfSpeech(_ value: String) -> String {
        let label = collapseWhitespace(value)
        switch label {
        case "名", "名词":
            return "n"
        case "动", "动词":
            return "v"
        case "形", "形容词":
            return "adj"
        case "副", "副词":
            return "adv"
        case "介", "介词":
            return "prep"
        case "连", "连词":
            return "conj"
        case "代", "代词":
            return "pron"
        case "叹", "叹词":
            return "interj"
        default:
            return label
        }
    }

    nonisolated private static func looksLikeGoogleBlockPage(_ text: String) -> Bool {
        let lowercased = text.lowercased()
        return lowercased.contains("our systems have detected unusual traffic")
            || lowercased.contains("violation of the terms of service")
            || lowercased.contains("automated requests")
            || lowercased.contains("try your request again later")
    }

    nonisolated private static func normalizedPartOfSpeech(_ value: String) -> String {
        collapseWhitespace(value).lowercased()
    }

    nonisolated private static func stripHTML(_ html: String) -> String {
        var text = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        let entities: [String: String] = [
            "&nbsp;": " ",
            "&amp;": "&",
            "&quot;": "\"",
            "&#39;": "'",
            "&lt;": "<",
            "&gt;": ">",
        ]
        for (entity, replacement) in entities {
            text = text.replacingOccurrences(of: entity, with: replacement)
        }
        return collapseWhitespace(text)
    }

    nonisolated private static func collapseWhitespace(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func uniqueStrings(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        var results: [String] = []
        for value in values.map(collapseWhitespace) where !value.isEmpty {
            if seen.insert(value).inserted {
                results.append(value)
            }
        }
        return results
    }

    nonisolated private static func firstMatch(in text: String, pattern: String) -> String? {
        firstMatchGroups(in: text, pattern: pattern)?.first
    }

    nonisolated private static func allMatches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return []
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: range).compactMap { match in
            guard match.numberOfRanges > 1,
                  let capturedRange = Range(match.range(at: 1), in: text) else {
                return nil
            }
            return String(text[capturedRange])
        }
    }

    nonisolated private static func firstMatchGroups(in text: String, pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges > 1 else {
            return nil
        }

        return (1..<match.numberOfRanges).compactMap { index in
            guard let capturedRange = Range(match.range(at: index), in: text) else {
                return nil
            }
            return String(text[capturedRange])
        }
    }
}

enum OnlineDictionaryError: LocalizedError, Equatable {
    case invalidResponse
    case blockedByGoogle
    case unavailable

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return L("Google dictionary returned an unexpected response")
        case .blockedByGoogle:
            return L("Google temporarily blocked automated requests")
        case .unavailable:
            return L("Google dictionary temporarily unavailable")
        }
    }
}

private struct GoogleDictionaryResponse: Decodable {
    let src: String?
    let sentences: [GoogleSentence]?
    let dict: [GoogleDictionarySection]?
    let definitions: [GoogleDefinitionSection]?
    let examples: GoogleExamplesSection?
}

private struct GoogleSentence: Decodable {
    let trans: String?
}

private struct GoogleDictionarySection: Decodable {
    let pos: String
    let terms: [String]?
}

private struct GoogleDefinitionSection: Decodable {
    let pos: String
    let entry: [GoogleDefinitionEntry]
}

private struct GoogleDefinitionEntry: Decodable {
    let gloss: String
    let definitionID: String?

    enum CodingKeys: String, CodingKey {
        case gloss
        case definitionID = "definition_id"
    }
}

private struct GoogleExamplesSection: Decodable {
    let example: [GoogleExampleEntry]?
}

private struct GoogleExampleEntry: Decodable {
    let text: String
    let definitionID: String?

    enum CodingKeys: String, CodingKey {
        case text
        case definitionID = "definition_id"
    }
}

private struct FreeDictionaryEntryResponse: Decodable {
    let word: String?
    let phonetics: [FreeDictionaryPhonetic]?
    let meanings: [FreeDictionaryMeaning]?
}

private struct FreeDictionaryPhonetic: Decodable {
    let text: String?
}

private struct FreeDictionaryMeaning: Decodable {
    let partOfSpeech: String
    let definitions: [FreeDictionaryDefinition]?
    let synonyms: [String]?
}

private struct FreeDictionaryDefinition: Decodable {
    let definition: String
    let example: String?
    let synonyms: [String]?
}
