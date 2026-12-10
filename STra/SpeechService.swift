import AVFoundation
import Combine
import Foundation
import os.log

@MainActor
protocol TTSServiceFetching: AnyObject {
    func fetchAudio(
        text: String,
        language: String?,
        provider: TTSProvider,
        useAmericanAccent: Bool,
        disableCache: Bool
    ) async throws -> Data
}

@MainActor
protocol SpeechAudioOutput: AnyObject {
    func stop()
    func playApple(text: String, language: String?)
    func playOnlineAudio(_ data: Data) throws -> Bool
}

@MainActor
protocol SpeechAudioStartObserving: AnyObject {
    func setAppleDidStartHandler(_ handler: @escaping @MainActor () -> Void)
}

@MainActor
protocol SpeechAudioLifecycleObserving: AnyObject {
    func setLifecycleHandlers(
        didStart: @escaping @MainActor () -> Void,
        didFinish: @escaping @MainActor () -> Void,
        didFail: @escaping @MainActor () -> Void
    )
}

protocol TTSDebugAudioDumping: Sendable {
    func dump(_ data: Data, provider: TTSProvider, generation: UInt64) async
}

actor TTSDebugAudioDumper: TTSDebugAudioDumping {
    private let directory: URL

    init(
        directory: URL = FileManager.default.temporaryDirectory
            .appendingPathComponent("STra/TTS", isDirectory: true)
    ) {
        self.directory = directory
    }

    func dump(_ data: Data, provider: TTSProvider, generation: UInt64) async {
        #if DEBUG
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true
            )
            let url = directory.appendingPathComponent(
                "\(provider.rawValue)-\(generation)-\(UUID().uuidString).mp3"
            )
            try data.write(to: url, options: .atomic)
        } catch {
            // Debug artifacts must never affect speech playback.
        }
        #endif
    }
}

@MainActor
final class AVFoundationSpeechAudioOutput: NSObject, SpeechAudioOutput, SpeechAudioStartObserving, SpeechAudioLifecycleObserving {
    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var nextAppleDidStartHandler: (@MainActor () -> Void)?
    private var appleDidStartHandlers: [ObjectIdentifier: @MainActor () -> Void] = [:]
    private var lifecycleDidStart: (@MainActor () -> Void)?
    private var lifecycleDidFinish: (@MainActor () -> Void)?
    private var lifecycleDidFail: (@MainActor () -> Void)?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        appleDidStartHandlers.removeAll()
        nextAppleDidStartHandler = nil
        lifecycleDidStart = nil
        lifecycleDidFinish = nil
        lifecycleDidFail = nil
        audioPlayer?.stop()
        audioPlayer = nil
    }

    func setAppleDidStartHandler(_ handler: @escaping @MainActor () -> Void) {
        nextAppleDidStartHandler = handler
    }

    func setLifecycleHandlers(
        didStart: @escaping @MainActor () -> Void,
        didFinish: @escaping @MainActor () -> Void,
        didFail: @escaping @MainActor () -> Void
    ) {
        lifecycleDidStart = didStart
        lifecycleDidFinish = didFinish
        lifecycleDidFail = didFail
    }

    func playApple(text: String, language: String?) {
        let utterance = AVSpeechUtterance(string: text)
        if let language {
            utterance.voice = AVSpeechSynthesisVoice(language: language)
        }
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        if let handler = nextAppleDidStartHandler {
            appleDidStartHandlers[ObjectIdentifier(utterance)] = handler
        }
        nextAppleDidStartHandler = nil
        synthesizer.speak(utterance)
    }

    func playOnlineAudio(_ data: Data) throws -> Bool {
        let player = try AVAudioPlayer(data: data)
        player.delegate = self
        player.prepareToPlay()
        guard player.play(), player.isPlaying else {
            player.stop()
            return false
        }
        audioPlayer = player
        return true
    }

    private func handleAppleDidStart(identifier: ObjectIdentifier) {
        let handler = appleDidStartHandlers.removeValue(forKey: identifier)
        handler?()
        lifecycleDidStart?()
    }
}

