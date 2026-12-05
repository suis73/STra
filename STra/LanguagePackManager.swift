import AppKit
import Combine
import Foundation
import Translation

@available(macOS 15.0, *)
@MainActor
final class LanguagePackManager: ObservableObject {
    enum DownloadStatus: Equatable {
        case installed, notInstalled, unknown

        var symbol: String {
            switch self {
            case .installed: return "●"
            case .notInstalled: return "✗"
            case .unknown: return "?"
            }
        }

        var description: String {
            switch self {
            case .installed: return L("Language pack installed")
            case .notInstalled: return L("Language pack not downloaded")
            case .unknown: return L("Language pack download status unknown")
            }
        }
    }

    @Published var languageStatuses: [String: LanguageAvailability.Status] = [:]
    @Published var isChecking: Bool = false
    @Published private(set) var downloadStatuses: [String: DownloadStatus] = [:]
    @Published private(set) var isCheckingDownloads = false
    private(set) var checkedLanguagePairs: [String: LookupLanguagePair] = [:]
    private(set) var downloadLanguageIdentifiers: [String] = []

    private let availability = LanguageAvailability()
    private let statusProvider: (@MainActor (Locale.Language, Locale.Language) async -> LanguageAvailability.Status)?
    private let downloadStatusProvider: (@MainActor (Locale.Language, Locale.Language) async -> LanguageAvailability.Status)?
    private let downloadAvailability: LanguageAvailability
    private var downloadRefreshTask: Task<Void, Never>?
    private var downloadRevision = 0
    private var statusRevision = 0
    private let commonLanguages: [String] = [
        "zh-Hans", "zh-Hant", "en", "ja", "ko", "fr", "de", "es", "it", "pt", "ru", "ar", "th", "vi"
    ]

