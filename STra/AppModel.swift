import AppKit
import Combine
import Foundation
import SwiftUI
import SwiftData
import Translation
import UserNotifications

struct OverlayContent: Equatable {
    var word: String
    var phonetic: String?
    var primaryTranslationState: OverlayPrimaryTranslationState
    var usesCompactPrimaryTranslationStyle: Bool
    var dictionarySections: [OverlayDictionarySection]
    var sourceLanguageIdentifier: String?

    init(
        word: String,
        phonetic: String?,
        primaryTranslationState: OverlayPrimaryTranslationState,
        usesCompactPrimaryTranslationStyle: Bool,
        dictionarySections: [OverlayDictionarySection] = [],
        sourceLanguageIdentifier: String? = nil
    ) {
        self.word = word
        self.phonetic = phonetic
        self.primaryTranslationState = primaryTranslationState
        self.usesCompactPrimaryTranslationStyle = usesCompactPrimaryTranslationStyle
        self.dictionarySections = dictionarySections
        self.sourceLanguageIdentifier = sourceLanguageIdentifier
    }

    nonisolated var translation: String {
        if case .ready(let text, _) = primaryTranslationState {
            return text
        }
        return word
    }

    nonisolated var dictionaryEntries: [DictionaryEntry] {
        dictionarySections.compactMap(\.entry)
    }

    nonisolated var hasReadyDictionaryEntries: Bool {
        !dictionaryEntries.isEmpty
    }

    /// Backward compatibility: returns definitions from first dictionary entry
    nonisolated var definitions: [DictionaryEntry.Definition] {
        dictionaryEntries.first?.definitions ?? []
    }

    /// Backward compatibility: returns source from first dictionary entry
    nonisolated var dictionarySource: DictionaryEntry.Source? {
        dictionaryEntries.first?.source
    }

    mutating func replaceSystemDictionaryResults(_ matches: [SystemDictionaryMatch]) {
        guard let index = dictionarySections.firstIndex(where: { $0.sourceType == .system }) else { return }
        let sections = matches.map { match in
            let entry = DictionaryEntry(
                word: word,
                phonetic: nil,
                definitions: [
                    .init(partOfSpeech: "", field: nil, meaning: match.definition, translation: nil, examples: [])
                ],
                source: .systemDictionary,
                synonyms: []
            )
            return OverlayDictionarySection(
                sourceType: .system,
                state: .ready(entry),
                systemDictionary: match.dictionary,
                systemDictionaryEntries: match.formattedEntries
            )
        }
        dictionarySections.replaceSubrange(index...index, with: sections)
    }
}

enum OverlayPronunciationKind: Equatable {
    case word
    case sentence
}

struct OverlayPronunciationRequest: Equatable {
    let id: UUID
    let kind: OverlayPronunciationKind
    let text: String
    let languageIdentifier: String?
}

nonisolated struct LearningDefinitionCommit: Equatable, Sendable {
    let word: String
    let definitionText: String
}

nonisolated struct OverlayStatePublicationDecision: Equatable, Sendable {
    let shouldUpdateState: Bool
    let shouldEndFirstPresentation: Bool

    static func make(isStateChanged: Bool, wasWindowVisible: Bool) -> Self {
        Self(
            shouldUpdateState: isStateChanged,
            shouldEndFirstPresentation: wasWindowVisible
        )
    }
}

@MainActor
enum LearningLookupPersistenceCoordinator {
    static func run(
        recordLookup: @escaping @MainActor @Sendable () async -> Void,
        awaitResults: @escaping @MainActor () async -> Void,
        isCurrent: @escaping @MainActor () -> Bool,
        makeFinalCommit: @escaping @MainActor () -> LearningDefinitionCommit?,
        updateDefinition: @escaping @MainActor (LearningDefinitionCommit) async -> Void
    ) async {
        let recordTask = Task {
            await recordLookup()
        }

        await awaitResults()

        guard !Task.isCancelled, isCurrent() else { return }

        await recordTask.value

        guard !Task.isCancelled,
              isCurrent(),
              let commit = makeFinalCommit() else {
            return
        }

        await updateDefinition(commit)
    }
}

enum OverlayPrimaryTranslationState: Equatable {
    case loading
    case ready(String, isFallback: Bool)
    case empty
    case failed(String)
}

struct OverlayDictionarySection: Equatable, Identifiable {
    let sourceType: DictionarySource.SourceType
    var state: OverlayDictionarySectionState
    var systemDictionary: SystemDictionary? = nil
    var systemDictionaryEntries: [SystemDictionaryEntry] = []
    var youdaoRoute: YoudaoDictionaryRoute? = nil
    var googleLookup: GoogleDictionaryLookup? = nil
    var googleDetectedSource: String? = nil
    var googlePlainTranslation: String? = nil

    var id: String {
        if let systemDictionary { return "system:\(systemDictionary.id)" }
        if let youdaoRoute { return "youdao:\(youdaoRoute.sectionID)" }
        return sourceType.rawValue
    }

    var entry: DictionaryEntry? {
        guard case .ready(let entry) = state else { return nil }
        return entry
    }
}

enum OverlayDictionarySectionState: Equatable {
    case loading
    case ready(DictionaryEntry)
    case empty
    case failed(String)
}

struct ParagraphTranslationLanguageOption: Equatable, Identifiable {
    let identifier: String
    let displayName: String

    var id: String { identifier }
}

struct ParagraphOverlayContent: Equatable {
    var originalText: String?
    var translationState: ParagraphOverlayTranslationState
    var showsNativeTranslation: Bool
    var serviceResults: [ServiceTranslationResult]
    var bodyFontSize: CGFloat
    var useFixedFontSize: Bool
    var languageOptions: [ParagraphTranslationLanguageOption]
    var sourceLanguageIdentifier: String?
    var selectedTargetLanguageIdentifier: String?
    var isRetranslating: Bool
    var isManualInputFallback: Bool
    var imageTranslationUsed: Bool

    init(
        originalText: String? = nil,
        translationState: ParagraphOverlayTranslationState,
        showsNativeTranslation: Bool = true,
        serviceResults: [ServiceTranslationResult] = [],
        bodyFontSize: CGFloat = 13,
        useFixedFontSize: Bool = false,
        languageOptions: [ParagraphTranslationLanguageOption] = [],
        sourceLanguageIdentifier: String? = nil,
        selectedTargetLanguageIdentifier: String? = nil,
        isRetranslating: Bool = false,
        isManualInputFallback: Bool = false,
        imageTranslationUsed: Bool = false
    ) {
        self.originalText = originalText
        self.translationState = translationState
        self.showsNativeTranslation = showsNativeTranslation
        self.serviceResults = serviceResults
        self.bodyFontSize = bodyFontSize
        self.useFixedFontSize = useFixedFontSize
        self.languageOptions = languageOptions
        self.sourceLanguageIdentifier = sourceLanguageIdentifier
        self.selectedTargetLanguageIdentifier = selectedTargetLanguageIdentifier
        self.isRetranslating = isRetranslating
        self.isManualInputFallback = isManualInputFallback
        self.imageTranslationUsed = imageTranslationUsed
    }
}

enum ParagraphOverlayTranslationState: Equatable {
    case loading
    case ready(String)
    case failed(String)
}

struct ServiceTranslationResult: Equatable, Identifiable {
    let sourceType: SentenceTranslationSource.SourceType
    let modelName: String?
    var state: TranslationResultState
    var duration: TimeInterval?

    init(
        sourceType: SentenceTranslationSource.SourceType,
        modelName: String?,
        state: TranslationResultState,
        duration: TimeInterval? = nil
    ) {
        self.sourceType = sourceType
        self.modelName = modelName
        self.state = state
        self.duration = duration
    }

    var id: String { sourceType.rawValue }

    static func == (lhs: ServiceTranslationResult, rhs: ServiceTranslationResult) -> Bool {
        lhs.sourceType == rhs.sourceType
            && lhs.modelName == rhs.modelName
            && lhs.state == rhs.state
            && lhs.duration == rhs.duration
    }
}

enum TranslationResultState: Equatable {
    case loading
    case ready(String)
    case failed(String)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var isReady: Bool {
        if case .ready = self { return true }
        return false
    }
}

enum OverlayState: Equatable {
    case idle
    case loading(String?)
    case ocrPreparing(isRegion: Bool)
    case ocrRecognizing
    case result(OverlayContent)
    case paragraphLoading
    case paragraphResult(ParagraphOverlayContent)
    case error(String)
    case noWord
}

private enum CachedLanguageAvailabilityStatus: String {
    case installed
    case supported
    case unsupported

    @available(macOS 15.0, *)
    init(_ status: LanguageAvailability.Status) {
        switch status {
        case .installed:
            self = .installed
        case .supported:
            self = .supported
        case .unsupported:
            self = .unsupported
        @unknown default:
            self = .unsupported
        }
    }

    @available(macOS 15.0, *)
    var translationStatus: LanguageAvailability.Status {
        switch self {
        case .installed:
            return .installed
        case .supported:
            return .supported
        case .unsupported:
            return .unsupported
        }
    }
}

private enum ActiveLookupMode {
    case word
    case ocrSentence
    case selectedTextSentence
}

enum OverlayOutsideClickDismissalPolicy {
    private static let protectedInset: CGFloat = 8

    static func shouldDismiss(
        mouseLocation: CGPoint,
        tapOverlayFrame: CGRect? = nil,
        isSentenceTranslationPresented: Bool,
        isParagraphOverlayPinned: Bool,
        isRegionInteractionActive: Bool,
        protectedFrames: [CGRect?]
    ) -> Bool {
        guard !isRegionInteractionActive else { return false }
        if let tapOverlayFrame, !tapOverlayFrame.isNull, !tapOverlayFrame.isEmpty {
            return !tapOverlayFrame.contains(mouseLocation)
        }

        guard isSentenceTranslationPresented, isParagraphOverlayPinned else { return false }
        return !protectedFrames.contains { frame in
            guard let frame, !frame.isNull, !frame.isEmpty else { return false }
            return frame.insetBy(dx: -protectedInset, dy: -protectedInset).contains(mouseLocation)
        }
    }
}

enum OverlayEscapeDismissalPolicy {
    private static let escapeKeyCode: UInt16 = 53

    static func shouldMonitor(
        isParagraphOverlayPresented: Bool,
        isTapKeptOverlayPresented: Bool
    ) -> Bool {
        isParagraphOverlayPresented || isTapKeptOverlayPresented
    }

    static func shouldDismiss(
        keyCode: UInt16,
        isParagraphOverlayPresented: Bool,
        isTapKeptOverlayPresented: Bool
    ) -> Bool {
        keyCode == escapeKeyCode
            && shouldMonitor(
                isParagraphOverlayPresented: isParagraphOverlayPresented,
                isTapKeptOverlayPresented: isTapKeptOverlayPresented
            )
    }
}

enum ParagraphOverlayControlPolicy {
    static func showsPinButton(
        isParagraphOverlayMode: Bool,
        isParagraphOverlayPinned: Bool,
        isTapKeptOverlay: Bool
    ) -> Bool {
        isParagraphOverlayMode && !isParagraphOverlayPinned && !isTapKeptOverlay
    }
}

enum PersistentSentencePresentationAction: Equatable {
    case presentNow
    case deferUntilRegionCompletes
    case discard
}

enum PersistentSentencePresentationPolicy {
    static func resolve(
        isSentenceTranslationPresented: Bool,
        hasPendingRegionLookup: Bool,
        isRegionInteractionActive: Bool
    ) -> PersistentSentencePresentationAction {
        if isSentenceTranslationPresented || hasPendingRegionLookup {
            return .presentNow
        }
        if isRegionInteractionActive {
            return .deferUntilRegionCompletes
        }
        return .discard
    }
}

enum PersistentOverlayApplicationActivationPolicy {
    static func shouldDismiss(
        isPersistentOverlayPresented: Bool,
        sourceApplicationProcessIdentifier: pid_t?,
        activatedApplicationProcessIdentifier: pid_t,
        ownApplicationProcessIdentifier: pid_t
    ) -> Bool {
        guard isPersistentOverlayPresented else { return false }
        guard activatedApplicationProcessIdentifier != ownApplicationProcessIdentifier else { return false }
        guard activatedApplicationProcessIdentifier != sourceApplicationProcessIdentifier else { return false }
        return true
    }
}

private struct OcrWordCandidate: Sendable {
    let word: RecognizedWord
    let captureRect: CGRect
    let wordBoxes: [CGRect]
}

private enum OcrWordCandidateLoadResult: Sendable {
    case missingScreenRecordingPermission
    case captureFailed
    case submitted(DualOCR.Submission<OcrWordCandidateLoadResult>)
    case noWord(captureRect: CGRect, wordBoxes: [CGRect])
    case word(OcrWordCandidate)
    case failed(message: String, captureRect: CGRect)
    case cancelled
}

@MainActor
final class AppModel: ObservableObject {
    @Published var overlayState: OverlayState = .idle
    var overlayAnchor: CGPoint = .zero
    var activeParagraphRect: CGRect? = nil
    @Published var overlayPreferredWidth: CGFloat? = nil
    @Published var isParagraphOverlayPinned: Bool = false
    @Published var isTapKeptOverlayPresented: Bool = false
    @Published private(set) var speechPlaybackState: SpeechPlaybackState = .idle
    @Published private(set) var activePronunciationRequest: OverlayPronunciationRequest?

    @Published var settings: SettingsStore
    let permissions: PermissionManager
    let translationBridge: TranslationBridge
    var modelContext: ModelContext
    lazy var learningService = LearningService(modelContext: modelContext)
    private var _languagePackManager: Any?

    @available(macOS 15.0, *)
    var languagePackManager: LanguagePackManager? {
        get { _languagePackManager as? LanguagePackManager }
        set { _languagePackManager = newValue }
    }

