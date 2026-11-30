import CoreGraphics
@preconcurrency import Dispatch
import Foundation
import OSLog
import Vision

nonisolated enum OCRRecognitionMode: String, Sendable {
    case accurate
    case fast
}

nonisolated enum OCRExecutionError: Error, Equatable {
    case timedOut(OCRRecognitionMode)
    case busy(OCRRecognitionMode)
    case unsupportedFastLanguage
    case emptyPreparationResult
}

/// Cancellation ends the caller's wait even when Vision ignores request.cancel().
/// The physical worker slot remains occupied until the framework actually exits.
nonisolated final class OCRRequestCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var isCancelled = false
    private var request: VNRequest?
    private var handler: (@Sendable () -> Void)?

    func cancel() {
        let (activeRequest, callback) = lock.withLock {
            guard !isCancelled else { return (nil as VNRequest?, nil as (@Sendable () -> Void)?) }
            isCancelled = true
            let callback = handler
            handler = nil
            return (request, callback)
        }
        callback?()
        activeRequest?.cancel()
    }

    func setHandler(_ callback: (@Sendable () -> Void)?) {
        let cancelled = lock.withLock {
            if !isCancelled { handler = callback }
            return isCancelled
        }
        if cancelled { callback?() }
    }

    func checkCancellation() throws {
        if lock.withLock({ isCancelled }) { throw CancellationError() }
    }

    func register(_ request: VNRequest) throws {
        let cancelled = lock.withLock {
            self.request = request
            return isCancelled
        }
        if cancelled {
            request.cancel()
            throw CancellationError()
        }
    }

    func unregister() {
        lock.withLock { request = nil }
    }
}

/// Timeout, cancellation and a late Vision result race to resume exactly once.
nonisolated private final class OCRAttemptCompletion: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<[VNRecognizedTextObservation], Error>?

    init(_ continuation: CheckedContinuation<[VNRecognizedTextObservation], Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func finish(_ result: Result<[VNRecognizedTextObservation], Error>) -> Bool {
        let pending = lock.withLock {
            let pending = continuation
            continuation = nil
            return pending
        }
        pending?.resume(with: result)
        return pending != nil
    }
}

/// Each engine has one physical worker. Foreground requests never queue, so
/// an abandoned accurate request cannot block the fast engine.
nonisolated private final class OCRRecognitionLane: @unchecked Sendable {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var occupied = false
    private var releaseWaiters: [UUID: AsyncStream<Void>.Continuation] = [:]

    init(mode: OCRRecognitionMode) {
        queue = DispatchQueue(label: "STra.OCR.\(mode.rawValue)", qos: .userInitiated)
    }

    func run(
        mode: OCRRecognitionMode,
        timeout: TimeInterval,
        parent: OCRRequestCancellation,
        waitsForAvailability: Bool = false,
        operation: @escaping @Sendable (OCRRequestCancellation) throws -> [VNRecognizedTextObservation]
    ) async throws -> [VNRecognizedTextObservation] {
        try parent.checkCancellation()
        while !reserve() {
            guard waitsForAvailability else { throw OCRExecutionError.busy(mode) }
            try await waitForRelease()
            try parent.checkCancellation()
        }
        defer { parent.setHandler(nil) }

        return try await withCheckedThrowingContinuation { continuation in
            let completion = OCRAttemptCompletion(continuation)
            let cancellation = OCRRequestCancellation()
            cancellation.setHandler { completion.finish(.failure(CancellationError())) }
            let deadline = DispatchWorkItem {
                if completion.finish(.failure(OCRExecutionError.timedOut(mode))) {
                    cancellation.cancel()
                }
            }
            parent.setHandler { cancellation.cancel() }
            queue.async {
                let result = Result {
                    try cancellation.checkCancellation()
                    let observations = try operation(cancellation)
                    try cancellation.checkCancellation()
                    return observations
                }
                deadline.cancel()
                // Release only after the physical operation exits, before waking
                // a successful caller that may immediately submit another lookup.
                self.release()
                completion.finish(result)
            }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(
                deadline: .now() + timeout, execute: deadline
            )
        }
    }

    private func reserve() -> Bool {
        lock.withLock {
            guard !occupied else { return false }
            occupied = true
            return true
        }
    }

    private func waitForRelease() async throws {
        let id = UUID()
        let (updates, waiter) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let shouldWait = lock.withLock {
            guard occupied else { return false }
            releaseWaiters[id] = waiter
            return true
        }
        guard shouldWait else { return }
        defer {
            lock.withLock { _ = releaseWaiters.removeValue(forKey: id) }
            waiter.finish()
        }
        var iterator = updates.makeAsyncIterator()
        _ = await iterator.next()
        try Task.checkCancellation()
    }

    private func release() {
        let waiters = lock.withLock {
            occupied = false
            let waiters = Array(releaseWaiters.values)
            releaseWaiters.removeAll()
            return waiters
        }
        for waiter in waiters {
            waiter.yield(())
        }
    }
}