    init(
        downloadStatusProvider: (@MainActor (Locale.Language, Locale.Language) async -> LanguageAvailability.Status)? = nil,
        statusProvider: (@MainActor (Locale.Language, Locale.Language) async -> LanguageAvailability.Status)? = nil
    ) {
        self.statusProvider = statusProvider
        self.downloadStatusProvider = downloadStatusProvider
        if #available(macOS 26.4, *) {
            downloadAvailability = LanguageAvailability(preferredStrategy: .lowLatency)
        } else {
            downloadAvailability = LanguageAvailability()
        }
    }

    func invalidateStatuses() {
        statusRevision += 1
        languageStatuses.removeAll()
        downloadRevision += 1
        downloadRefreshTask?.cancel()
        downloadRefreshTask = nil
        downloadStatuses.removeAll()
        isCheckingDownloads = false
    }

    /// 检查特定语言对的可用性
    func checkLanguagePair(from sourceLanguage: String, to targetLanguage: String) async -> LanguageAvailability.Status {
        isChecking = true
        defer { isChecking = false }
        return await checkLanguagePairQuiet(from: sourceLanguage, to: targetLanguage)
    }

    /// 快速检查单个语言对（不显示 loading 状态）
    func checkLanguagePairQuiet(from sourceLanguage: String, to targetLanguage: String) async -> LanguageAvailability.Status {
        let pair = LookupLanguagePair.fixed(sourceIdentifier: sourceLanguage, targetIdentifier: targetLanguage)
        checkedLanguagePairs[pair.key] = pair
        while true {
            let revision = statusRevision
            let status: LanguageAvailability.Status
            if let statusProvider {
                status = await statusProvider(pair.sourceLanguage, pair.targetLanguage)
            } else {
                status = await availability.status(from: pair.sourceLanguage, to: pair.targetLanguage)
            }
            guard !Task.isCancelled else { return status }
            // A query started before an activation must not restore the old result.
            guard revision == statusRevision else { continue }
            languageStatuses[pair.key] = status
            return status
        }
    }

    /// 获取特定语言对的状态
    func getStatus(from sourceLanguage: String, to targetLanguage: String) -> LanguageAvailability.Status? {
        languageStatuses["\(sourceLanguage)->\(targetLanguage)"]
    }

    func downloadStatus(for identifier: String) -> DownloadStatus {
        downloadStatuses[identifier] ?? .unknown
    }

    func refreshDownloadStatuses(for identifiers: [String]) async {
        let identifiers = commonLanguages.filter { identifiers.contains($0) }
        guard !identifiers.isEmpty else { return }
        if identifiers == downloadLanguageIdentifiers {
            if let downloadRefreshTask {
                await downloadRefreshTask.value
                return
            }
            if identifiers.allSatisfy({ downloadStatuses[$0] != nil }) { return }
        }
        downloadRevision += 1
        let revision = downloadRevision
        downloadRefreshTask?.cancel()
        downloadLanguageIdentifiers = identifiers
        isCheckingDownloads = true
        let task = Task { [weak self] in
            guard let self else { return }
            let statuses = await self.inferDownloadStatuses(for: identifiers)
            guard !Task.isCancelled, revision == self.downloadRevision else { return }
            self.downloadStatuses = statuses
            self.isCheckingDownloads = false
            self.downloadRefreshTask = nil
        }
        downloadRefreshTask = task
        await task.value
    }

    private func inferDownloadStatuses(for identifiers: [String]) async -> [String: DownloadStatus] {
        let unknown = Dictionary(uniqueKeysWithValues: identifiers.map { ($0, DownloadStatus.unknown) })
        let supportedLanguages = downloadStatusProvider == nil ? await downloadAvailability.supportedLanguages : []
        let languages = Dictionary(uniqueKeysWithValues: identifiers.compactMap { identifier -> (String, Locale.Language)? in
            let language = Locale.Language(identifier: identifier)
            if downloadStatusProvider != nil { return (identifier, language) }
            guard let supported = Self.canonicalLanguage(for: identifier, among: supportedLanguages) else {
                return nil
            }
            return (identifier, supported)
        })
        var queried: [String: LanguageAvailability.Status] = [:]
        func query(_ source: String, _ target: String, cached: Bool = true) async -> LanguageAvailability.Status {
            let key = "\(source)->\(target)"
            if cached, let status = queried[key] { return status }
            guard !Task.isCancelled, let from = languages[source], let to = languages[target],
                  from.minimalIdentifier != to.minimalIdentifier else { return .unsupported }
            let status: LanguageAvailability.Status
            if let downloadStatusProvider {
                status = await downloadStatusProvider(from, to)
            } else {
                status = await downloadAvailability.status(from: from, to: to)
            }
            queried[key] = status
            return status
        }

        // A supported pair alone cannot identify which language is missing.
        let candidates = ["en", "zh-Hans"] + identifiers.filter { $0 != "en" && $0 != "zh-Hans" }
        let ordered = candidates.filter { languages[$0] != nil }
        var anchor: (String, String)?
        search: for (index, source) in ordered.enumerated() {
            for target in ordered.dropFirst(index + 1) {
                guard !Task.isCancelled else { return unknown }
                let status = await query(source, target)
                if status == .installed {
                    anchor = (source, target)
                    break search
                }
                if status == .unsupported, await query(target, source) == .installed {
                    anchor = (target, source)
                    break search
                }
            }
        }
        guard let (first, second) = anchor else { return unknown }
        var result = unknown
        result[first] = .installed
        result[second] = .installed
        for language in identifiers where language != first && language != second {
            for reference in [first, second] {
                var status = await query(language, reference)
                if status == .unsupported { status = await query(reference, language) }
                if status == .installed {
                    result[language] = .installed
                    break
                }
                if status == .supported {
                    result[language] = .notInstalled
                    break
                }
            }
        }
        // Recheck the reference before attributing missing resources to the other language.
        guard await query(first, second, cached: false) == .installed else { return unknown }
        return result
    }

    static func canonicalLanguage(for identifier: String, among supportedLanguages: [Locale.Language]) -> Locale.Language? {
        let language = Locale.Language(identifier: identifier)
        return supportedLanguages.first { $0.minimalIdentifier == language.minimalIdentifier }
            ?? supportedLanguages.first { $0.languageCode == language.languageCode && $0.script == language.script }
    }

    @discardableResult
    func openTranslationSettings(using open: (URL) -> Bool = { NSWorkspace.shared.open($0) }) -> Bool {
        for address in [
            "x-apple.systempreferences:com.apple.Localization-Settings.extension?translation",
            "x-apple.systempreferences:com.apple.Localization-Settings.extension",
        ] {
            if let url = URL(string: address), open(url) { return true }
        }
        return false
    }
}
