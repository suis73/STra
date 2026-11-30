import CoreServices
import Foundation

nonisolated struct SystemDictionary: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let sourceLanguages: [String]

    static func sourceLanguageCode(_ identifier: String) -> String? {
        let language = Locale.Language(identifier: identifier)
        guard let code = language.languageCode?.identifier, code != "und" else { return nil }
        if code == "zh", identifier.lowercased() != "zh", let script = language.script?.identifier {
            return "\(code)-\(script)"
        }
        return code
    }

    func supports(_ language: String) -> Bool {
        sourceLanguages.contains(language)
            || (sourceLanguages.contains("zh") && language.hasPrefix("zh-"))
            || (language == "zh" && sourceLanguages.contains { $0.hasPrefix("zh-") })
    }
}

nonisolated struct SystemDictionaryMatch: Equatable, Sendable {
    let dictionary: SystemDictionary
    let definition: String
    var formattedEntries: [SystemDictionaryEntry] = []
}

actor SystemDictionaryService {
    // nil distinguishes a missing interface from an empty list of installed dictionaries.
    func catalog() -> [SystemDictionary]? {
        NativeFunctions.shared?.installedDictionaries()?.map(\.dictionary)
    }

    func lookup(
        _ word: String,
        language: String?,
        selectedIDs: Set<String>,
        requiresWholeTerm: Bool = false
    ) -> [SystemDictionaryMatch] {
        guard !word.isEmpty, !selectedIDs.isEmpty, !Task.isCancelled,
              let installed = NativeFunctions.shared?.installedDictionaries() else { return [] }

        let query = word as CFString
        let range = CFRange(location: 0, length: word.utf16.count)
        let references = Dictionary(uniqueKeysWithValues: installed.map { ($0.dictionary.id, $0.reference) })
        let matches = Self.matches(in: installed.map(\.dictionary), selectedIDs: selectedIDs, language: language) { id in
            guard let dictionary = references[id] else { return nil }
            if requiresWholeTerm {
                let termRange = DCSGetTermRangeInString(dictionary, query, 0)
                guard termRange.location == range.location, termRange.length == range.length else { return nil }
            }
            return DCSCopyTextDefinition(dictionary, query, range)?.takeRetainedValue() as String?
        }
        return matches.map { match in
            var match = match
            if !Task.isCancelled, let dictionary = references[match.dictionary.id] {
                match.formattedEntries = NativeFunctions.shared?.formattedEntries(for: word, in: dictionary) ?? []
            }
            return match
        }
    }

    nonisolated static func matches(
        in catalog: [SystemDictionary],
        selectedIDs: Set<String>,
        language: String?,
        definition: (String) -> String?
    ) -> [SystemDictionaryMatch] {
        let selected = catalog.filter { selectedIDs.contains($0.id) }

        func lookup(_ dictionaries: [SystemDictionary]) -> [SystemDictionaryMatch] {
            dictionaries.compactMap { dictionary in
                guard !Task.isCancelled,
                      let text = definition(dictionary.id)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { return nil }
                return SystemDictionaryMatch(dictionary: dictionary, definition: text)
            }
        }

        guard let language = language.flatMap(SystemDictionary.sourceLanguageCode) else {
            return lookup(selected)
        }

        let preferred = lookup(selected.filter { $0.supports(language) })
        guard preferred.isEmpty, !Task.isCancelled else { return preferred }
        return lookup(selected.filter { !$0.supports(language) })
    }
}