nonisolated final class OCRRecognitionExecutor: @unchecked Sendable {
    typealias Recognizer = @Sendable (
        CGImage, [String], OCRRecognitionMode, OCRRequestCancellation
    ) throws -> [VNRecognizedTextObservation]
    typealias EngineFailureHandler = @MainActor @Sendable (OCRRecognitionMode) -> Void

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "STra",
        category: "OCR"
    )
    private let accurateLane = OCRRecognitionLane(mode: .accurate)
    private let fastLane = OCRRecognitionLane(mode: .fast)
    private let recognizer: Recognizer
    private let supportedLanguages: @Sendable (OCRRecognitionMode) throws -> [String]
    private let accurateTimeout: TimeInterval
    private let fastTimeout: TimeInterval
    private let accurateCompletionTimeout: TimeInterval?

    init(
        accurateTimeout: TimeInterval = 1,
        fastTimeout: TimeInterval = 2,
        accurateCompletionTimeout: TimeInterval? = nil,
        supportedLanguages: @escaping @Sendable (OCRRecognitionMode) throws -> [String] = {
            try OCRRecognitionExecutor.supportedLanguages(for: $0)
        },
        recognizer: @escaping Recognizer = { image, preferredLanguages, mode, cancellation in
            try OCRRecognitionExecutor.performRecognition(
                image: image, preferredLanguages: preferredLanguages, mode: mode, cancellation: cancellation
            )
        }
    ) {
        self.accurateTimeout = accurateTimeout
        self.fastTimeout = fastTimeout
        self.accurateCompletionTimeout = accurateCompletionTimeout
        self.supportedLanguages = supportedLanguages
        self.recognizer = recognizer
    }

    func prepare(
        preferredLanguages: [String],
        mode: OCRRecognitionMode = .accurate,
        timeout: TimeInterval = 60
    ) async throws {
        let cancellation = OCRRequestCancellation()
        let lane = mode == .accurate ? accurateLane : fastLane
        let observations = try await withTaskCancellationHandler {
            try await lane.run(
                mode: mode, timeout: timeout, parent: cancellation, waitsForAvailability: true
            ) { attemptCancellation in
                try self.recognizeWithPreferences(
                    preferredLanguages: preferredLanguages, mode: mode, cancellation: attemptCancellation
                ) { languages in
                    try OCRService.preparationImage(language: languages.first ?? "en")
                }
            }
        } onCancel: {
            cancellation.cancel()
        }
        try Task.checkCancellation()
        guard !observations.isEmpty else { throw OCRExecutionError.emptyPreparationResult }
    }

    func recognize(
        in image: CGImage,
        preferredLanguages: [String],
        onEngineFailure: EngineFailureHandler? = nil
    ) async throws -> [VNRecognizedTextObservation] {
        try Task.checkCancellation()
        @Sendable func run(_ mode: OCRRecognitionMode, timeout: TimeInterval) async -> RecognitionResult {
            let cancellation = OCRRequestCancellation()
            do {
                let observations = try await withTaskCancellationHandler {
                    try await self.attempt(
                        image, preferredLanguages: preferredLanguages, mode: mode,
                        cancellation: cancellation, onEngineFailure: onEngineFailure, timeout: timeout
                    )
                } onCancel: {
                    cancellation.cancel()
                }
                return .success(observations)
            } catch {
                return .failure(error)
            }
        }

        return try await withThrowingTaskGroup(of: RecognitionEvent.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                await .accurate(run(.accurate, timeout: self.accurateCompletionTimeout ?? self.accurateTimeout))
            }
            if accurateCompletionTimeout != nil {
                // Real screenshots can load additional Vision models after startup preparation.
                group.addTask {
                    try await Task.sleep(for: .seconds(self.accurateTimeout))
                    return .fallbackDeadline
                }
            }
            var accurateError: Error?
            var fastResult: RecognitionResult?
            var startedFast = false
            while let event = try await group.next() {
                try Task.checkCancellation()
                switch event {
                case .accurate(.success(let observations)):
                    return observations
                case .accurate(.failure(let error)):
                    guard Self.isEngineFailure(error) else { throw error }
                    accurateError = error
                case .fast(let result):
                    if case .success(let observations) = result, !observations.isEmpty {
                        return observations
                    }
                    fastResult = result
                case .fallbackDeadline:
                    break
                }

                if !startedFast {
                    startedFast = true
                    group.addTask { await .fast(run(.fast, timeout: self.fastTimeout)) }
                }
                if let accurateError, let fastResult {
                    if case .failure(let error) = fastResult,
                       (error as? OCRExecutionError) == .unsupportedFastLanguage {
                        throw accurateError
                    }
                    return try fastResult.get()
                }
            }
            throw CancellationError()
        }
    }

    private typealias RecognitionResult = Result<[VNRecognizedTextObservation], Error>

    private enum RecognitionEvent: Sendable {
        case accurate(RecognitionResult)
        case fast(RecognitionResult)
        case fallbackDeadline
    }

    private func attempt(
        _ image: CGImage,
        preferredLanguages: [String],
        mode: OCRRecognitionMode,
        cancellation: OCRRequestCancellation,
        onEngineFailure: EngineFailureHandler?,
        timeout: TimeInterval
    ) async throws -> [VNRecognizedTextObservation] {
        try cancellation.checkCancellation()
        let start = ProcessInfo.processInfo.systemUptime
        let lane = mode == .accurate ? accurateLane : fastLane
        do {
            let observations = try await lane.run(
                mode: mode,
                timeout: timeout,
                parent: cancellation
            ) { attemptCancellation in
                try self.recognizeWithPreferences(
                    preferredLanguages: preferredLanguages, mode: mode, cancellation: attemptCancellation
                ) { _ in image }
            }
            try cancellation.checkCancellation()
            Self.logger.debug(
                "OCR attempt succeeded mode=\(mode.rawValue, privacy: .public) duration_s=\(ProcessInfo.processInfo.systemUptime - start, privacy: .public) observations=\(observations.count, privacy: .public)"
            )
            return observations
        } catch {
            try cancellation.checkCancellation()
            let failure = error as NSError
            let reason = (error as? OCRExecutionError).map { String(describing: $0) } ?? "frameworkError"
            Self.logger.error(
                "OCR attempt failed mode=\(mode.rawValue, privacy: .public) duration_s=\(ProcessInfo.processInfo.systemUptime - start, privacy: .public) domain=\(failure.domain, privacy: .public) code=\(failure.code, privacy: .public) reason=\(reason, privacy: .public)"
            )
            if let onEngineFailure, Self.isEngineFailure(error),
               (error as? OCRExecutionError) != .busy(mode) {
                await onEngineFailure(mode)
            }
            throw error
        }
    }

    private func recognizeWithPreferences(
        preferredLanguages: [String],
        mode: OCRRecognitionMode,
        cancellation: OCRRequestCancellation,
        image: ([String]) throws -> CGImage
    ) throws -> [VNRecognizedTextObservation] {
        let languages: [String]
        if preferredLanguages.isEmpty {
            languages = []
        } else {
            // Vision capability lookup is subject to the same timeout as recognition.
            let supported = Set(try supportedLanguages(mode))
            languages = preferredLanguages.filter(supported.contains)
            if mode == .fast, languages.isEmpty {
                throw OCRExecutionError.unsupportedFastLanguage
            }
        }

        try cancellation.checkCancellation()
        let recognitionImage = try image(languages)
        do {
            return try recognizer(recognitionImage, languages, mode, cancellation)
        } catch let error as NSError where !languages.isEmpty
            && error.domain == VNErrorDomain && error.code == VNErrorCode.invalidArgument.rawValue {
            // Some Vision revisions reject combinations of individually supported languages.
            try cancellation.checkCancellation()
            return try recognizer(recognitionImage, [], mode, cancellation)
        }
    }

    static func supportedLanguages(for mode: OCRRecognitionMode) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = mode == .accurate ? .accurate : .fast
        return try request.supportedRecognitionLanguages()
    }

    static func isEngineFailure(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let failure = error as? OCRExecutionError {
            switch failure {
            case .timedOut, .busy: return true
            case .unsupportedFastLanguage, .emptyPreparationResult: return false
            }
        }
        var current = error as NSError
        // Bound traversal in case a framework supplies a cyclic underlying error.
        for _ in 0..<8 {
            if current.domain == VNErrorDomain, current.code == VNErrorCode.requestCancelled.rawValue {
                return false
            }
            if let underlying = current.userInfo[NSUnderlyingErrorKey] as? NSError {
                current = underlying
            } else {
                break
            }
        }
        return (current.domain == "TextRecognition.CRImageReaderError" && current.code == 1)
            || (current.domain == VNErrorDomain && [
                VNErrorCode.internalError.rawValue,
                VNErrorCode.operationFailed.rawValue,
            ].contains(current.code))
    }

    static func performRecognition(
        image: CGImage,
        preferredLanguages: [String],
        mode: OCRRecognitionMode,
        cancellation: OCRRequestCancellation
    ) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = mode == .accurate ? .accurate : .fast
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        if !preferredLanguages.isEmpty {
            request.recognitionLanguages = preferredLanguages
        }
        try cancellation.register(request)
        defer { cancellation.unregister() }
        try cancellation.checkCancellation()
        logger.debug(
            "OCR Vision start mode=\(mode.rawValue, privacy: .public) revision=\(request.revision, privacy: .public) width=\(image.width, privacy: .public) height=\(image.height, privacy: .public) preferred=\(preferredLanguages.joined(separator: ","), privacy: .public)"
        )
        let visionImage = OCRService.normalizedImageForVision(image)
        try cancellation.checkCancellation()
        try VNImageRequestHandler(cgImage: visionImage).perform([request])
        try cancellation.checkCancellation()
        return request.results ?? []
    }
}