extension AVFoundationSpeechAudioOutput: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didStart utterance: AVSpeechUtterance
    ) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            self?.handleAppleDidStart(identifier: identifier)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor [weak self] in
            self?.lifecycleDidFinish?()
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {}
}

extension AVFoundationSpeechAudioOutput: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer,
        successfully flag: Bool
    ) {
        Task { @MainActor [weak self] in
            if flag {
                self?.lifecycleDidFinish?()
            } else {
                self?.lifecycleDidFail?()
            }
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(
        _ player: AVAudioPlayer,
        error: Error?
    ) {
        Task { @MainActor [weak self] in
            self?.lifecycleDidFail?()
        }
    }
}

enum SpeechPlaybackState: Equatable {
    case idle
    case loading(requestID: UUID)
    case playing(requestID: UUID)
    case failed(requestID: UUID)

    var requestID: UUID? {
        switch self {
        case .idle:
            return nil
        case .loading(let requestID), .playing(let requestID), .failed(let requestID):
            return requestID
        }
    }
}

@MainActor
final class SpeechService: ObservableObject {
    private let fetcher: any TTSServiceFetching
    private let output: any SpeechAudioOutput
    private let debugDumper: (any TTSDebugAudioDumping)?
    private let logger = Logger(subsystem: "com.suis.stra", category: "SpeechService")
    private var activeTask: Task<Void, Never>?
    private var requestGeneration: UInt64 = 0
    @Published private(set) var playbackState: SpeechPlaybackState = .idle
    private var activeRequestID: UUID?

    convenience init() {
        #if DEBUG
        let debugDumper: (any TTSDebugAudioDumping)? = TTSDebugAudioDumper()
        #else
        let debugDumper: (any TTSDebugAudioDumping)? = nil
        #endif
        self.init(
            fetcher: TTSServiceFactory(),
            output: AVFoundationSpeechAudioOutput(),
            debugDumper: debugDumper
        )
    }

    init(
        fetcher: any TTSServiceFetching,
        output: any SpeechAudioOutput,
        debugDumper: (any TTSDebugAudioDumping)?
    ) {
        self.fetcher = fetcher
        self.output = output
        self.debugDumper = debugDumper
    }

    func speak(
        _ text: String,
        language: String?,
        provider: TTSProvider = .apple,
        useAmericanAccent: Bool = true,
        performance: LookupPerformanceContext? = nil,
        requestID: UUID = UUID()
    ) {
        logger.info("🔊 Speaking with provider: \(provider.rawValue)")
        let generation = beginRequest()
        activeRequestID = requestID
        playbackState = provider == .apple ? .idle : .loading(requestID: requestID)

        switch provider {
        case .apple:
            logger.info("🎵 Using Apple System Voice")
            submitAppleSpeech(
                text,
                language: language,
                generation: generation,
                requestID: requestID,
                performance: performance
            )
        case .youdao, .google, .baidu:
            logger.info("🌐 Using online TTS: \(provider.displayName)")
            performance?.begin(.ttsFetch)
            let task = Task { [weak self] in
                guard let self else { return }
                await speakWithOnlineService(
                    text,
                    language: language,
                    provider: provider,
                    useAmericanAccent: useAmericanAccent,
                    generation: generation,
                    requestID: requestID,
                    performance: performance
                )
            }
            activeTask = task
        }
    }

    func stopSpeaking() {
        requestGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        output.stop()
        activeRequestID = nil
        playbackState = .idle
    }

    private func beginRequest() -> UInt64 {
        requestGeneration &+= 1
        activeTask?.cancel()
        activeTask = nil
        output.stop()
        return requestGeneration
    }

    private func isCurrent(_ generation: UInt64) -> Bool {
        requestGeneration == generation && !Task.isCancelled
    }

    private func analyzeAudioData(_ data: Data, provider: TTSProvider) {
        guard data.count >= 4 else {
            logger.error("❌ Audio data too small: \(data.count) bytes")
            return
        }

        let header = data.prefix(4)
        let hexString = header.map { String(format: "%02x", $0) }.joined(separator: " ")
        logger.info("🔍 Audio header (hex): \(hexString)")

        // Check for MP3
        if header[0] == 0xFF && (header[1] & 0xE0) == 0xE0 {
            logger.info("✅ Detected MP3 format (MPEG audio)")
        } else if header.starts(with: [0x49, 0x44, 0x33]) {
            logger.info("✅ Detected MP3 format with ID3 tag")
        } else if header.starts(with: [0x52, 0x49, 0x46, 0x46]) {
            logger.info("✅ Detected WAV format (RIFF)")
        } else if header.starts(with: [0x4F, 0x67, 0x67, 0x53]) {
            logger.info("✅ Detected OGG format")
        } else {
            logger.warning("⚠️ Unknown audio format")
        }

        // Check if data is valid
        if data.count < 100 {
            logger.warning("⚠️ Audio data suspiciously small: \(data.count) bytes")
        }
    }

    private func submitAppleSpeech(
        _ text: String,
        language: String?,
        generation: UInt64,
        requestID: UUID,
        performance: LookupPerformanceContext?
    ) {
        guard isCurrent(generation) else { return }

        performance?.begin(.ttsStart)
        if let observer = output as? any SpeechAudioStartObserving {
            observer.setAppleDidStartHandler { [weak self] in
                guard let self, self.isCurrent(generation) else { return }
                performance?.end(.ttsStart, outcome: .succeeded)
                performance?.markAudioStart(.appleDidStart)
            }
        }
        configureLifecycleHandlers(generation: generation, requestID: requestID)
        output.playApple(text: text, language: language)

        if !(output is any SpeechAudioLifecycleObserving) {
            playbackState = .playing(requestID: requestID)
        }

        // Custom outputs that cannot report didStart retain the old submission proxy.
        if !(output is any SpeechAudioStartObserving) {
            performance?.end(.ttsStart, outcome: .succeeded)
            performance?.markAudioStart(.appleSubmissionProxy)
        }
    }

    private func speakWithOnlineService(
        _ text: String,
        language: String?,
        provider: TTSProvider,
        useAmericanAccent: Bool,
        generation: UInt64,
        requestID: UUID,
        performance: LookupPerformanceContext?
    ) async {
        defer {
            if requestGeneration == generation {
                activeTask = nil
            }
        }

        do {
            logger.info("📡 Fetching audio from \(provider.displayName)...")
            let audioData = try await fetcher.fetchAudio(
                text: text,
                language: language,
                provider: provider,
                useAmericanAccent: useAmericanAccent,
                disableCache: false
            )
            guard isCurrent(generation) else {
                performance?.end(.ttsFetch, outcome: .superseded)
                return
            }
            performance?.end(.ttsFetch, outcome: .succeeded)

            logger.info("✅ Successfully fetched \(audioData.count) bytes from \(provider.displayName)")

            analyzeAudioData(audioData, provider: provider)
            performance?.begin(.ttsStart)

            do {
                configureLifecycleHandlers(generation: generation, requestID: requestID)
                let playAccepted = try output.playOnlineAudio(audioData)
                guard isCurrent(generation) else { return }
                if playAccepted {
                    logger.info("▶️ Online audio playback accepted")
                    performance?.end(.ttsStart, outcome: .succeeded)
                    performance?.markAudioStart(.playAccepted)
                    playbackState = .playing(requestID: requestID)
                } else {
                    logger.error("❌ Online audio playback was not accepted")
                    performance?.end(.ttsStart, outcome: .failed)
                    submitAppleSpeech(
                        text,
                        language: language,
                        generation: generation,
                        requestID: requestID,
                        performance: performance
                    )
                }
                scheduleDebugDump(audioData, provider: provider, generation: generation)
            } catch {
                let cancelled = Self.isCancellation(error) || Task.isCancelled
                performance?.end(
                    .ttsStart,
                    outcome: cancelled ? .cancelled : .failed
                )
                guard isCurrent(generation), !cancelled else { return }
                logger.error("❌ Failed to create or play online audio: \(error.localizedDescription)")
                playbackState = .failed(requestID: requestID)
                submitAppleSpeech(
                    text,
                    language: language,
                    generation: generation,
                    requestID: requestID,
                    performance: performance
                )
                scheduleDebugDump(audioData, provider: provider, generation: generation)
            }
        } catch {
            let cancelled = Self.isCancellation(error) || Task.isCancelled
            let outcome: LookupPerformanceOutcome = isCurrent(generation)
                ? (cancelled ? .cancelled : .failed)
                : .superseded
            performance?.end(.ttsFetch, outcome: outcome)

            guard isCurrent(generation), !cancelled else { return }
            logger.error("❌ TTS error: \(error)")
            logger.info("🔄 Falling back to Apple System Voice")
            submitAppleSpeech(
                text,
                language: language,
                generation: generation,
                requestID: requestID,
                performance: performance
            )
        }
    }

    private func scheduleDebugDump(
        _ data: Data,
        provider: TTSProvider,
        generation: UInt64
    ) {
        guard isCurrent(generation), let debugDumper else { return }
        Task(priority: .utility) {
            await debugDumper.dump(data, provider: provider, generation: generation)
        }
    }

    private func configureLifecycleHandlers(generation: UInt64, requestID: UUID) {
        guard let observer = output as? any SpeechAudioLifecycleObserving else { return }
        observer.setLifecycleHandlers(
            didStart: { [weak self] in
                guard let self, self.isCurrent(generation), self.activeRequestID == requestID else { return }
                self.playbackState = .playing(requestID: requestID)
            },
            didFinish: { [weak self] in
                guard let self, self.isCurrent(generation), self.activeRequestID == requestID else { return }
                self.activeRequestID = nil
                self.playbackState = .idle
            },
            didFail: { [weak self] in
                guard let self, self.isCurrent(generation), self.activeRequestID == requestID else { return }
                self.playbackState = .failed(requestID: requestID)
            }
        )
    }

    private nonisolated static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        if let ttsError = error as? TTSError,
           case .networkError(let underlying) = ttsError {
            return isCancellation(underlying)
        }
        return false
    }
}