private nonisolated struct NativeFunctions {
    private typealias CopyDictionaries = @convention(c) () -> Unmanaged<CFTypeRef>?
    private typealias GetURL = @convention(c) (DCSDictionary) -> Unmanaged<CFURL>?
    private typealias GetName = @convention(c) (DCSDictionary) -> Unmanaged<CFString>?
    private typealias CopyRecords = @convention(c) (DCSDictionary, CFString, UnsafeRawPointer?, UnsafeRawPointer?) -> Unmanaged<CFArray>?
    private typealias CopyRecordData = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?

    private let copyDictionaries: CopyDictionaries
    private let getURL: GetURL
    private let getName: GetName
    private let copyRecords: CopyRecords?
    private let copyRecordData: CopyRecordData?

    static let shared: Self? = {
        let path = "/System/Library/Frameworks/CoreServices.framework/Frameworks/DictionaryServices.framework/DictionaryServices"
        // The public interface does not enumerate dictionaries. Keep this dependency optional at runtime.
        guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return nil }
        guard let copyDictionaries = dlsym(handle, "DCSCopyAvailableDictionaries"),
              let getURL = dlsym(handle, "DCSDictionaryGetURL"),
              let getName = dlsym(handle, "DCSDictionaryGetName") else {
            dlclose(handle)
            return nil
        }
        return Self(
            copyDictionaries: unsafeBitCast(copyDictionaries, to: CopyDictionaries.self),
            getURL: unsafeBitCast(getURL, to: GetURL.self),
            getName: unsafeBitCast(getName, to: GetName.self),
            copyRecords: dlsym(handle, "DCSCopyRecordsForSearchString").map { unsafeBitCast($0, to: CopyRecords.self) },
            copyRecordData: dlsym(handle, "DCSRecordCopyData").map { unsafeBitCast($0, to: CopyRecordData.self) }
        )
    }()

    func formattedEntries(for word: String, in dictionary: DCSDictionary) -> [SystemDictionaryEntry] {
        guard let copyRecords, let copyRecordData,
              let records = copyRecords(dictionary, word as CFString, nil, nil)?.takeRetainedValue() else { return [] }
        var entries: [SystemDictionaryEntry] = []
        for index in 0..<CFArrayGetCount(records) {
            guard !Task.isCancelled, let pointer = CFArrayGetValueAtIndex(records, index) else { return [] }
            let record = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            guard let data = copyRecordData(record)?.takeRetainedValue(),
                  CFGetTypeID(data) == CFStringGetTypeID(),
                  let markup = data as? String,
                  let entry = SystemDictionaryEntry.parse(markup) else { return [] }
            if !entries.contains(entry) {
                entries.append(entry)
            }
        }
        return entries
    }

    func installedDictionaries() -> [(dictionary: SystemDictionary, reference: DCSDictionary)]? {
        guard let collection = copyDictionaries()?.takeRetainedValue() else { return nil }
        let pointers: [UnsafeRawPointer?]
        switch CFGetTypeID(collection) {
        case CFSetGetTypeID():
            let set = unsafeBitCast(collection, to: CFSet.self)
            var values = [UnsafeRawPointer?](repeating: nil, count: CFSetGetCount(set))
            if !values.isEmpty { CFSetGetValues(set, &values) }
            pointers = values
        case CFArrayGetTypeID():
            let array = unsafeBitCast(collection, to: CFArray.self)
            pointers = (0..<CFArrayGetCount(array)).map { CFArrayGetValueAtIndex(array, $0) }
        default:
            return nil
        }

        return withExtendedLifetime(collection) {
            var seenIDs = Set<String>()
            return pointers.compactMap { pointer -> (dictionary: SystemDictionary, reference: DCSDictionary)? in
                guard let pointer else { return nil }
                let reference = Unmanaged<DCSDictionary>.fromOpaque(pointer).takeUnretainedValue()
                guard let url = getURL(reference)?.takeUnretainedValue() as URL?, url.isFileURL,
                      let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      let entries = bundle.infoDictionary?["DCSDictionaryLanguages"] as? [[String: Any]] else { return nil }
                let languages = Set(entries.compactMap {
                    ($0["DCSDictionaryIndexLanguage"] as? String).flatMap(SystemDictionary.sourceLanguageCode)
                })
                guard !languages.isEmpty, seenIDs.insert(id).inserted else { return nil }

                let name = getName(reference)?.takeUnretainedValue() as String? ?? url.deletingPathExtension().lastPathComponent
                return (SystemDictionary(id: id, name: name, sourceLanguages: languages.sorted()), reference)
            }.sorted {
                let order = $0.dictionary.name.localizedStandardCompare($1.dictionary.name)
                return order == .orderedSame ? $0.dictionary.id < $1.dictionary.id : order == .orderedAscending
            }
        }
    }
}