    private let hotkeyManager = HotkeyManager()
    private let captureService = ScreenCaptureService()
    private let ocrService = OCRService()
    private let localOCR = LocalOCREngine()
    private var activeOCRValidationID: UUID?
    private let selectedTextService: SelectedTextService
    private let onlineDictionaryService = OnlineDictionaryService()
    let systemDictionaryService = SystemDictionaryService()
    private let speechService = SpeechService()
    private let sentenceTranslationService: SentenceTranslationService
    private let imageTranslationService = ImageTranslationService()
    private let lookupPerformanceReporter: any LookupPerformanceReporting = LookupPerformanceReporter()
    private var cancellables = Set<AnyCancellable>()
    private var lookupTask: Task<Void, Never>?
    private var wakeRecoveryTask: Task<Void, Never>?
    private var activeLookupID: UUID?
    private var activeSelectedTextProbeRequest: SelectedTextProbeRequest?
    private var activeLookupTrace: LookupPerformanceTrace?
    private var isHotkeyActive = false
    private var activeLookupMode: ActiveLookupMode = .word
    private var lastAvailabilityKey: String?
    private var cachedLanguageStatuses: [String: CachedLanguageAvailabilityStatus] = [:]
    private var languageAvailabilityRefreshTask: Task<Void, Never>?
    private var languageAvailabilityRevision = 0
    private var paragraphTranslationTask: Task<Void, Never>?
    private var activeInPlaceImageTranslationContent: InPlaceImageTranslationContent?

    private var globalOverlayKeyMonitor: Any?
    private var localOverlayKeyMonitor: Any?
    private var globalOutsideClickMonitor: Any?
    private var localOutsideClickMonitor: Any?
    private var overlayLayoutRefreshWorkItem: DispatchWorkItem?
    private var translationServiceInitialized = false
    private var isParagraphRegionInteractionActive = false
    private var shouldRestoreParagraphOverlayAfterManualRegionCancel = true
    private var isPersistentSentencePresentationPending = false
    private var persistentOverlaySourceApplicationProcessIdentifier: pid_t?
    private let overlayLayoutRefreshInterval: TimeInterval = 0.04

    private let debugOverlayWindowController = DebugOverlayWindowController()
    private let paragraphHighlightWindowController = ParagraphHighlightWindowController()
    private let manualRegionSelectionWindowController = ManualRegionSelectionWindowController()
    private let inPlaceImageTranslationWindowController = InPlaceImageTranslationWindowController()
    lazy var overlayWindowController = OverlayWindowController(model: self)
    private let startupLanguageAvailabilityRetryDelays: [UInt64] = [
        1_000_000_000,
        2_000_000_000,
        3_000_000_000,
    ]