// MARK: - TTS Service Factory

@MainActor
final class TTSServiceFactory: TTSServiceFetching {
    private let youdaoService = YoudaoTTSService()
    private let googleService = GoogleTTSService()
    private let baiduService = BaiduTTSService()

    func fetchAudio(
        text: String,
        language: String?,
        provider: TTSProvider,
        useAmericanAccent: Bool,
        disableCache: Bool = false
    ) async throws -> Data {
        switch provider {
        case .youdao:
            return try await youdaoService.fetchAudio(
                text: text,
                language: language,
                useAmericanAccent: useAmericanAccent,
                disableCache: disableCache
            )
        case .google:
            return try await googleService.fetchAudio(
                text: text,
                language: language,
                useAmericanAccent: useAmericanAccent,
                disableCache: disableCache
            )
        case .baidu:
            return try await baiduService.fetchAudio(
                text: text,
                language: language,
                useAmericanAccent: useAmericanAccent,
                disableCache: disableCache
            )
        case .apple:
            throw TTSError.unsupportedProvider
        }
    }
}

enum TTSError: Error, LocalizedError {
    case unsupportedProvider
    case invalidURL
    case networkError(Error)
    case invalidResponse
    case audioDecodeError

    var errorDescription: String? {
        switch self {
        case .unsupportedProvider:
            return L("Unsupported TTS provider")
        case .invalidURL:
            return L("Invalid URL")
        case .networkError(let error):
            return L("Network error: %@", error.localizedDescription)
        case .invalidResponse:
            return L("Invalid response from server")
        case .audioDecodeError:
            return L("Failed to decode audio data")
        }
    }
}

