import Foundation
import OSLog

nonisolated struct OCRTiming: Equatable, Sendable {
    static let defaultPreference = 150
    static let defaultValidation = 1_000

    let preference: Int
    let validation: Int

    init(preference: Int = defaultPreference, validation: Int = defaultValidation) {
        self.preference = min(1_000, max(0, preference))
        self.validation = min(5_000, max(100, validation))
    }
}

nonisolated struct OCRArbitration<Value: Sendable> {
    enum Event: Sendable {
        case vision(Value)
        case local(Value?)
        case preferenceExpired
        case validationExpired
    }

    enum Action {
        case wait
        case show(Value)
        case finishWithLocal(Value)
        case finish(Value)
    }

    private let text: @Sendable (Value) -> String?
    private var vision: Value?
    private var local: Value?
    private var provisional: Value?
    private var localFinished = false
    private var preferenceExpired = false

    init(text: @escaping @Sendable (Value) -> String?) {
        self.text = text
    }

    mutating func receive(_ event: Event) -> Action {
        switch event {
        case .vision(let value):
            vision = value
            if let provisional {
                guard let corrected = text(value), let original = text(provisional),
                      Self.normalized(corrected) != Self.normalized(original) else { return .finish(provisional) }
                return .finish(value)
            }
            if text(value) != nil { return .finish(value) }
        case .local(let value):
            local = value
            localFinished = true
        case .preferenceExpired:
            preferenceExpired = true
        case .validationExpired:
            if let provisional { return .finish(provisional) }
        }

        if preferenceExpired, let local, provisional == nil {
            if vision != nil { return .finishWithLocal(local) }
            provisional = local
            return .show(local)
        }
        if localFinished, local == nil, let vision { return .finish(vision) }
        return .wait
    }

    static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

@MainActor
enum DualOCR {
    final class Submission<Value: Sendable> {
        let clock = ContinuousClock()
        let started: ContinuousClock.Instant
        let events: AsyncStream<OCRArbitration<Value>.Event>
        let input: AsyncStream<OCRArbitration<Value>.Event>.Continuation
        private let visionTask: Task<Void, Never>
        private let localTask: Task<Void, Never>
        private let preferenceTask: Task<Void, Never>

        init(
            timing: OCRTiming,
            vision: @escaping @MainActor () async -> Value,
            local: @escaping @MainActor () async -> Value?
        ) {
            let clock = self.clock
            let started = clock.now
            self.started = started
            let (events, input) = AsyncStream<OCRArbitration<Value>.Event>.makeStream()
            self.events = events
            self.input = input
            visionTask = Task { _ = input.yield(.vision(await vision())) }
            localTask = Task { _ = input.yield(.local(await local())) }
            preferenceTask = Task {
                if (try? await clock.sleep(until: started + .milliseconds(timing.preference))) != nil {
                    input.yield(.preferenceExpired)
                }
            }
        }

        deinit { stop() }

        nonisolated func stop() {
            input.finish()
            visionTask.cancel()
            localTask.cancel()
            preferenceTask.cancel()
        }
    }

    static func run<Value: Sendable>(
        timing: OCRTiming,
        text: @escaping @Sendable (Value) -> String?,
        vision: @escaping @MainActor () async -> Value,
        local: @escaping @MainActor () async -> Value?,
        show: @MainActor (Value) async -> Void
    ) async -> Value? {
        await run(Submission(timing: timing, vision: vision, local: local), timing: timing, text: text, show: show)
    }

    static func run<Value: Sendable>(
        _ submission: Submission<Value>,
        timing: OCRTiming,
        text: @escaping @Sendable (Value) -> String?,
        show: @MainActor (Value) async -> Void
    ) async -> Value? {
        let clock = submission.clock
        let input = submission.input
        var validationTask: Task<Void, Never>?
        var shown: Value?
        var shownAt: ContinuousClock.Instant?
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "STra", category: "DualOCR")
        defer {
            submission.stop()
            validationTask?.cancel()
        }

        var arbitration = OCRArbitration(text: text)
        for await event in submission.events {
            guard !Task.isCancelled else { return nil }
            let action = arbitration.receive(event)
            switch action {
            case .wait:
                continue
            case .show(let value):
                await show(value)
                shown = value
                let displayedAt = clock.now
                shownAt = displayedAt
                validationTask = Task {
                    if (try? await clock.sleep(until: displayedAt + .milliseconds(timing.validation))) != nil {
                        input.yield(.validationExpired)
                    }
                }
            case .finish(let value), .finishWithLocal(let value):
                if case .finishWithLocal = action {
                    await show(value)
                    shown = value
                    shownAt = clock.now
                }
                let latency = submission.started.duration(to: shownAt ?? clock.now).components
                let milliseconds = Double(latency.seconds) * 1_000 + Double(latency.attoseconds) / 1e15
                let corrected = shown.map {
                    text($0).map(OCRArbitration<Value>.normalized) != text(value).map(OCRArbitration<Value>.normalized)
                } ?? false
                logger.debug("first_ms=\(milliseconds, privacy: .public) local_first=\(shown != nil, privacy: .public) corrected=\(corrected, privacy: .public) has_text=\(text(value) != nil, privacy: .public)")
                return value
            }
        }
        return nil
    }
}

@MainActor
final class OCRPresentationCommit {
    private let events: AsyncStream<Bool>
    private var input: AsyncStream<Bool>.Continuation?
    private let displayEvents: AsyncStream<Void>
    private let displayInput: AsyncStream<Void>.Continuation

    init() {
        let (events, input) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        self.events = events
        self.input = input
        (displayEvents, displayInput) = AsyncStream<Void>.makeStream()
    }

    func markPresented() {
        displayInput.finish()
    }

    func waitForPresentation() async {
        for await _ in displayEvents {}
    }

    func resolve(accept: Bool) {
        input?.yield(accept)
        input?.finish()
        input = nil
    }

    func accepted() async -> Bool {
        for await accepted in events { return accepted && !Task.isCancelled }
        return false
    }
}