    @MainActor
    init(
        settings: SettingsStore? = nil,
        permissions: PermissionManager? = nil,
        modelContext: ModelContext,
        startsSystemServices: Bool = true,
        sentenceTranslationService: SentenceTranslationService? = nil
    ) {
        let resolvedSettings = settings ?? SettingsStore()
        let resolvedPermissions = permissions ?? PermissionManager()
        self.settings = resolvedSettings
        self.permissions = resolvedPermissions
        self.translationBridge = TranslationBridge()
        self.modelContext = modelContext
        self.sentenceTranslationService = sentenceTranslationService ?? SentenceTranslationService()
        self.selectedTextService = SelectedTextService()

        // Forward SettingsStore changes to AppModel so SwiftUI redraws
        resolvedSettings.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        speechService.$playbackState
            .sink { [weak self] state in
                self?.speechPlaybackState = state
                if case .idle = state {
                    self?.activePronunciationRequest = nil
                }
            }
            .store(in: &cancellables)

        if #available(macOS 15.0, *) {
            let manager = LanguagePackManager()
            self.languagePackManager = manager
            // Forward LanguagePackManager changes to AppModel so SwiftUI redraws
            manager.objectWillChange
                .sink { [weak self] _ in
                    self?.objectWillChange.send()
                }
                .store(in: &cancellables)

            manager.$languageStatuses
                .sink { [weak self] statuses in
                    self?.syncCachedLanguageStatuses(statuses)
                }
                .store(in: &cancellables)
        }
        hotkeyManager.onLookup = { [weak self] mouseLocation in
            self?.handleHotkeyTrigger(at: mouseLocation)
        }
        hotkeyManager.onRegion = { [weak self] in
            self?.handleRegionHotkey()
        }
        // Layout tests need the model without registering shortcuts or probing system permissions.
        guard startsSystemServices else { return }
        bindSettings()
        resolvedPermissions.$status
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        paragraphHighlightWindowController.onResizeBegan = { [weak self] in
            Task { @MainActor in
                self?.handleParagraphRegionResizeBegan()
            }
        }
        paragraphHighlightWindowController.onResizeCompleted = { [weak self] rect in
            Task { @MainActor in
                self?.handleParagraphRegionResizeCompleted(rect)
            }
        }
        resolvedPermissions.refreshStatus()
        Task {
            await checkLanguageAvailability(notifyUser: false)
        }
    }

    func setHotkeyRecording(_ recording: Bool) {
        hotkeyManager.isRecording = recording
        if recording { dismissOverlay() }
    }

    private func handleHotkeyTrigger(at mouseLocation: CGPoint) {
        guard !isParagraphRegionInteractionActive else { return }
        switch overlayState {
        case .ocrPreparing, .ocrRecognizing, .error:
            hideOverlay()
        default:
            break
        }
        if #available(macOS 15.0, *) {
            ensureTranslationService()
        }
        isHotkeyActive = false
        activeLookupMode = .word
        isParagraphOverlayPinned = false
        isPersistentSentencePresentationPending = false
        persistentOverlaySourceApplicationProcessIdentifier = nil
        isTapKeptOverlayPresented = false
        hideInPlaceImageTranslation()
        stopOverlayEscapeMonitoring()
        paragraphHighlightWindowController.hide()
        setOverlayAnchor(mouseLocation)
        overlayWindowController.setInteractive(false)
        startLookup(at: mouseLocation)
        keepOverlayAfterTap()
    }

    private func preparePersistentRegionResult() {
        isHotkeyActive = false
        isTapKeptOverlayPresented = false
        debugOverlayWindowController.hide()
        paragraphHighlightWindowController.hide()

        switch PersistentSentencePresentationPolicy.resolve(
            isSentenceTranslationPresented: isSentenceTranslationPresented,
            hasPendingRegionLookup: activeLookupMode == .ocrSentence && activeLookupID != nil,
            isRegionInteractionActive: isParagraphRegionInteractionActive
        ) {
        case .presentNow:
            presentPersistentSentenceTranslation()
        case .deferUntilRegionCompletes:
            isPersistentSentencePresentationPending = true
        case .discard:
            activeLookupMode = .word
            stopOverlayEscapeMonitoring()
        }
    }

    private func presentPersistentSentenceTranslation() {
        isPersistentSentencePresentationPending = false
        isHotkeyActive = false
        isParagraphOverlayPinned = true
        armPersistentOverlayApplicationMonitoring()
        overlayWindowController.setInteractive(true)
        syncOverlayDismissalMonitoring()
    }

    private func handleRegionHotkey() {
        guard !isParagraphRegionInteractionActive else { return }
        if #available(macOS 15.0, *) {
            ensureTranslationService()
        }
        dismissOverlay()
        isHotkeyActive = true
        beginNewManualParagraphRegionSelection()
        preparePersistentRegionResult()
    }

    func playOverlayPronunciation(kind: OverlayPronunciationKind) {
        let request: OverlayPronunciationRequest?
        switch kind {
        case .word:
            guard case .result(let content) = overlayState else { return }
            let text = content.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            request = OverlayPronunciationRequest(
                id: UUID(),
                kind: kind,
                text: text,
                languageIdentifier: content.sourceLanguageIdentifier
            )
        case .sentence:
            guard case .paragraphResult(let content) = overlayState,
                  let originalText = content.originalText else { return }
            let text = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return }
            request = OverlayPronunciationRequest(
                id: UUID(),
                kind: kind,
                text: text,
                languageIdentifier: content.sourceLanguageIdentifier
            )
        }

        guard let request else { return }
        activePronunciationRequest = request
        let provider = kind == .word ? settings.wordTTSProvider : settings.sentenceTTSProvider
        speechService.speak(
            request.text,
            language: request.languageIdentifier.flatMap { Locale.Language(identifier: $0).languageCode?.identifier },
            provider: provider,
            useAmericanAccent: settings.englishAccent.isAmerican,
            requestID: request.id
        )
    }

    func isPronunciationPlaying(kind: OverlayPronunciationKind) -> Bool {
        let requestMatches = activePronunciationRequest?.kind == kind
        let automaticKindMatches: Bool = switch (kind, activeLookupMode) {
        case (.word, .word), (.sentence, .selectedTextSentence), (.sentence, .ocrSentence):
            true
        default:
            false
        }
        guard requestMatches || (activePronunciationRequest == nil && automaticKindMatches) else { return false }
        switch speechPlaybackState {
        case .loading, .playing:
            return true
        case .idle, .failed:
            return false
        }
    }

    func dismissOverlay() {
        activeLookupMode = .word
        isHotkeyActive = false
        isTapKeptOverlayPresented = false
        stopOverlayEscapeMonitoring()
        cancelActiveLookupWork()
        hideOverlay()
    }

    private func keepOverlayAfterTap() {
        isTapKeptOverlayPresented = true
        overlayWindowController.setInteractive(true)
        syncOverlayDismissalMonitoring()
    }

    func toggleParagraphOverlayPin() {
        isParagraphOverlayPinned.toggle()
        if isParagraphOverlayPinned {
            armPersistentOverlayApplicationMonitoring()
            overlayWindowController.setInteractive(true)
        } else {
            persistentOverlaySourceApplicationProcessIdentifier = nil
        }
        syncOverlayDismissalMonitoring()
    }

    func beginParagraphOverlayDrag() {
        guard isParagraphOverlayPresented, isParagraphOverlayPinned else { return }
        overlayWindowController.beginManualPositioning()
    }

    func updateParagraphOverlayDrag(translation: CGSize) {
        guard isParagraphOverlayPresented, isParagraphOverlayPinned else { return }
        overlayWindowController.moveBy(translation: translation)
    }

    func endParagraphOverlayDrag() {
        guard isParagraphOverlayPresented, isParagraphOverlayPinned else { return }
        overlayWindowController.endManualPositioning()
        refreshParagraphOverlayLayoutImmediately()
    }

    func beginManualParagraphRegionSelection() {
        guard isParagraphOverlayPresented else { return }
        beginManualParagraphRegionSelection(restoresOverlayOnCancel: true)
    }

    private func beginNewManualParagraphRegionSelection() {
        isPersistentSentencePresentationPending = false
        activeLookupMode = .ocrSentence
        cancelActiveLookupWork()
        setOverlayAnchor(NSEvent.mouseLocation)
        beginManualParagraphRegionSelection(restoresOverlayOnCancel: false)
    }

    private func beginManualParagraphRegionSelection(restoresOverlayOnCancel: Bool) {
        guard permissions.status.screenRecording else {
            updateOverlay(state: .error(L("Enable Screen Recording")), anchor: overlayAnchor)
            return
        }

        isParagraphRegionInteractionActive = true
        shouldRestoreParagraphOverlayAfterManualRegionCancel = restoresOverlayOnCancel
        overlayWindowController.hideWindowOnly()
        hideInPlaceImageTranslation()
        paragraphHighlightWindowController.hide()
        debugOverlayWindowController.hide()

        manualRegionSelectionWindowController.begin(
            onComplete: { [weak self] rect in
                Task { @MainActor in
                    self?.handleManualParagraphRegionSelectionCompleted(rect)
                }
            },
            onCancel: { [weak self] in
                Task { @MainActor in
                    self?.handleManualParagraphRegionSelectionCancelled()
                }
            }
        )
    }

    private func handleManualParagraphRegionSelectionCompleted(_ rect: CGRect) {
        isParagraphRegionInteractionActive = false
        shouldRestoreParagraphOverlayAfterManualRegionCancel = true
        let didStartLookup = handleParagraphRegionResizeCompleted(rect)

        guard isPersistentSentencePresentationPending else { return }
        if didStartLookup {
            presentPersistentSentenceTranslation()
        } else {
            isPersistentSentencePresentationPending = false
        }
    }

    private func handleManualParagraphRegionSelectionCancelled() {
        isParagraphRegionInteractionActive = false
        isPersistentSentencePresentationPending = false
        if shouldRestoreParagraphOverlayAfterManualRegionCancel, isParagraphOverlayPresented {
            overlayWindowController.show(at: overlayAnchor, makeKey: true)
            overlayWindowController.setInteractive(true)
        } else {
            activeLookupMode = .word
            isHotkeyActive = false
            cancelActiveLookupWork()
            hideOverlay()
        }
        shouldRestoreParagraphOverlayAfterManualRegionCancel = true
        syncOverlayDismissalMonitoring()
    }

    private func startLookup(at mouseLocation: CGPoint) {
        activeLookupMode = .word
        hideInPlaceImageTranslation()
        cancelActiveLookupWork(outcome: .superseded)
        let lookupID = UUID()
        let trace = LookupPerformanceTrace(lookupID: lookupID)
        activeLookupID = lookupID
        activeLookupTrace = trace
        lookupPerformanceReporter.beginLookup(trace)

        let selectedTextEnabled = settings.selectedTextTranslationEnabled
        let hasAccessibilityPermission = permissions.status.accessibility
        let selectedTextProbeRequest = selectedTextEnabled
            && hasAccessibilityPermission
            ? SelectedTextProbeRequest.capture(mouseLocation: mouseLocation)
            : nil
        activeSelectedTextProbeRequest = selectedTextProbeRequest
        let request = SinglePressLookupRequest(
            lookupID: lookupID,
            mouseLocation: mouseLocation,
            selectedTextEnabled: selectedTextEnabled,
            clipboardFallbackEnabled: settings.selectedTextClipboardFallback,
            hasAccessibilityPermission: hasAccessibilityPermission,
            selectedTextProbeRequest: selectedTextProbeRequest
        )
        lookupTask = Task { [weak self] in
            await self?.performLookup(request: request)
        }
    }

    private func handleParagraphRegionResizeBegan() {
        isParagraphRegionInteractionActive = true
        overlayWindowController.hideWindowOnly()
        hideInPlaceImageTranslation()
    }

    @discardableResult
    private func handleParagraphRegionResizeCompleted(_ rect: CGRect) -> Bool {
        isParagraphRegionInteractionActive = false
        guard rect.width > 0, rect.height > 0 else { return false }
        guard permissions.status.screenRecording else {
            updateOverlay(state: .error(L("Enable Screen Recording")), anchor: overlayAnchor)
            return false
        }

        activeLookupMode = .ocrSentence
        isHotkeyActive = true
        cancelActiveLookupWork()

        let lookupID = UUID()
        activeLookupID = lookupID
        activeParagraphRect = rect
        overlayPreferredWidth = max(320, rect.width)
        paragraphHighlightWindowController.show(at: rect)
        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: rect)
        }
        setOverlayAnchor(CGPoint(x: rect.midX, y: rect.minY))
        if ParagraphRegionLoadingOverlayPolicy.shouldShowLoadingOverlay(
            presentationMode: settings.sentenceTranslationPresentationMode
        ) {
            updateOverlay(state: .paragraphLoading, anchor: overlayAnchor)
        } else {
            overlayWindowController.hideWindowOnly()
        }

        lookupTask = Task { [weak self] in
            await self?.performManualParagraphRegionLookup(rect: rect, lookupID: lookupID)
        }
        return true
    }

    private var shouldPrepareVisionEagerly: Bool {
        usesImageSentenceTranslation
            || settings.ocrPreferredLanguages.contains { !LocalOCRLanguageCoverage.supports($0) }
    }

    func prepareOCR() {
        Task { await localOCR.prepare() }
        if shouldPrepareVisionEagerly {
            ocrService.startPreparation(preferredLanguages: settings.ocrPreferredLanguages)
        }
    }

    private func presentDualOCR<Value: Sendable>(
        lookupID: UUID,
        timing: OCRTiming,
        text: @escaping @Sendable (Value) -> String?,
        submission: DualOCR.Submission<Value>,
        present: @escaping @MainActor (Value, UUID, OCRPresentationCommit?) async -> Void
    ) async {
        var provisional: (value: Value, commit: OCRPresentationCommit, task: Task<Void, Never>)?
        activeOCRValidationID = lookupID
        defer {
            if activeOCRValidationID == lookupID { activeOCRValidationID = nil }
            provisional?.commit.resolve(accept: false)
            provisional?.task.cancel()
        }

        let final = await DualOCR.run(submission, timing: timing, text: text) { value in
            guard activeLookupID == lookupID, !Task.isCancelled else { return }
            let commit = OCRPresentationCommit()
            let task = Task {
                defer { commit.markPresented() }
                await present(value, lookupID, commit)
            }
            provisional = (value, commit, task)
            await commit.waitForPresentation()
        }
        guard let final, activeLookupID == lookupID, !Task.isCancelled else { return }
        activeOCRValidationID = nil
        guard let provisional else {
            await present(final, lookupID, nil)
            return
        }

        if text(final).map(OCRArbitration<Value>.normalized) == text(provisional.value).map(OCRArbitration<Value>.normalized) {
            provisional.commit.resolve(accept: true)
            await provisional.task.value
        } else {
            let revisionID = UUID()
            activeLookupID = revisionID
            provisional.commit.resolve(accept: false)
            provisional.task.cancel()
            translationBridge.cancelAllPendingRequests()
            await present(final, revisionID, nil)
        }
    }

    func performLookup(request: SinglePressLookupRequest) async {
        let lookupID = request.lookupID
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        let performance = lookupPerformanceContext(for: lookupID)
        performance?.begin(.routeResolution)
        let timing = settings.ocrTiming
        let preferredLanguages = settings.ocrPreferredLanguages
        let selectedTextProbeRequest = request.selectedTextProbeRequest
        var ocrRouteConfirmed = false
        var showsProvisional = false
        var ocrProgress: OverlayState?
        let showOCRProgress: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.activeLookupID == lookupID, !Task.isCancelled,
                  ocrRouteConfirmed, !showsProvisional, let ocrProgress else { return }
            self.updateOverlay(state: ocrProgress, anchor: request.mouseLocation)
        }
        let decision = await SinglePressLookupCoordinator.resolve(
            request: request,
            accessibilityProbe: { [weak self] probeRequest in
                guard let self else {
                    return SinglePressLookupResolution(
                        intent: .ocrWord,
                        shouldTryClipboardFallback: false
                    )
                }
                guard let selectedTextProbeRequest else {
                    return SinglePressLookupResolution(
                        intent: .ocrWord,
                        shouldTryClipboardFallback: false
                    )
                }
                performance?.begin(.accessibilityProbe)
                let resolution = await self.resolveSinglePressLookupIntent(
                    request: probeRequest,
                    selectedTextProbeRequest: selectedTextProbeRequest
                )
                let remainsActive = !Task.isCancelled
                    && self.activeLookupID == probeRequest.lookupID
                performance?.end(
                    .accessibilityProbe,
                    outcome: remainsActive ? .succeeded : .cancelled
                )
                return resolution
            },
            clipboardProbe: { [weak self] probeRequest in
                guard let self, self.activeLookupID == lookupID,
                      selectedTextProbeRequest?.hasCurrentScreenConfiguration != false else { return nil }
                performance?.begin(.clipboardFallback)
                let snapshot = await self.selectedTextService.clipboardFallbackSnapshot(
                    isEnabled: probeRequest.clipboardFallbackEnabled
                )
                let remainsActive = !Task.isCancelled
                    && self.activeLookupID == probeRequest.lookupID
                performance?.end(
                    .clipboardFallback,
                    outcome: remainsActive
                        ? (snapshot == nil ? .failed : .succeeded)
                        : .cancelled
                )
                if let snapshot {
                    self.debugSelectedTextRoute(
                        "clipboard fallback succeeded text=\"\(self.truncate(snapshot.text))\""
                    )
                }
                return snapshot
            },
            loadOCRCandidate: { [weak self] candidateRequest in
                guard let self, self.activeLookupID == lookupID,
                      selectedTextProbeRequest?.hasCurrentScreenConfiguration != false else {
                    return OcrWordCandidateLoadResult.cancelled
                }
                return await self.loadOcrWordCandidate(request: candidateRequest, timing: timing, preferredLanguages: preferredLanguages) { isWaiting in
                    ocrProgress = isWaiting ? .ocrPreparing(isRegion: false) : .ocrRecognizing
                    showOCRProgress()
                }
            },
            routeResolved: { [weak self] route in
                guard let self else { return }
                if case .ocr = route {
                    ocrRouteConfirmed = true
                    showOCRProgress()
                }
                performance?.end(.routeResolution, outcome: .succeeded)
                guard let trace = performance?.trace else { return }
                switch route {
                case .selectedText(let source):
                    self.lookupPerformanceReporter.recordRoute(
                        source == .clipboard
                            ? .clipboardSelection
                            : .accessibilitySelection,
                        trace: trace
                    )
                case .ocr:
                    self.lookupPerformanceReporter.recordRoute(
                        .directOCR,
                        trace: trace
                    )
                }
            },
            isRequestCurrent: { [weak self] in
                self?.activeLookupID == lookupID
                    && selectedTextProbeRequest?.hasCurrentScreenConfiguration != false
            }
        )

        guard !Task.isCancelled, activeLookupID == lookupID else {
            performance?.end(.routeResolution, outcome: .cancelled)
            return
        }

        switch decision {
        case .selectedText(let snapshot):
            await performSelectedTextLookup(
                snapshot: snapshot,
                request: request
            )

        case .ocr(let candidate):
            activeLookupMode = .word
            if case .submitted(let submission) = candidate {
                await presentDualOCR(
                    lookupID: lookupID, timing: timing,
                    text: { result in
                        guard case .word(let candidate) = result else { return nil }
                        return candidate.word.text
                    },
                    submission: submission,
                    present: { result, revision, commit in
                        showsProvisional = commit != nil
                        await self.presentOcrWordCandidate(result, request: request, lookupID: revision, commit: commit)
                    }
                )
            } else {
                await presentOcrWordCandidate(candidate, request: request, lookupID: lookupID)
            }

        case .cancelled:
            performance?.end(.routeResolution, outcome: .cancelled)
        }
    }

    private func loadOcrWordCandidate(
        request: SinglePressLookupRequest,
        timing: OCRTiming,
        preferredLanguages: [String],
        onPreparationWait: @escaping (Bool) -> Void
    ) async -> OcrWordCandidateLoadResult {
        let lookupID = request.lookupID
        let mouseLocation = request.mouseLocation
        let performance = lookupPerformanceContext(for: lookupID)
        guard permissions.status.screenRecording else {
            return .missingScreenRecordingPermission
        }

        guard let capture = await captureService.captureAroundCursor(
            at: mouseLocation,
            performance: performance
        ) else {
            return Task.isCancelled || activeLookupID != lookupID
                ? .cancelled
                : .captureFailed
        }
        guard !Task.isCancelled, activeLookupID == lookupID else { return .cancelled }

        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: capture.region.rect)
        }

        let rect = capture.region.rect
        let image = capture.image
        let point = normalizedCursorPoint(mouseLocation, in: rect)
        let vision = { @MainActor in
            await self.recognizeVisionWord(
                image: image, rect: rect, lookupID: lookupID, point: point,
                preferredLanguages: preferredLanguages, onPreparationWait: onPreparationWait
            )
        }
        return .submitted(DualOCR.Submission(timing: timing, vision: vision) {
            guard let match = await self.localOCR.recognizeWord(in: image, point: point) else { return nil }
            return .word(OcrWordCandidate(word: match.word, captureRect: rect, wordBoxes: match.boxes))
        })
    }

    private func recognizeVisionWord(
        image: CGImage, rect: CGRect, lookupID: UUID, point: CGPoint,
        preferredLanguages: [String], onPreparationWait: (Bool) -> Void
    ) async -> OcrWordCandidateLoadResult {
        let performance = lookupPerformanceContext(for: lookupID)
        do {
            try await ocrService.waitForPreparation(preferredLanguages: preferredLanguages) { onPreparationWait(true) }
            guard !Task.isCancelled, activeLookupID == lookupID else { return .cancelled }
            onPreparationWait(false)
            performance?.begin(.ocr)
            let words = try await ocrService.recognizeWords(
                in: image,
                preferredLanguages: preferredLanguages
            )
            guard !Task.isCancelled, activeLookupID == lookupID else {
                performance?.end(.ocr, outcome: .cancelled)
                return .cancelled
            }
            performance?.end(.ocr, outcome: .succeeded)

            let wordBoxes = words.map(\.boundingBox)
            guard let selected = selectWord(from: words, normalizedPoint: point) else {
                return .noWord(
                    captureRect: rect,
                    wordBoxes: wordBoxes
                )
            }
            return .word(
                OcrWordCandidate(
                    word: selected,
                    captureRect: rect,
                    wordBoxes: wordBoxes
                )
            )
        } catch is CancellationError {
            performance?.end(.ocr, outcome: .cancelled)
            return .cancelled
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else {
                performance?.end(.ocr, outcome: .cancelled)
                return .cancelled
            }
            performance?.end(.ocr, outcome: .failed)
            return .failed(
                message: ocrFailureMessage(for: error),
                captureRect: rect
            )
        }
    }

    private func presentOcrWordCandidate(
        _ result: OcrWordCandidateLoadResult,
        request: SinglePressLookupRequest,
        lookupID: UUID,
        commit: OCRPresentationCommit? = nil
    ) async {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }

        switch result {
        case .missingScreenRecordingPermission:
            updateOverlay(
                state: .error(L("Enable Screen Recording")),
                anchor: request.mouseLocation
            )

        case .captureFailed:
            debugOverlayWindowController.hide()
            updateOverlay(state: .error(L("Capture failed")), anchor: request.mouseLocation)

        case .noWord(let captureRect, let wordBoxes):
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(
                    at: captureRect,
                    wordBoxes: wordBoxes
                )
                updateOverlay(state: .noWord, anchor: request.mouseLocation)
            } else {
                debugOverlayWindowController.hide()
                hideOverlay()
            }

        case .word(let candidate):
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(
                    at: candidate.captureRect,
                    wordBoxes: candidate.wordBoxes
                )
            } else {
                debugOverlayWindowController.hide()
            }
            await performResolvedOcrWordLookup(
                recognizedWord: candidate.word,
                request: request,
                lookupID: lookupID,
                commit: commit
            )

        case .failed(let message, let captureRect):
            if settings.debugShowOcrRegion {
                debugOverlayWindowController.show(at: captureRect)
            }
            updateOverlay(state: .error(message), anchor: request.mouseLocation)

        case .submitted, .cancelled:
            return
        }
    }

    private func ocrFailureMessage(for error: Error) -> String {
        switch error as? OCRExecutionError {
        case .timedOut:
            return L("Text recognition timed out. Please try again.")
        case .busy:
            return L("Text recognition is busy. Please try again shortly.")
        default:
            return L("Text recognition failed. Please try again.")
        }
    }

    private func performResolvedOcrWordLookup(
        recognizedWord: RecognizedWord,
        request: SinglePressLookupRequest,
        lookupID: UUID,
        commit: OCRPresentationCommit?
    ) async {
        let mouseLocation = request.mouseLocation
        let performance = lookupPerformanceContext(for: lookupID)

        guard !Task.isCancelled, activeLookupID == lookupID else { return }

        let word = recognizedWord.text
        let systemDictionaryIDs = settings.activeSystemDictionaryIDs
        let googleTarget = settings.activeGoogleDictionaryTarget
        let detectedLanguage = OCRWordLanguage.detectLanguage(of: word, context: recognizedWord.context)
        let googleLookup = googleTarget.flatMap { GoogleDictionaryLookup(detectedLanguage: detectedLanguage, target: $0) }
        let youdaoRoutes = settings.youdaoDictionaryRoutes(for: word, language: detectedLanguage)
        let includesFreeDictionary = settings.shouldLookupFreeDictionary(language: detectedLanguage)
        let usesSentencePair = shouldPerformLookup(for: word)
        let languagePair = resolveLookupLanguagePair(for: word, detectedLanguage: detectedLanguage)
        let sourceLanguage = languagePair.translationSource
        let targetLanguage = languagePair.targetLanguage
        let pronunciationLanguage = detectedLanguage ?? (usesSentencePair ? languagePair.knownSourceIdentifier : nil)
        let supportedDictionarySources = dictionarySources(
            includesSystem: !systemDictionaryIDs.isEmpty,
            includesYoudao: !youdaoRoutes.isEmpty,
            includesGoogle: googleLookup != nil,
            includesFreeDictionary: includesFreeDictionary
        )
        guard usesSentencePair || !supportedDictionarySources.isEmpty else {
            hideOverlay()
            return
        }

        let applySideEffects: @MainActor () -> Void = { [self] in
            if usesSentencePair && settings.playWordPronunciation {
                speechService.speak(
                    word,
                    language: pronunciationLanguage.flatMap { Locale.Language(identifier: $0).languageCode?.identifier },
                    provider: settings.wordTTSProvider,
                    useAmericanAccent: settings.englishAccent.isAmerican,
                    performance: performance
                )
            }

            if usesSentencePair && settings.copyWord {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(word, forType: .string)
            }
        }
        if commit == nil { applySideEffects() }
        guard !Task.isCancelled, activeLookupID == lookupID else { return }

        let initialContent = makeInitialOverlayContent(
            word: word,
            sources: supportedDictionarySources,
            youdaoRoutes: youdaoRoutes,
            googleLookup: googleLookup,
            primaryTranslationState: usesSentencePair
                ? (languagePair.isSameLanguage ? .ready(word, isFallback: false) : .loading)
                : .empty,
            sourceLanguageIdentifier: pronunciationLanguage
        )
        updateOverlay(state: .result(initialContent), anchor: mouseLocation)
        commit?.markPresented()

        let awaitResults: @MainActor () async -> Void = { [weak self, onlineDictionaryService, systemDictionaryService, translationBridge] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                if usesSentencePair && !languagePair.isSameLanguage {
                    if #available(macOS 15.0, *) {
                        group.addTask { [weak self, translationBridge] in
                            guard let self else { return }
                            let translationState = await self.loadPrimaryTranslationState(
                                word: word,
                                languagePair: languagePair,
                                sourceLanguage: sourceLanguage,
                                targetLanguage: targetLanguage,
                                translationBridge: translationBridge
                            )
                            await self.applyPrimaryTranslationState(
                                translationState,
                                lookupID: lookupID,
                                anchor: mouseLocation
                            )
                        }
                        await Task.yield()
                    }
                }

                if !systemDictionaryIDs.isEmpty {
                    group.addTask { [weak self] in
                        let matches = await systemDictionaryService.lookup(word, language: detectedLanguage, selectedIDs: systemDictionaryIDs)
                        guard !Task.isCancelled else { return }
                        await self?.applySystemDictionaryResults(matches, lookupID: lookupID, anchor: mouseLocation)
                    }
                }

                for mode in YoudaoDictionaryRoute.Mode.allCases {
                    let routes = youdaoRoutes.filter { $0.mode == mode }
                    guard !routes.isEmpty else { continue }
                    group.addTask { [weak self, onlineDictionaryService] in
                        let html = await onlineDictionaryService.lookupYoudao(word, mode: mode)
                        guard !Task.isCancelled else { return }
                        for route in routes {
                            let entry = html.flatMap { OnlineDictionaryService.parseYoudaoHTML($0, word: word, route: route) }
                            await self?.applyYoudaoDictionaryResult(entry, route: route, lookupID: lookupID, anchor: mouseLocation)
                        }
                    }
                }

                if let googleLookup {
                    group.addTask { [weak self, onlineDictionaryService] in
                        let result: Result<GoogleDictionaryResult?, Error>
                        do {
                            result = .success(try await onlineDictionaryService.lookupGoogle(word, direction: googleLookup))
                        } catch {
                            result = .failure(error)
                        }
                        guard !Task.isCancelled else { return }
                        await self?.applyGoogleDictionaryResult(result, lookupID: lookupID, anchor: mouseLocation)
                    }
                }

                if includesFreeDictionary {
                    group.addTask { [weak self, onlineDictionaryService] in
                        let entry = await onlineDictionaryService.lookupFreeDictionary(word)
                        guard !Task.isCancelled else { return }
                        await self?.applyFreeDictionaryResult(entry, lookupID: lookupID, anchor: mouseLocation)
                    }
                }
            }
        }

        if !usesSentencePair {
            await awaitResults()
            if !Task.isCancelled, activeLookupID == lookupID,
               case .result(let content) = overlayState, content.dictionarySections.isEmpty {
                hideOverlay()
            }
            return
        }

        await LearningLookupPersistenceCoordinator.run(
            recordLookup: { [learningService] in
                if let commit {
                    guard await commit.accepted(), self.activeLookupID == lookupID, !Task.isCancelled else { return }
                    applySideEffects()
                }
                performance?.begin(.learningRecord)
                await learningService.recordLookup(
                    word: word,
                    sourceLanguageIdentifier: languagePair.knownSourceIdentifier
                )
                performance?.end(.learningRecord, outcome: .succeeded)
            },
            awaitResults: awaitResults,
            isCurrent: { [weak self] in
                guard let self else { return false }
                return self.activeLookupID == lookupID
            },
            makeFinalCommit: { [weak self] in
                guard let self,
                      case .result(let finalContent) = self.overlayState,
                      let definitionText = Self.learningDefinitionText(from: finalContent) else {
                    return nil
                }
                return LearningDefinitionCommit(
                    word: finalContent.word,
                    definitionText: definitionText
                )
            },
            updateDefinition: { [learningService] commit in
                performance?.begin(.learningDefinition)
                _ = await learningService.updateDefinition(
                    word: commit.word,
                    definitionText: commit.definitionText
                )
                performance?.end(.learningDefinition, outcome: .succeeded)
            }
        )
    }

    private func resolveSinglePressLookupIntent(
        request: SinglePressLookupRequest,
        selectedTextProbeRequest: SelectedTextProbeRequest
    ) async -> SinglePressLookupResolution {
        let mouseLocation = request.mouseLocation
        debugSelectedTextRoute(
            """
            start mouse=\(describe(point: mouseLocation)) \
            selectedTextEnabled=\(request.selectedTextEnabled) \
            accessibility=\(request.hasAccessibilityPermission) \
            bundlePath=\(Bundle.main.bundlePath) \
            home=\(NSHomeDirectory()) \
            tmp=\(FileManager.default.temporaryDirectory.path)
            """
        )

        guard request.selectedTextEnabled else {
            debugSelectedTextRoute("decision=ocrWord reason=featureDisabled")
            return SinglePressLookupResolution(intent: .ocrWord, shouldTryClipboardFallback: false)
        }

        guard request.hasAccessibilityPermission else {
            debugSelectedTextRoute("decision=ocrWord reason=missingAccessibility")
            return SinglePressLookupResolution(intent: .ocrWord, shouldTryClipboardFallback: false)
        }

        let selectionSnapshot = await selectedTextService.currentSelectionSnapshot(
            request: selectedTextProbeRequest
        )
        var selectionRejectionReason: String?
        if let selectionSnapshot {
            debugSelectedTextRoute(
                "snapshot text=\"\(truncate(selectionSnapshot.text))\" bounds=\(selectionSnapshot.bounds.map { describe(rect: $0) } ?? "nil") sourceApp=\(selectionSnapshot.sourceAppIdentifier ?? "nil")"
            )
            selectionRejectionReason = SinglePressLookupRouter.selectedTextRejectionReason(
                mouseLocation: mouseLocation,
                selectionSnapshot: selectionSnapshot
            )
            if let rejectionReason = selectionRejectionReason {
                debugSelectedTextRoute("snapshotRejected reason=\(rejectionReason)")
            }
        } else {
            debugSelectedTextRoute("snapshot=nil")
        }

        let intent = SinglePressLookupRouter.resolve(
            mouseLocation: mouseLocation,
            isSelectedTextTranslationEnabled: true,
            hasAccessibilityPermission: true,
            selectionSnapshot: selectionSnapshot
        )
        switch intent {
        case .selectedTextSentence:
            debugSelectedTextRoute("decision=selectedTextSentence")
        case .ocrWord:
            debugSelectedTextRoute("decision=ocrWord")
        }
        return SinglePressLookupResolution(
            intent: intent,
            shouldTryClipboardFallback: selectionSnapshot == nil
                || ClipboardFallbackPolicy.shouldTryAfterAccessibilityRejection(selectionRejectionReason)
        )
    }

    private func performSelectedTextLookup(snapshot: SelectedTextSnapshot, request: SinglePressLookupRequest) async {
        let term = snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let selectedIDs = settings.activeSystemDictionaryIDs
        let language = selectedIDs.isEmpty ? nil : OCRWordLanguage.detectLanguage(of: term, context: nil)
        let matches = await systemDictionaryService.lookup(
            term, language: language, selectedIDs: selectedIDs, requiresWholeTerm: true
        )
        guard !Task.isCancelled, activeLookupID == request.lookupID,
              request.selectedTextProbeRequest?.hasCurrentScreenConfiguration != false else { return }

        activeSelectedTextProbeRequest = nil
        guard !matches.isEmpty else {
            activeLookupMode = .selectedTextSentence
            await performSelectedTextSentenceLookup(
                snapshot: snapshot, lookupID: request.lookupID, mouseLocation: request.mouseLocation
            )
            return
        }

        activeLookupMode = .word
        activeParagraphRect = nil
        overlayPreferredWidth = nil
        paragraphHighlightWindowController.hide()
        let pronunciationLanguage = language.flatMap { code in
            matches.contains { $0.dictionary.supports(code) } ? code : nil
        }
        var content = OverlayContent(
            word: term,
            phonetic: nil,
            primaryTranslationState: .empty,
            usesCompactPrimaryTranslationStyle: true,
            dictionarySections: [.init(sourceType: .system, state: .loading)],
            sourceLanguageIdentifier: pronunciationLanguage
        )
        content.replaceSystemDictionaryResults(matches)
        lookupPerformanceContext(for: request.lookupID)?.mark(.dictionaryFirstReady)
        updateOverlay(state: .result(content), anchor: request.mouseLocation)
        if settings.playWordPronunciation {
            playOverlayPronunciation(kind: .word)
        }
    }

    private func performSelectedTextSentenceLookup(
        snapshot: SelectedTextSnapshot,
        lookupID: UUID,
        mouseLocation: CGPoint
    ) async {
        activeParagraphRect = nil
        overlayPreferredWidth = nil
        paragraphHighlightWindowController.hide()

        let languagePair = resolveParagraphLanguagePair(for: snapshot.text)
        let sourceLanguage = languagePair.translationSource
        let targetLanguage = languagePair.targetLanguage

        if settings.playSentencePronunciation {
            let languageCode = sourceLanguage?.languageCode?.identifier
            speechService.speak(
                snapshot.text,
                language: languageCode,
                provider: settings.sentenceTTSProvider,
                useAmericanAccent: settings.englishAccent.isAmerican
            )
        }

        if settings.copySentence {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(snapshot.text, forType: .string)
        }

        let isNativeTranslationEnabled = SentenceTranslationServiceSelection.isNativeTranslationEnabled(
            in: settings.sentenceTranslationSources
        )
        let enabledServices = SentenceTranslationServiceSelection.enabledThirdPartyServices(
            in: settings.sentenceTranslationSources
        )
        let languageOptions = paragraphLanguageOptions(for: languagePair)

        let initialContent = ParagraphOverlayContent(
            originalText: snapshot.text,
            translationState: .loading,
            showsNativeTranslation: isNativeTranslationEnabled,
            serviceResults: enabledServices.map { source in
                makeServiceTranslationResult(for: source)
            },
            bodyFontSize: 14,
            useFixedFontSize: true,
            languageOptions: languageOptions,
            sourceLanguageIdentifier: languagePair.knownSourceIdentifier,
            selectedTargetLanguageIdentifier: languagePair.targetIdentifier
        )
        updateOverlay(state: .paragraphResult(initialContent), anchor: mouseLocation)

        Task {
            await performThirdPartySentenceTranslations(
                text: snapshot.text,
                sourceLanguage: languagePair.sourceIdentifier,
                targetLanguage: languagePair.targetIdentifier,
                enabledServices: enabledServices,
                lookupID: lookupID,
                anchor: mouseLocation
            )
        }

        if isNativeTranslationEnabled {
            let translationState = await loadSentenceTranslationState(
                text: snapshot.text,
                languagePair: languagePair,
                sourceLanguage: sourceLanguage,
                targetLanguage: targetLanguage,
                translationBridge: translationBridge
            )

            applyParagraphTranslationState(
                translationState,
                lookupID: lookupID,
                anchor: mouseLocation
            )
        }
    }

    private func performManualParagraphRegionLookup(rect: CGRect, lookupID: UUID) async {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        let anchor = overlayAnchor
        let timing = settings.ocrTiming
        let preferredLanguages = settings.ocrPreferredLanguages

        guard let capture = await captureService.capture(rect: rect) else {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            let content = ParagraphOverlayContent(
                originalText: nil,
                translationState: .failed(L("Capture failed"))
            )
            updateOverlay(state: .paragraphResult(content), anchor: anchor)
            return
        }
        guard !Task.isCancelled, activeLookupID == lookupID else { return }

        if settings.debugShowOcrRegion {
            debugOverlayWindowController.show(at: capture.region.rect)
        }

        if usesImageSentenceTranslation {
            guard let imageData = pngData(from: capture.image) else {
                showInPlaceImageTranslation(
                    state: .failed(L("Image translation failed")),
                    rect: capture.region.rect
                )
                return
            }

            activeParagraphRect = capture.region.rect
            overlayPreferredWidth = max(320, capture.region.rect.width)
            let languagePair = await resolveManualImageTranslationLanguagePair(from: capture.image)

            await performImageSentenceTranslation(
                imageData: imageData,
                sourceRect: capture.region.rect,
                languagePair: languagePair,
                lookupID: lookupID
            )
            return
        }

        let vision: @MainActor () async -> Result<[RecognizedTextLine], Error> = { [self] in
            do {
                try await ocrService.waitForPreparation(preferredLanguages: preferredLanguages) {
                    guard activeLookupID == lookupID, !Task.isCancelled else { return }
                    if case .paragraphResult = overlayState { return }
                    updateOverlay(state: .ocrPreparing(isRegion: true), anchor: anchor)
                }
                try Task.checkCancellation()
                if activeLookupID == lookupID, overlayState == .ocrPreparing(isRegion: true) {
                    updateOverlay(state: .paragraphLoading, anchor: anchor)
                }
                return .success(try await ocrService.recognizeLines(in: capture.image, preferredLanguages: preferredLanguages))
            } catch {
                return .failure(error)
            }
        }
        let present: @MainActor (Result<[RecognizedTextLine], Error>, UUID, OCRPresentationCommit?) async -> Void = { [self] result, revision, commit in
            guard !Task.isCancelled, activeLookupID == revision else { return }
            switch result {
            case .success(let lines):
                await renderOCRRegion(lines, rect: capture.region.rect, lookupID: revision, anchor: anchor, commit: commit)
            case .failure(is CancellationError):
                return
            case .failure(let error):
                let content = ParagraphOverlayContent(originalText: nil, translationState: .failed(ocrFailureMessage(for: error)))
                updateOverlay(state: .paragraphResult(content), anchor: anchor)
            }
        }

        await presentDualOCR(
            lookupID: lookupID, timing: timing,
            text: { result in
                guard case .success(let lines) = result else { return nil }
                let text = OCRService.recognizedText(from: lines)
                return text.isEmpty ? nil : text
            },
            submission: DualOCR.Submission(timing: timing, vision: vision) {
                guard let lines = await self.localOCR.recognizeRegion(in: capture.image) else { return nil }
                return .success(lines)
            },
            present: present
        )
    }

    private func renderOCRRegion(
        _ lines: [RecognizedTextLine], rect: CGRect, lookupID: UUID, anchor: CGPoint,
        commit: OCRPresentationCommit?
    ) async {
        let text = OCRService.recognizedText(from: lines)
        guard !text.isEmpty else {
            let content = ParagraphOverlayContent(
                originalText: nil,
                translationState: .failed("No text detected in selected region"),
                isManualInputFallback: true
            )
            updateOverlay(state: .paragraphResult(content), anchor: anchor)
            return
        }

        activeParagraphRect = rect
        overlayPreferredWidth = max(320, rect.width)

        let bodyFontSize = estimatedDisplayFontSize(from: lines, in: rect)
        let languagePair = resolveParagraphLanguagePair(for: text)
        let sourceLanguage = languagePair.translationSource

        let finalize: @MainActor () async -> Void = { [self] in
            if let commit, !(await commit.accepted()) { return }
            guard !Task.isCancelled, activeLookupID == lookupID else { return }
            if settings.playSentencePronunciation {
                let languageCode = sourceLanguage?.languageCode?.identifier
                speechService.speak(
                    text,
                    language: languageCode,
                    provider: settings.sentenceTTSProvider,
                    useAmericanAccent: settings.englishAccent.isAmerican
                )
            }

            if settings.copySentence {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                pasteboard.setString(text, forType: .string)
            }
        }

        let isNativeTranslationEnabled = SentenceTranslationServiceSelection.isNativeTranslationEnabled(
            in: settings.sentenceTranslationSources
        )
        let enabledServices = SentenceTranslationServiceSelection.enabledThirdPartyServices(
            in: settings.sentenceTranslationSources
        )
        let languageOptions = paragraphLanguageOptions(for: languagePair)

        let initialContent = ParagraphOverlayContent(
            originalText: text,
            translationState: .loading,
            showsNativeTranslation: isNativeTranslationEnabled,
            serviceResults: enabledServices.map { source in
                makeServiceTranslationResult(for: source)
            },
            bodyFontSize: bodyFontSize,
            languageOptions: languageOptions,
            sourceLanguageIdentifier: languagePair.knownSourceIdentifier,
            selectedTargetLanguageIdentifier: languagePair.targetIdentifier
        )
        updateOverlay(state: .paragraphResult(initialContent), anchor: anchor)
        commit?.markPresented()

        async let finalEffects: Void = finalize()
        async let thirdParty: Void = performThirdPartySentenceTranslations(
            text: text,
            sourceLanguage: languagePair.sourceIdentifier,
            targetLanguage: languagePair.targetIdentifier,
            enabledServices: enabledServices,
            lookupID: lookupID,
            anchor: anchor
        )

        if isNativeTranslationEnabled {
            let translationState = await loadSentenceTranslationState(
                text: text,
                languagePair: languagePair,
                sourceLanguage: sourceLanguage,
                targetLanguage: languagePair.targetLanguage,
                translationBridge: translationBridge
            )

            applyParagraphTranslationState(
                translationState,
                lookupID: lookupID,
                anchor: anchor
            )
        }
        _ = await (finalEffects, thirdParty)
    }

    private func makeInitialOverlayContent(
        word: String,
        sources: [DictionarySource],
        youdaoRoutes: [YoudaoDictionaryRoute],
        googleLookup: GoogleDictionaryLookup?,
        primaryTranslationState: OverlayPrimaryTranslationState,
        sourceLanguageIdentifier: String?
    ) -> OverlayContent {
        return OverlayContent(
            word: word,
            phonetic: nil,
            primaryTranslationState: primaryTranslationState,
            usesCompactPrimaryTranslationStyle: !sources.isEmpty,
            dictionarySections: sources.flatMap { source in
                if source.type == .youdao {
                    return youdaoRoutes.map {
                        OverlayDictionarySection(sourceType: .youdao, state: .loading, youdaoRoute: $0)
                    }
                }
                if source.type == .google {
                    return [OverlayDictionarySection(sourceType: .google, state: .loading, googleLookup: googleLookup)]
                }
                return [OverlayDictionarySection(sourceType: source.type, state: .loading)]
            },
            sourceLanguageIdentifier: sourceLanguageIdentifier
        )
    }

    private func loadPrimaryTranslationState(
        word: String,
        languagePair: LookupLanguagePair,
        sourceLanguage: Locale.Language?,
        targetLanguage: Locale.Language,
        translationBridge: TranslationBridge
    ) async -> OverlayPrimaryTranslationState {
        if #available(macOS 15.0, *) {
            if !languagePair.isAutomaticSource {
                let status = await languageAvailabilityStatus(for: languagePair)
                guard status == .installed else {
                    return .failed(message(for: status))
                }
            }

            do {
                let translated = try await translationBridge.translate(
                    text: word,
                    source: sourceLanguage,
                    target: targetLanguage
                ).trimmingCharacters(in: .whitespacesAndNewlines)

                return translated.isEmpty ? .empty : .ready(translated, isFallback: false)
            } catch TranslationError.timeout {
                return .failed("Translation timeout. Please try again.")
            } catch {
                return .failed("Translation failed: \(error.localizedDescription)")
            }
        } else {
            return .failed("Translation requires macOS 15")
        }
    }

    private func applyPrimaryTranslationState(
        _ state: OverlayPrimaryTranslationState,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        var updatedContent: OverlayContent?
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            switch state {
            case .ready:
                content.primaryTranslationState = state
            case .loading:
                content.primaryTranslationState = .loading
            case .empty, .failed:
                content.primaryTranslationState = Self.primaryTranslationStateAfterPrimaryTranslationUpdate(
                    incomingState: state,
                    currentState: content.primaryTranslationState,
                    dictionarySections: content.dictionarySections
                )
            }
            updatedContent = content
        }

        if updatedContent != nil {
            if case .ready = state {
                lookupPerformanceContext(for: lookupID)?.mark(.translationFirstReady)
            }
        }
    }

    nonisolated static func primaryTranslationStateAfterPrimaryTranslationUpdate(
        incomingState: OverlayPrimaryTranslationState,
        currentState: OverlayPrimaryTranslationState,
        dictionarySections: [OverlayDictionarySection]
    ) -> OverlayPrimaryTranslationState {
        switch incomingState {
        case .ready, .loading:
            return incomingState
        case .empty, .failed:
            if case .ready(_, let isFallback) = currentState, isFallback {
                return currentState
            }
            return fallbackPrimaryTranslationState(from: dictionarySections) ?? incomingState
        }
    }

    private func applyParagraphTranslationState(
        _ state: ParagraphOverlayTranslationState,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        updateParagraphOverlayContent(for: lookupID, anchor: anchor) { content in
            content.translationState = state
            content.isRetranslating = false
        }
    }

    func translateParagraphOriginal(to targetIdentifier: String) {
        guard case .paragraphResult(let content) = overlayState,
              content.selectedTargetLanguageIdentifier != targetIdentifier,
              let sourceIdentifier = content.sourceLanguageIdentifier,
              let originalText = content.originalText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !originalText.isEmpty else {
            return
        }

        let languagePair = LookupLanguagePair.fixed(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: content.selectedTargetLanguageIdentifier ?? settings.targetLanguage
        ).directionalPair(targeting: targetIdentifier)

        translateCurrentParagraphOriginal(
            originalText: originalText,
            languagePair: languagePair,
            selectedTargetLanguageIdentifier: targetIdentifier
        )
    }

    func updateParagraphOriginalText(_ text: String) {
        if let activeOCRValidationID, activeOCRValidationID == activeLookupID {
            cancelActiveLookupWork()
        }
        updateParagraphOverlayContentIgnoringLookup(anchor: overlayAnchor) { content in
            content.originalText = text
            content.isManualInputFallback = true
        }
    }

    func submitParagraphOriginalText() {
        guard case .paragraphResult(let content) = overlayState,
              let originalText = content.originalText?.trimmingCharacters(in: .whitespacesAndNewlines),
              !originalText.isEmpty else {
            return
        }

        let languagePair: LookupLanguagePair
        if settings.sourceLanguage == LookupLanguagePair.automaticSourceIdentifier {
            languagePair = resolveParagraphLanguagePair(for: originalText)
        } else if let sourceIdentifier = content.sourceLanguageIdentifier,
                  let targetIdentifier = content.selectedTargetLanguageIdentifier {
            languagePair = LookupLanguagePair.fixed(
                sourceIdentifier: sourceIdentifier,
                targetIdentifier: targetIdentifier
            )
        } else {
            languagePair = resolveParagraphLanguagePair(for: originalText)
        }

        translateCurrentParagraphOriginal(
            originalText: originalText,
            languagePair: languagePair,
            selectedTargetLanguageIdentifier: languagePair.targetIdentifier
        )
    }

    private func translateCurrentParagraphOriginal(
        originalText: String,
        languagePair: LookupLanguagePair,
        selectedTargetLanguageIdentifier: String
    ) {
        let originalText = originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !originalText.isEmpty else { return }

        paragraphTranslationTask?.cancel()
        if let activeOCRValidationID, activeOCRValidationID == activeLookupID {
            cancelActiveLookupWork()
        }
        let lookupID = UUID()
        activeLookupID = lookupID
        let anchor = overlayAnchor
        let isNativeTranslationEnabled = SentenceTranslationServiceSelection.isNativeTranslationEnabled(
            in: settings.sentenceTranslationSources
        )
        let enabledServices = SentenceTranslationServiceSelection.enabledThirdPartyServices(
            in: settings.sentenceTranslationSources
        )

        updateParagraphOverlayContentIgnoringLookup(anchor: anchor) { content in
            // Keep existing translationState so the old translation text stays visible
            // during the direction switch, avoiding window resize jitter.
            content.isRetranslating = isNativeTranslationEnabled
            content.showsNativeTranslation = isNativeTranslationEnabled
            content.serviceResults = enabledServices.map { source in
                makeServiceTranslationResult(for: source)
            }
            content.originalText = originalText
            content.sourceLanguageIdentifier = languagePair.knownSourceIdentifier
            content.selectedTargetLanguageIdentifier = selectedTargetLanguageIdentifier
            content.languageOptions = paragraphLanguageOptions(for: languagePair)
        }

        paragraphTranslationTask = Task { [weak self] in
            guard let self else { return }

            async let thirdPartyTranslations: Void = self.performThirdPartySentenceTranslations(
                text: originalText,
                sourceLanguage: languagePair.sourceIdentifier,
                targetLanguage: languagePair.targetIdentifier,
                enabledServices: enabledServices,
                lookupID: lookupID,
                anchor: anchor
            )

            if isNativeTranslationEnabled {
                let translationState = await self.loadSentenceTranslationState(
                    text: originalText,
                    languagePair: languagePair,
                    sourceLanguage: languagePair.translationSource,
                    targetLanguage: languagePair.targetLanguage,
                    translationBridge: self.translationBridge
                )

                self.applyParagraphTranslationState(
                    translationState,
                    lookupID: lookupID,
                    anchor: anchor
                )
            }
            _ = await thirdPartyTranslations
        }
    }

    private func makeServiceTranslationResult(
        for source: SentenceTranslationSource,
        state: TranslationResultState = .loading
    ) -> ServiceTranslationResult {
        let modelName = source.type.isLLMProvider
            ? settings.llmProviderConfiguration(for: source.type).model
            : nil
        return ServiceTranslationResult(
            sourceType: source.type,
            modelName: modelName,
            state: state
        )
    }

    private func performThirdPartySentenceTranslations(
        text: String,
        sourceLanguage: String,
        targetLanguage: String,
        enabledServices: [SentenceTranslationSource],
        lookupID: UUID,
        anchor: CGPoint
    ) async {
        guard !enabledServices.isEmpty else { return }
        let pair = LookupLanguagePair.fixed(sourceIdentifier: sourceLanguage, targetIdentifier: targetLanguage)
        if pair.isSameLanguage {
            for service in enabledServices {
                updateSentenceServiceTranslationResult(
                    sourceType: service.type, state: .ready(text), duration: 0,
                    lookupID: lookupID, anchor: anchor
                )
            }
            return
        }
        let googleSource = settings.sourceLanguage == LookupLanguagePair.automaticSourceIdentifier
            ? LookupLanguagePair.automaticSourceIdentifier : sourceLanguage

        await withTaskGroup(of: (SentenceTranslationSource.SourceType, TranslationResultState, TimeInterval).self) { group in
            for service in enabledServices {
                let llmConfiguration = service.type.isLLMProvider
                    ? settings.llmProviderConfiguration(for: service.type)
                    : nil
                group.addTask {
                    let start = Date()
                    do {
                        let result: String?
                        if service.type.isLLMProvider {
                            result = try await self.sentenceTranslationService.translateStreaming(
                                text: text,
                                provider: service.type,
                                sourceLanguage: sourceLanguage,
                                targetLanguage: targetLanguage,
                                llmConfiguration: llmConfiguration,
                                onPartialResult: { partialText in
                                    guard !partialText.isEmpty else { return }
                                    await self.updateSentenceServiceTranslationResult(
                                        sourceType: service.type,
                                        state: .ready(partialText),
                                        duration: nil,
                                        lookupID: lookupID,
                                        anchor: anchor
                                    )
                                }
                            )
                        } else {
                            result = try await self.sentenceTranslationService.translate(
                                text: text,
                                provider: service.type,
                                sourceLanguage: googleSource,
                                targetLanguage: targetLanguage,
                                llmConfiguration: llmConfiguration
                            )
                        }

                        if let translation = result, !translation.isEmpty {
                            return (service.type, .ready(translation), Date().timeIntervalSince(start))
                        } else {
                            return (
                                service.type,
                                .failed(String(localized: "No translation result")),
                                Date().timeIntervalSince(start)
                            )
                        }
                    } catch {
                        let message = "\(String(localized: "Translation failed")): \(error.localizedDescription)"
                        return (service.type, .failed(message), Date().timeIntervalSince(start))
                    }
                }
            }

            for await (sourceType, state, duration) in group {
                guard !Task.isCancelled, self.activeLookupID == lookupID else { return }

                self.updateSentenceServiceTranslationResult(
                    sourceType: sourceType,
                    state: state,
                    duration: duration,
                    lookupID: lookupID,
                    anchor: anchor
                )
            }
        }
    }

    private func updateSentenceServiceTranslationResult(
        sourceType: SentenceTranslationSource.SourceType,
        state: TranslationResultState,
        duration: TimeInterval?,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }

        updateParagraphOverlayContent(for: lookupID, anchor: anchor) { content in
            if let index = content.serviceResults.firstIndex(where: { $0.sourceType == sourceType }) {
                content.serviceResults[index].state = state
                if let duration {
                    content.serviceResults[index].duration = duration
                }
            }
        }
    }

    private var usesImageSentenceTranslation: Bool {
        settings.sentenceTranslationPresentationMode == .imageTranslation
    }

    private func performImageSentenceTranslation(
        imageData: Data,
        sourceRect: CGRect,
        languagePair: LookupLanguagePair,
        lookupID: UUID
    ) async {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        let source = settings.imageTranslationSource
        let configuration = settings.imageTranslationProviderConfiguration(for: source.provider)
        let initialState: InPlaceImageTranslationState = source.isEnabled
            ? .loading
            : .failed(L("Enable an image translation service in Settings > Service > Sentence"))
        showInPlaceImageTranslation(state: initialState, rect: sourceRect)

        guard source.isEnabled else { return }
        if languagePair.isSameLanguage {
            applyInPlaceImageTranslationState(.ready(imageData), lookupID: lookupID)
            return
        }

        do {
            let result = try await imageTranslationService.translate(
                imageData: imageData,
                provider: source.provider,
                sourceLanguage: settings.sourceLanguage == LookupLanguagePair.automaticSourceIdentifier
                    ? LookupLanguagePair.automaticSourceIdentifier : languagePair.sourceIdentifier,
                targetLanguage: languagePair.targetIdentifier,
                configuration: configuration
            )
            guard !Task.isCancelled, activeLookupID == lookupID else { return }

            guard let pasteImageBase64 = result.pasteImageBase64,
                  let translatedImageData = Self.imageData(fromBase64: pasteImageBase64) else {
                throw SentenceTranslationError.invalidResponse
            }

            applyInPlaceImageTranslationState(
                .ready(translatedImageData),
                lookupID: lookupID
            )
        } catch {
            guard !Task.isCancelled, activeLookupID == lookupID else { return }

            let message = "\(String(localized: "Image translation failed")): \(error.localizedDescription)"
            applyInPlaceImageTranslationState(
                .failed(message),
                lookupID: lookupID
            )
        }
    }

    private static func imageData(fromBase64 value: String) -> Data? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let base64Payload: String
        if let commaIndex = trimmed.firstIndex(of: ",") {
            base64Payload = String(trimmed[trimmed.index(after: commaIndex)...])
        } else {
            base64Payload = trimmed
        }

        return Data(base64Encoded: base64Payload, options: .ignoreUnknownCharacters)
    }

    private func resolveManualImageTranslationLanguagePair(from image: CGImage) async -> LookupLanguagePair {
        let configuredPair = configuredLanguagePair()
        let preferredLanguages = settings.ocrPreferredLanguages
        guard configuredPair.isAutomaticSource || (
            settings.bidirectionalTranslationEnabled
                && LookupLanguagePairResolver.supportsBidirectionalDetection(for: configuredPair)
        ), ocrService.isPrepared(preferredLanguages: preferredLanguages) else {
            return configuredPair
        }

        do {
            let lines = try await ocrService.recognizeLines(
                in: image,
                preferredLanguages: preferredLanguages
            )
            let recognizedText = OCRService.recognizedText(from: lines)
            return ImageSentenceTranslationLanguagePairResolver.resolveManualRegionPair(
                recognizedText: recognizedText,
                configuredPair: configuredPair,
                bidirectionalEnabled: settings.bidirectionalTranslationEnabled
            )
        } catch {
            return configuredPair
        }
    }

    private func loadSentenceTranslationState(
        text: String,
        languagePair: LookupLanguagePair,
        sourceLanguage: Locale.Language?,
        targetLanguage: Locale.Language,
        translationBridge: TranslationBridge
    ) async -> ParagraphOverlayTranslationState {
        let sourceText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sourceText.isEmpty else {
            return .failed("No text selected")
        }

        if languagePair.isSameLanguage {
            return .ready(sourceText)
        }

        if #available(macOS 15.0, *) {
            if !languagePair.isAutomaticSource {
                let status = await languageAvailabilityStatus(for: languagePair)
                guard status == .installed else {
                    return .failed(message(for: status))
                }
            }

            do {
                let translatedText = try await translationBridge.translate(
                    text: sourceText,
                    source: sourceLanguage,
                    target: targetLanguage
                ).trimmingCharacters(in: .whitespacesAndNewlines)

                return translatedText.isEmpty ? .failed("No translation result") : .ready(translatedText)
            } catch TranslationError.timeout {
                return .failed("Translation timeout. Please try again.")
            } catch {
                return .failed("Translation failed: \(error.localizedDescription)")
            }
        } else {
            return .failed("Translation requires macOS 15")
        }
    }

    private func applySystemDictionaryResults(
        _ matches: [SystemDictionaryMatch],
        lookupID: UUID,
        anchor: CGPoint
    ) {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            content.replaceSystemDictionaryResults(matches)
        }
        if !matches.isEmpty {
            lookupPerformanceContext(for: lookupID)?.mark(.dictionaryFirstReady)
        }
    }

    private func applyYoudaoDictionaryResult(
        _ entry: DictionaryEntry?,
        route: YoudaoDictionaryRoute,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            guard let index = content.dictionarySections.firstIndex(where: { $0.youdaoRoute == route }) else { return }
            if let entry {
                content.dictionarySections[index].state = .ready(entry)
            } else {
                content.dictionarySections.remove(at: index)
            }
        }
        if entry != nil {
            lookupPerformanceContext(for: lookupID)?.mark(.dictionaryFirstReady)
        }
    }

    private func applyGoogleDictionaryResult(
        _ result: Result<GoogleDictionaryResult?, Error>,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            guard let index = content.dictionarySections.firstIndex(where: { $0.sourceType == .google }) else { return }
            switch result {
            case .success(let match):
                content.dictionarySections[index].googleDetectedSource = match?.detectedSource
                content.dictionarySections[index].googlePlainTranslation = match?.plainTranslation
                content.dictionarySections[index].state = match.map { .ready($0.entry) } ?? .empty
                if match != nil {
                    lookupPerformanceContext(for: lookupID)?.mark(.dictionaryFirstReady)
                }
            case .failure(let error):
                content.dictionarySections[index].state = .failed(error.localizedDescription)
            }
        }
    }

    private func applyFreeDictionaryResult(
        _ entry: DictionaryEntry?,
        lookupID: UUID,
        anchor: CGPoint
    ) {
        guard !Task.isCancelled, activeLookupID == lookupID else { return }
        updateOverlayContent(for: lookupID, anchor: anchor) { content in
            guard let index = content.dictionarySections.firstIndex(where: { $0.sourceType == .freeDictionaryAPI }) else { return }
            content.dictionarySections[index].state = entry.map { .ready($0) } ?? .empty
        }
        if entry != nil {
            lookupPerformanceContext(for: lookupID)?.mark(.dictionaryFirstReady)
        }
    }

    nonisolated static func learningDefinitionText(from content: OverlayContent) -> String? {
        var lines: [String] = []

        if case .ready(let translation, _) = content.primaryTranslationState {
            appendUniqueLine(translation, to: &lines)
        }

        for section in content.dictionarySections {
            if let translation = section.googlePlainTranslation {
                appendUniqueLine(translation, to: &lines)
            }
        }

        for entry in content.dictionaryEntries {
            for definition in entry.definitions.prefix(3) {
                let meaning = definition.translation ?? definition.meaning
                var line = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
                let partOfSpeech = definition.partOfSpeech.trimmingCharacters(in: .whitespacesAndNewlines)
                if !partOfSpeech.isEmpty, !line.isEmpty {
                    line = "\(partOfSpeech). \(line)"
                }
                appendUniqueLine(line, to: &lines)
            }
        }

        let text = lines.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    nonisolated private static func appendUniqueLine(_ line: String, to lines: inout [String]) {
        let normalized = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !lines.contains(normalized) else { return }
        lines.append(normalized)
    }

    private func updateOverlayContent(
        for lookupID: UUID,
        anchor: CGPoint,
        mutate: (inout OverlayContent) -> Void
    ) {
        guard activeLookupID == lookupID,
              case .result(var content) = overlayState else {
            return
        }

        let previousContent = content
        mutate(&content)
        guard content != previousContent else { return }
        updateOverlay(state: .result(content), anchor: anchor)
    }

    nonisolated private static func fallbackPrimaryTranslationState(
        from dictionarySections: [OverlayDictionarySection]
    ) -> OverlayPrimaryTranslationState? {
        for section in dictionarySections where section.sourceType == .system {
            guard case .ready(let entry) = section.state,
                  let primaryTranslation = entry.definitions.first?.translation else {
                continue
            }

            let fallback = primaryTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fallback.isEmpty else { continue }
            return .ready(fallback, isFallback: true)
        }

        return nil
    }

    private func updateParagraphOverlayContent(
        for lookupID: UUID,
        anchor: CGPoint,
        mutate: (inout ParagraphOverlayContent) -> Void
    ) {
        guard activeLookupID == lookupID,
              case .paragraphResult(var content) = overlayState else {
            return
        }

        let previousContent = content
        mutate(&content)
        guard content != previousContent else { return }
        updateOverlay(state: .paragraphResult(content), anchor: anchor)
    }

    private func updateParagraphOverlayContentIgnoringLookup(
        anchor: CGPoint,
        mutate: (inout ParagraphOverlayContent) -> Void
    ) {
        guard case .paragraphResult(var content) = overlayState else {
            return
        }

        let previousContent = content
        mutate(&content)
        guard content != previousContent else { return }
        updateOverlay(state: .paragraphResult(content), anchor: anchor)
    }

    func updateOverlay(state: OverlayState, anchor: CGPoint? = nil) {
        guard isHotkeyActive
                || isParagraphOverlayPresented
                || isParagraphOverlayPinned
                || isTapKeptOverlayPresented else { return }

        // Selected-text results may finish after displays move. Keep the current panel anchor.
        if let anchor, activeLookupMode != .selectedTextSentence {
            setOverlayAnchor(anchor)
        }

        let wasWindowVisible = overlayWindowController.isVisible

        switch state {
        case .idle:
            break
        case .paragraphLoading, .paragraphResult, .ocrPreparing(isRegion: true):
            publishOverlayStateIfNeeded(state, wasWindowVisible: wasWindowVisible)
            if overlayWindowController.isVisible {
                refreshParagraphOverlayLayoutImmediately()
            } else {
                showOverlayWindowForActiveLookup(
                    makeKey: isParagraphOverlayPresented && activeLookupMode != .selectedTextSentence
                )
            }
            overlayWindowController.setInteractive(
                true,
                requestsKeyboardFocus: activeLookupMode != .selectedTextSentence
            )
        case .result:
            publishOverlayStateIfNeeded(state, wasWindowVisible: wasWindowVisible)
            if overlayWindowController.isVisible {
                scheduleOverlayLayoutRefresh()
            } else {
                showOverlayWindowForActiveLookup(
                    makeKey: isParagraphOverlayPresented && activeLookupMode != .selectedTextSentence
                )
            }
            overlayWindowController.setInteractive(true)
        default:
            publishOverlayStateIfNeeded(state, wasWindowVisible: wasWindowVisible)
            if overlayWindowController.isVisible {
                scheduleOverlayLayoutRefresh()
            } else {
                showOverlayWindowForActiveLookup(
                    makeKey: isParagraphOverlayPresented && activeLookupMode != .selectedTextSentence
                )
            }
            if activeLookupMode == .ocrSentence {
                overlayWindowController.setInteractive(true)
            }
        }

        syncOverlayDismissalMonitoring()
    }

    private func publishOverlayStateIfNeeded(
        _ state: OverlayState,
        wasWindowVisible: Bool
    ) {
        let decision = OverlayStatePublicationDecision.make(
            isStateChanged: overlayState != state,
            wasWindowVisible: wasWindowVisible
        )
        if decision.shouldUpdateState {
            overlayState = state
        }

        guard let trace = activeLookupTrace else { return }
        lookupPerformanceReporter.mark(.overlayStatePublished, trace: trace)
        if decision.shouldEndFirstPresentation {
            lookupPerformanceReporter.endFirstPresentation(
                .overlayStatePublished,
                trace: trace,
                outcome: .succeeded
            )
        }
    }

    private func showOverlayWindowForActiveLookup(makeKey: Bool) {
        let trace = activeLookupTrace
        overlayWindowController.show(
            at: overlayAnchor,
            makeKey: makeKey,
            onOrderedFront: { [lookupPerformanceReporter] in
                guard let trace else { return }
                lookupPerformanceReporter.mark(.panelPresentation, trace: trace)
            }
        )
    }

    private func sendNotification(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func bindSettings() {
        settings.$hotkey.combineLatest(settings.$regionHotkey)
            .sink { [weak self] lookup, region in
                self?.hotkeyManager.start(lookup: lookup, region: region)
            }
            .store(in: &cancellables)

        settings.$launchAtLogin
            .sink { value in
                LoginItemManager.setEnabled(value)
            }
            .store(in: &cancellables)

        settings.$debugShowOcrRegion
            .sink { [weak self] isEnabled in
                if !isEnabled {
                    self?.debugOverlayWindowController.hide()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            settings.$sourceLanguage,
            settings.$targetLanguage,
            settings.$bidirectionalTranslationEnabled
        )
        .sink { [weak self] _, _, _ in
            self?.handleTranslationSettingsChanged()
        }
        .store(in: &cancellables)

        settings.$ocrPreferredLanguages
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                self?.dismissOverlay()
                Task { @MainActor in self?.prepareOCR() }
            }
            .store(in: &cancellables)

        permissions.$status
            .sink { [weak self] status in
                guard let self else { return }
                if status.accessibility {
                    self.restartHotkey()
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.restartHotkey()
                self?.permissions.refreshStatus()
                self?.refreshLanguageAvailabilityAfterActivation()
            }
            .store(in: &cancellables)

        let workspaceNotifications = NSWorkspace.shared.notificationCenter

        workspaceNotifications.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .sink { [weak self] notification in
                self?.handleApplicationActivation(notification)
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                self?.handleActiveSpaceChange()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                self?.prepareForSystemSleep()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.screensDidSleepNotification)
            .sink { [weak self] _ in
                self?.prepareForSystemSleep()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                self?.scheduleSystemWakeRecovery()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.screensDidWakeNotification)
            .sink { [weak self] _ in
                self?.scheduleSystemWakeRecovery()
            }
            .store(in: &cancellables)

        workspaceNotifications.publisher(for: NSWorkspace.sessionDidBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.scheduleSystemWakeRecovery()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in
                self?.handleScreenConfigurationChange()
            }
            .store(in: &cancellables)
    }

    private func handleActiveSpaceChange() {
        captureService.invalidateCache()

        guard isHotkeyActive || isParagraphOverlayPresented || isTapKeptOverlayPresented else {
            return
        }

        // Reassert the all-Spaces panel after Mission Control changes the
        // active Space. The next OCR result will then be ordered in the new
        // Space instead of being treated as already visible elsewhere.
        overlayWindowController.reassertForActiveSpace()
    }

    private func handleApplicationActivation(_ notification: Notification) {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication else {
            return
        }

        let shouldDismiss = PersistentOverlayApplicationActivationPolicy.shouldDismiss(
            isPersistentOverlayPresented: isSentenceTranslationPresented && isParagraphOverlayPinned,
            sourceApplicationProcessIdentifier: persistentOverlaySourceApplicationProcessIdentifier,
            activatedApplicationProcessIdentifier: application.processIdentifier,
            ownApplicationProcessIdentifier: ProcessInfo.processInfo.processIdentifier
        )
        guard shouldDismiss else { return }
        dismissOverlay()
    }

    private func prepareForSystemSleep() {
        wakeRecoveryTask?.cancel()
        wakeRecoveryTask = nil
        ocrService.suspendPreparationForSleep()
        captureService.invalidateCache()
        isHotkeyActive = false
        hotkeyManager.resetState()
        cancelActiveLookupWork()
        hideOverlay()
        debugOverlayWindowController.hide()
        paragraphHighlightWindowController.hide()
    }

    private func scheduleSystemWakeRecovery() {
        guard wakeRecoveryTask == nil else { return }
        wakeRecoveryTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(800))
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.wakeRecoveryTask = nil
            self.recoverAfterSystemWake()
        }
    }

    private func recoverAfterSystemWake() {
        isHotkeyActive = false
        hotkeyManager.resetState()
        cancelActiveLookupWork()
        hideOverlay()
        captureService.invalidateCache()
        restartHotkey()
        permissions.refreshStatus()
        ocrService.resumePreparationAfterWake(
            preferredLanguages: settings.ocrPreferredLanguages, eagerly: shouldPrepareVisionEagerly
        )
        Task { await localOCR.prepare() }
    }

    private func handleScreenConfigurationChange() {
        SelectedTextScreenConfiguration.invalidate()
        captureService.invalidateCache()
        cancelPendingOverlayLayoutRefresh()
        debugOverlayWindowController.hide()
        paragraphHighlightWindowController.hide()

        if activeLookupMode == .selectedTextSentence,
           case .paragraphResult = overlayState {
            let anchor = NSEvent.mouseLocation
            setOverlayAnchor(anchor)
            if overlayWindowController.isVisible {
                overlayWindowController.move(to: anchor)
                overlayWindowController.refreshLayoutIfNeeded(at: anchor)
            }
            return
        }

        let shouldRestartSelectionProbe = isTapKeptOverlayPresented
            && activeSelectedTextProbeRequest?.frontmostApplicationProcessIdentifier != nil
            && activeSelectedTextProbeRequest?.frontmostApplicationProcessIdentifier
                == NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard isHotkeyActive || isSentenceTranslationPresented || isTapKeptOverlayPresented else { return }
        cancelActiveLookupWork()
        hideOverlay()
        if shouldRestartSelectionProbe {
            handleHotkeyTrigger(at: NSEvent.mouseLocation)
        }
    }

    private func restartHotkey() {
        guard !isHotkeyActive else { return }
        hotkeyManager.start(
            lookup: settings.hotkey,
            region: settings.regionHotkey
        )
    }

    private func handleTranslationSettingsChanged() {
        cancelActiveLookupWork()
        languageAvailabilityRevision += 1
        lastAvailabilityKey = nil
        cachedLanguageStatuses.removeAll()

        if overlayState != .idle {
            hideOverlay()
        }

        Task {
            await checkLanguageAvailability()
        }
    }

    func refreshLanguageAvailabilityAfterActivation() {
        languageAvailabilityRevision += 1
        cachedLanguageStatuses.removeAll()
        lastAvailabilityKey = nil
        languageAvailabilityRefreshTask?.cancel()
        guard #available(macOS 15.0, *), let manager = languagePackManager else { return }
        var pairs = manager.checkedLanguagePairs
        for pair in requiredLanguagePairsForCurrentSettings() {
            pairs[pair.key] = pair
        }
        manager.invalidateStatuses()
        languageAvailabilityRefreshTask = Task { [weak self] in
            await manager.refreshDownloadStatuses(for: manager.downloadLanguageIdentifiers)
            for pair in pairs.values {
                guard let self, !Task.isCancelled else { return }
                _ = await self.refreshLanguageAvailabilityStatus(for: pair)
            }
        }
    }

    private func checkLanguageAvailability(notifyUser: Bool = true) async {
        guard #available(macOS 15.0, *) else { return }
        let pairs = requiredLanguagePairsForCurrentSettings()
        let statusesByKey = await refreshedLanguageAvailabilityStatuses(
            for: pairs,
            retrySupportedStatuses: true
        )

        let key = pairs
            .map { pair in
                let status = statusesByKey[pair.key] ?? .unsupported
                return "\(pair.key)=\(status.rawValue)"
            }
            .joined(separator: "|")

        guard key != lastAvailabilityKey else { return }
        lastAvailabilityKey = key

        guard notifyUser else { return }

        guard let firstUnavailable = pairs.lazy.compactMap({ pair in
            let status = statusesByKey[pair.key] ?? .unsupported
            return status == .installed ? nil : status
        }).first else {
            return
        }

        sendNotification(
            title: L("STra"),
            body: message(for: firstUnavailable)
        )
    }

    private func configuredLanguagePair() -> LookupLanguagePair {
        LookupLanguagePair.fixed(
            sourceIdentifier: settings.sourceLanguage,
            targetIdentifier: settings.targetLanguage
        )
    }

    private func resolveLookupLanguagePair(for observedText: String, detectedLanguage: String? = nil) -> LookupLanguagePair {
        LookupLanguagePairResolver.resolve(
            configuredPair: configuredLanguagePair(),
            observedText: observedText,
            bidirectionalEnabled: settings.bidirectionalTranslationEnabled,
            detectedLanguage: detectedLanguage
        )
    }

    private func shouldPerformLookup(for observedText: String) -> Bool {
        LookupLanguagePairResolver.shouldLookup(
            configuredPair: configuredLanguagePair(),
            observedText: observedText,
            bidirectionalEnabled: settings.bidirectionalTranslationEnabled
        )
    }

    private func resolveParagraphLanguagePair(for text: String) -> LookupLanguagePair {
        resolveLookupLanguagePair(for: text)
    }

    private func paragraphLanguageOptions(for pair: LookupLanguagePair) -> [ParagraphTranslationLanguageOption] {
        guard settings.bidirectionalTranslationEnabled,
              LookupLanguagePairResolver.supportsBidirectionalDetection(for: configuredLanguagePair()) else {
            return []
        }

        return [settings.sourceLanguage, settings.targetLanguage].map { identifier in
            ParagraphTranslationLanguageOption(
                identifier: identifier,
                displayName: displayName(forLanguageIdentifier: identifier)
            )
        }
    }

    private func displayName(forLanguageIdentifier identifier: String) -> String {
        AppLanguage(rawValue: identifier)?.displayName
            ?? Locale.current.localizedString(forIdentifier: identifier)
            ?? identifier
    }

    private func dictionarySources(
        includesSystem: Bool,
        includesYoudao: Bool,
        includesGoogle: Bool,
        includesFreeDictionary: Bool
    ) -> [DictionarySource] {
        settings.dictionarySources.filter { source in
            guard source.isEnabled else { return false }
            switch source.type {
            case .system: return includesSystem
            case .youdao: return includesYoudao
            case .google: return includesGoogle
            case .freeDictionaryAPI: return includesFreeDictionary
            }
        }
    }

    func requiredLanguagePairsForCurrentSettings() -> [LookupLanguagePair] {
        let pair = configuredLanguagePair()
        guard !pair.isAutomaticSource else { return [] }
        var pairs = [pair]

        if settings.bidirectionalTranslationEnabled,
           LookupLanguagePairResolver.supportsBidirectionalDetection(for: pair) {
            pairs.append(pair.reversed())
        }

        var seenKeys = Set<String>()
        return pairs.filter { pair in
            seenKeys.insert(pair.key).inserted
        }
    }

    private func languageAvailabilityStatus(
        for pair: LookupLanguagePair,
        useCache: Bool = true
    ) async -> CachedLanguageAvailabilityStatus {
        if pair.isSameLanguage {
            cachedLanguageStatuses[pair.key] = .installed
            return .installed
        }

        if useCache, cachedLanguageStatuses[pair.key] == .installed {
            return .installed
        }

        if #available(macOS 15.0, *) {
            return await refreshLanguageAvailabilityStatus(for: pair)
        } else {
            return .unsupported
        }
    }

    @available(macOS 15.0, *)
    func refreshLanguageAvailabilityStatus(
        from sourceIdentifier: String,
        to targetIdentifier: String,
        showLoading: Bool = false
    ) async -> LanguageAvailability.Status {
        let pair = LookupLanguagePair.fixed(
            sourceIdentifier: sourceIdentifier,
            targetIdentifier: targetIdentifier
        )
        let status = await refreshLanguageAvailabilityStatus(
            for: pair,
            showLoading: showLoading
        )
        return status.translationStatus
    }

    @available(macOS 15.0, *)
    func refreshLanguageAvailabilityStatusForCurrentSettings(
        retryTransientStatus: Bool = false
    ) async -> LanguageAvailability.Status {
        let pairs = requiredLanguagePairsForCurrentSettings()
        var statusesByKey = await refreshedLanguageAvailabilityStatuses(
            for: pairs,
            retrySupportedStatuses: false
        )

        func firstUnavailableStatus() -> CachedLanguageAvailabilityStatus {
            pairs.lazy
                .map { statusesByKey[$0.key] ?? .unsupported }
                .first { $0 != .installed }
                ?? .installed
        }

        var status = firstUnavailableStatus()

        guard retryTransientStatus, status != .installed else {
            return status.translationStatus
        }

        for delay in startupLanguageAvailabilityRetryDelays {
            try? await Task.sleep(nanoseconds: delay)
            statusesByKey = await refreshedLanguageAvailabilityStatuses(
                for: pairs,
                retrySupportedStatuses: false
            )
            status = firstUnavailableStatus()
            if status == .installed {
                break
            }
        }

        return status.translationStatus
    }

    @available(macOS 15.0, *)
    private func refreshedLanguageAvailabilityStatuses(
        for pairs: [LookupLanguagePair],
        retrySupportedStatuses: Bool
    ) async -> [String: CachedLanguageAvailabilityStatus] {
        var statusesByKey: [String: CachedLanguageAvailabilityStatus] = [:]

        for pair in pairs {
            statusesByKey[pair.key] = await refreshLanguageAvailabilityStatus(for: pair)
        }

        guard retrySupportedStatuses else {
            return statusesByKey
        }

        let supportedPairs = pairs.filter { statusesByKey[$0.key] == .supported }
        guard !supportedPairs.isEmpty else {
            return statusesByKey
        }

        try? await Task.sleep(nanoseconds: 1_000_000_000)

        for pair in supportedPairs {
            statusesByKey[pair.key] = await refreshLanguageAvailabilityStatus(for: pair)
        }

        return statusesByKey
    }

    @available(macOS 15.0, *)
    private func refreshLanguageAvailabilityStatus(
        for pair: LookupLanguagePair,
        showLoading: Bool = false
    ) async -> CachedLanguageAvailabilityStatus {
        let revision = languageAvailabilityRevision
        if pair.isSameLanguage {
            cachedLanguageStatuses[pair.key] = .installed
            return .installed
        }

        let status: CachedLanguageAvailabilityStatus
        if let manager = languagePackManager {
            let systemStatus: LanguageAvailability.Status
            if showLoading {
                systemStatus = await manager.checkLanguagePair(
                    from: pair.sourceIdentifier,
                    to: pair.targetIdentifier
                )
            } else {
                systemStatus = await manager.checkLanguagePairQuiet(
                    from: pair.sourceIdentifier,
                    to: pair.targetIdentifier
                )
            }
            status = CachedLanguageAvailabilityStatus(systemStatus)
        } else {
            let availability = LanguageAvailability()
            let systemStatus = await availability.status(from: pair.sourceLanguage, to: pair.targetLanguage)
            status = CachedLanguageAvailabilityStatus(systemStatus)
        }

        guard !Task.isCancelled else { return status }
        guard revision == languageAvailabilityRevision else {
            return await refreshLanguageAvailabilityStatus(for: pair, showLoading: showLoading)
        }
        cachedLanguageStatuses[pair.key] = status
        return status
    }

    @available(macOS 15.0, *)
    private func syncCachedLanguageStatuses(_ statuses: [String: LanguageAvailability.Status]) {
        for (key, status) in statuses {
            cachedLanguageStatuses[key] = CachedLanguageAvailabilityStatus(status)
        }
    }

    private func message(for status: CachedLanguageAvailabilityStatus) -> String {
        switch status {
        case .installed:
            return ""
        case .supported:
            return L("Language pack required. Please download in System Settings > General > Language & Region > Translation.")
        case .unsupported:
            return L("Translation not supported for this language pair.")
        }
    }

    private func normalizedCursorPoint(_ mouseLocation: CGPoint, in rect: CGRect) -> CGPoint {
        let x = (mouseLocation.x - rect.minX) / rect.width
        let y = (mouseLocation.y - rect.minY) / rect.height
        return CGPoint(x: x, y: y)
    }

    private func pngData(from image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    private func showInPlaceImageTranslation(
        state: InPlaceImageTranslationState,
        rect: CGRect
    ) {
        let content = InPlaceImageTranslationContent(
            state: state,
            sourceRect: rect
        )
        paragraphHighlightWindowController.hide()
        overlayWindowController.hideWindowOnly()
        activeInPlaceImageTranslationContent = content
        inPlaceImageTranslationWindowController.show(content: content)
        syncOverlayDismissalMonitoring()
    }

    private func applyInPlaceImageTranslationState(
        _ state: InPlaceImageTranslationState,
        lookupID: UUID
    ) {
        guard activeLookupID == lookupID,
              var content = activeInPlaceImageTranslationContent else {
            return
        }

        content.state = state
        activeInPlaceImageTranslationContent = content
        inPlaceImageTranslationWindowController.show(content: content)
        syncOverlayDismissalMonitoring()
    }

    private func hideInPlaceImageTranslation() {
        activeInPlaceImageTranslationContent = nil
        inPlaceImageTranslationWindowController.hide()
    }

    private func estimatedDisplayFontSize(from lines: [RecognizedTextLine], in captureRect: CGRect) -> CGFloat {
        guard !lines.isEmpty else { return 14 }
        let averageHeight = lines.map(\.boundingBox.height).reduce(0, +) / CGFloat(lines.count)
        return max(11, averageHeight * captureRect.height * 0.75)
    }

    private func selectWord(from words: [RecognizedWord], normalizedPoint: CGPoint) -> RecognizedWord? {
        OCRService.selectWord(from: words, normalizedPoint: normalizedPoint)
    }

    private func lookupPerformanceContext(for lookupID: UUID) -> LookupPerformanceContext? {
        guard let trace = activeLookupTrace, trace.lookupID == lookupID else { return nil }
        return LookupPerformanceContext(reporter: lookupPerformanceReporter, trace: trace)
    }

    private func cancelActiveLookupWork(
        outcome: LookupPerformanceOutcome = .cancelled
    ) {
        if let trace = activeLookupTrace {
            lookupPerformanceReporter.finishLookup(trace, outcome: outcome)
            activeLookupTrace = nil
        }
        lookupTask?.cancel()
        lookupTask = nil
        activeLookupID = nil
        activeSelectedTextProbeRequest = nil
        speechService.stopSpeaking()
        translationBridge.cancelAllPendingRequests()
        cancelPendingOverlayLayoutRefresh()
    }

    private func hideOverlay() {
        activeLookupMode = .word
        isParagraphOverlayPinned = false
        isParagraphRegionInteractionActive = false
        isPersistentSentencePresentationPending = false
        persistentOverlaySourceApplicationProcessIdentifier = nil
        isTapKeptOverlayPresented = false
        stopOverlayEscapeMonitoring()
        cancelPendingOverlayLayoutRefresh()
        speechService.stopSpeaking()
        cachedLanguageStatuses.removeAll(keepingCapacity: false)
        hideInPlaceImageTranslation()
        if overlayState != .idle {
            overlayState = .idle
        }
        activeParagraphRect = nil
        overlayPreferredWidth = nil
        paragraphHighlightWindowController.hide()
        overlayWindowController.setInteractive(false)
        overlayWindowController.hide()
    }

    @available(macOS 15.0, *)
    private func ensureTranslationService() {
        guard !translationServiceInitialized else { return }
        translationServiceInitialized = true
        createTranslationServiceWindowIfNeeded()
        warmupTranslationService()
    }

    @available(macOS 15.0, *)
    private func createTranslationServiceWindowIfNeeded() {
        guard TranslationServiceWindowHolder.shared.window == nil else { return }

        let translationView = TranslationBridgeView(bridge: translationBridge)
        let hostingView = NSHostingView(rootView: translationView)
        hostingView.frame = NSRect(x: 0, y: 0, width: 1, height: 1)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.isOpaque = false
        window.backgroundColor = .clear
        window.setIsVisible(false)
        CaptureExclusionRegistry.shared.register(window)

        TranslationServiceWindowHolder.shared.window = window
    }

    @available(macOS 15.0, *)
    private func warmupTranslationService() {
        guard settings.sourceLanguage != LookupLanguagePair.automaticSourceIdentifier else { return }
        Task { @MainActor in
            let sourceLanguage = Locale.Language(identifier: settings.sourceLanguage)
            let targetLanguage = Locale.Language(identifier: settings.targetLanguage)

            _ = try? await translationBridge.translate(
                text: "hello",
                source: sourceLanguage,
                target: targetLanguage,
                timeout: 10.0
            )
        }
    }

    private func setOverlayAnchor(_ anchor: CGPoint) {
        guard overlayAnchor != anchor else { return }
        overlayAnchor = anchor
    }

    private func scheduleOverlayLayoutRefresh() {
        guard overlayWindowController.isVisible else { return }

        cancelPendingOverlayLayoutRefresh()

        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.overlayLayoutRefreshWorkItem = nil
                guard let self else { return }
                guard self.overlayWindowController.isVisible else { return }
                self.refreshParagraphOverlayLayout(animated: false)
            }
        }

        overlayLayoutRefreshWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + overlayLayoutRefreshInterval, execute: workItem)
    }

    private func cancelPendingOverlayLayoutRefresh() {
        overlayLayoutRefreshWorkItem?.cancel()
        overlayLayoutRefreshWorkItem = nil
    }

    private func refreshParagraphOverlayLayoutImmediately() {
        guard overlayWindowController.isVisible else { return }

        cancelPendingOverlayLayoutRefresh()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            guard self.overlayWindowController.isVisible else { return }
            self.refreshParagraphOverlayLayout(animated: true)
        }
    }

    private func refreshParagraphOverlayLayout(animated: Bool) {
        if overlayWindowController.isManualParagraphPositioningActive {
            return
        }

        if overlayWindowController.hasManualParagraphPosition {
            overlayWindowController.refreshLayoutIfNeeded(at: overlayAnchor)
            return
        }

        if let sentenceRect = activeParagraphRect {
            overlayWindowController.alignToSentenceRect(sentenceRect, animated: animated)
        } else {
            overlayWindowController.refreshLayoutIfNeeded(at: overlayAnchor)
        }
    }

    private var isParagraphOverlayPresented: Bool {
        switch overlayState {
        case .paragraphLoading, .paragraphResult, .ocrPreparing(isRegion: true):
            return true
        default:
            return false
        }
    }

    private var isSentenceTranslationPresented: Bool {
        isParagraphOverlayPresented || activeInPlaceImageTranslationContent != nil
    }

    private func armPersistentOverlayApplicationMonitoring() {
        persistentOverlaySourceApplicationProcessIdentifier =
            NSWorkspace.shared.frontmostApplication?.processIdentifier
    }

    private func syncOverlayDismissalMonitoring() {
        if OverlayEscapeDismissalPolicy.shouldMonitor(
            isParagraphOverlayPresented: isSentenceTranslationPresented,
            isTapKeptOverlayPresented: isTapKeptOverlayPresented
        ) {
            startOverlayEscapeMonitoringIfNeeded()
        } else {
            stopOverlayEscapeMonitoring()
        }

        if isTapKeptOverlayPresented || (isSentenceTranslationPresented && isParagraphOverlayPinned) {
            startOverlayOutsideClickMonitoringIfNeeded()
        } else {
            stopOverlayOutsideClickMonitoring()
        }
    }

    private func startOverlayEscapeMonitoringIfNeeded() {
        guard globalOverlayKeyMonitor == nil, localOverlayKeyMonitor == nil else { return }

        globalOverlayKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            Task { @MainActor in
                _ = self?.handleOverlayEscapeKey(event)
            }
        }

        localOverlayKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let handled = MainActor.assumeIsolated {
                self.handleOverlayEscapeKey(event)
            }
            return handled ? nil : event
        }
    }

    private func stopOverlayEscapeMonitoring() {
        if let monitor = globalOverlayKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalOverlayKeyMonitor = nil
        }

        if let monitor = localOverlayKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localOverlayKeyMonitor = nil
        }

        stopOverlayOutsideClickMonitoring()
    }

    @discardableResult
    private func handleOverlayEscapeKey(_ event: NSEvent) -> Bool {
        guard OverlayEscapeDismissalPolicy.shouldDismiss(
            keyCode: event.keyCode,
            isParagraphOverlayPresented: isSentenceTranslationPresented,
            isTapKeptOverlayPresented: isTapKeptOverlayPresented
        ) else { return false }

        dismissOverlay()
        return true
    }

    private func startOverlayOutsideClickMonitoringIfNeeded() {
        guard globalOutsideClickMonitor == nil, localOutsideClickMonitor == nil else { return }
        let eventMask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]

        globalOutsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: eventMask) { [weak self] _ in
            let mouseLocation = NSEvent.mouseLocation
            Task { @MainActor in
                self?.handleOverlayOutsideMouseDown(at: mouseLocation)
            }
        }

        localOutsideClickMonitor = NSEvent.addLocalMonitorForEvents(matching: eventMask) { [weak self] event in
            MainActor.assumeIsolated {
                let mouseLocation = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                self?.handleOverlayOutsideMouseDown(at: mouseLocation)
            }
            return event
        }
    }

    private func stopOverlayOutsideClickMonitoring() {
        if let monitor = globalOutsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalOutsideClickMonitor = nil
        }

        if let monitor = localOutsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            localOutsideClickMonitor = nil
        }
    }

    private func handleOverlayOutsideMouseDown(at mouseLocation: CGPoint) {
        let shouldDismiss = OverlayOutsideClickDismissalPolicy.shouldDismiss(
            mouseLocation: mouseLocation,
            tapOverlayFrame: isTapKeptOverlayPresented ? overlayWindowController.visibleFrame : nil,
            isSentenceTranslationPresented: isSentenceTranslationPresented,
            isParagraphOverlayPinned: isParagraphOverlayPinned,
            isRegionInteractionActive: isParagraphRegionInteractionActive,
            protectedFrames: [
                overlayWindowController.visibleFrame,
                paragraphHighlightWindowController.visibleFrame,
                activeParagraphRect,
                inPlaceImageTranslationWindowController.visibleFrame,
            ]
        )

        guard shouldDismiss else { return }
        dismissOverlay()
    }

    private func debugSelectedTextRoute(_ message: @autoclosure () -> String) {
#if DEBUG
        print("[SelectedTextRoute] \(message())")
#endif
    }

    private func describe(point: CGPoint) -> String {
        "(\(format(point.x)), \(format(point.y)))"
    }

    private func describe(rect: CGRect) -> String {
        "x=\(format(rect.origin.x)) y=\(format(rect.origin.y)) w=\(format(rect.width)) h=\(format(rect.height))"
    }

    private func format(_ value: CGFloat) -> String {
        String(format: "%.1f", value)
    }

    private func truncate(_ text: String, limit: Int = 120) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "..."
    }
}