// MARK: - Youdao TTS Service

final class YoudaoTTSService {
    private let baseURL = "https://dict.youdao.com/dictvoice"
    private let logger = Logger(subsystem: "com.suis.stra", category: "YoudaoTTS")
    private let session: URLSession
    private let uncachedSession: URLSession

    init(
        session: URLSession = .shared,
        uncachedSession: URLSession = SharedURLSession.uncached
    ) {
        self.session = session
        self.uncachedSession = uncachedSession
    }

    func fetchAudio(
        text: String,
        language: String?,
        useAmericanAccent: Bool,
        disableCache: Bool = false
    ) async throws -> Data {
        let encodedText = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let langCode = languageCode(for: language)
        let accentType = useAmericanAccent ? "2" : "1"

        guard let url = URL(string: "\(baseURL)?audio=\(encodedText)&le=\(langCode)&type=\(accentType)") else {
            logger.error("❌ Invalid URL")
            throw TTSError.invalidURL
        }

        logger.info("📡 Requesting Youdao TTS: \(url.absoluteString)")

        let selectedSession = disableCache ? uncachedSession : session
        let (data, response) = try await selectedSession.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("❌ Invalid response type")
            throw TTSError.invalidResponse
        }

        logger.info("📊 HTTP Status: \(httpResponse.statusCode), Content-Type: \(httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "unknown")")
        logger.info("📦 Data size: \(data.count) bytes")

        guard httpResponse.statusCode == 200 else {
            logger.error("❌ HTTP error: \(httpResponse.statusCode)")
            throw TTSError.invalidResponse
        }

        // Verify it's MP3 data
        if data.count > 2 {
            let header = data.prefix(2)
            if header[0] == 0xFF && (header[1] & 0xE0) == 0xE0 {
                logger.info("✅ Valid MP3 header detected")
            } else {
                logger.warning("⚠️ Data does not start with MP3 header")
            }
        }

        return data
    }

    private func languageCode(for language: String?) -> String {
        guard let language = language else { return "en" }

        let languageMap: [String: String] = [
            "en": "en",
            "zh": "zh",
            "zh-Hans": "zh",
            "zh-Hant": "zh",
            "ja": "ja",
            "ko": "ko",
            "fr": "fr",
            "de": "de",
            "es": "es",
            "ru": "ru",
        ]

        return languageMap[language] ?? "en"
    }
}

// MARK: - Baidu TTS Service

final class BaiduTTSService {
    private let baseURL = "https://fanyi.baidu.com/gettts"
    private let logger = Logger(subsystem: "com.suis.stra", category: "BaiduTTS")
    private let session: URLSession
    private let uncachedSession: URLSession

    init(
        session: URLSession = .shared,
        uncachedSession: URLSession = SharedURLSession.uncached
    ) {
        self.session = session
        self.uncachedSession = uncachedSession
    }

    func fetchAudio(
        text: String,
        language: String?,
        useAmericanAccent: Bool,
        disableCache: Bool = false
    ) async throws -> Data {
        // Baidu has 1000 character limit
        let trimmedText = String(text.prefix(1000))
        let encodedText = trimmedText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        var langCode = languageCode(for: language)

        // Handle UK accent
        if langCode == "en" && !useAmericanAccent {
            langCode = "uk"
        }

        let speed = (langCode == "zh") ? "5" : "3"

        guard let url = URL(string: "\(baseURL)?text=\(encodedText)&lan=\(langCode)&spd=\(speed)&source=web") else {
            logger.error("❌ Invalid URL")
            throw TTSError.invalidURL
        }

        logger.info("📡 Requesting Baidu TTS: \(url.absoluteString)")

        let selectedSession = disableCache ? uncachedSession : session
        let (data, response) = try await selectedSession.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse else {
            logger.error("❌ Invalid response type")
            throw TTSError.invalidResponse
        }

        logger.info("📊 HTTP Status: \(httpResponse.statusCode), Content-Type: \(httpResponse.value(forHTTPHeaderField: "Content-Type") ?? "unknown")")
        logger.info("📦 Data size: \(data.count) bytes")

        guard httpResponse.statusCode == 200 else {
            logger.error("❌ HTTP error: \(httpResponse.statusCode)")
            throw TTSError.invalidResponse
        }

        return data
    }

    private func languageCode(for language: String?) -> String {
        guard let language = language else { return "en" }

        let languageMap: [String: String] = [
            "en": "en",
            "zh": "zh",
            "zh-Hans": "zh",
            "zh-Hant": "zh",
            "ja": "jp",
            "ko": "kor",
            "fr": "fra",
            "de": "de",
            "es": "spa",
            "ru": "ru",
            "yue": "yue",
            "th": "th",
            "ar": "ara",
            "pt": "pt",
            "it": "it",
            "nl": "nl",
            "el": "el",
        ]

        return languageMap[language] ?? "en"
    }
}

// MARK: - Google TTS Service

final class GoogleTTSService {
    private let logger = Logger(subsystem: "com.suis.stra", category: "GoogleTTS")
    private let session: URLSession
    private let uncachedSession: URLSession

    init(
        session: URLSession = .shared,
        uncachedSession: URLSession = SharedURLSession.uncached
    ) {
        self.session = session
        self.uncachedSession = uncachedSession
    }

    func fetchAudio(
        text: String,
        language: String?,
        useAmericanAccent: Bool = true,
        disableCache: Bool = false
    ) async throws -> Data {
        logger.info("📡 Requesting Google TTS...")

        // Google TTS has 100 character limit per request
        let trimmedText = String(text.prefix(100))
        let langCode = googleLanguageCode(for: language, useAmericanAccent: useAmericanAccent)
        let encodedText = trimmedText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""

        // Use the translate_tts endpoint which directly returns MP3 audio.
        // The previous RPC batchexecute approach embedded audio as base64 inside
        // an escaped JSON string, and the regex failed to match the \" delimiters.
        guard let url = URL(string: "https://translate.google.com/translate_tts?ie=UTF-8&q=\(encodedText)&tl=\(langCode)&client=tw-ob") else {
            throw TTSError.invalidURL
        }

        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("https://translate.google.com/", forHTTPHeaderField: "Referer")

        let selectedSession = disableCache ? uncachedSession : session
        let (data, response) = try await selectedSession.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw TTSError.invalidResponse
        }

        logger.info("📊 HTTP Status: \(httpResponse.statusCode), size: \(data.count) bytes")

        guard httpResponse.statusCode == 200, data.count > 100 else {
            logger.error("❌ HTTP error or empty response: \(httpResponse.statusCode)")
            throw TTSError.invalidResponse
        }

        return data
    }

    private func googleLanguageCode(for language: String?, useAmericanAccent: Bool) -> String {
        guard let language = language else { return useAmericanAccent ? "en" : "en-GB" }

        let languageMap: [String: String] = [
            "en": useAmericanAccent ? "en" : "en-GB",
            "zh": "zh-CN",
            "zh-Hans": "zh-CN",
            "zh-Hant": "zh-TW",
            "ja": "ja",
            "ko": "ko",
            "fr": "fr",
            "de": "de",
            "es": "es",
            "ru": "ru",
            "it": "it",
            "pt": "pt",
        ]

        return languageMap[language] ?? "en"
    }
}
