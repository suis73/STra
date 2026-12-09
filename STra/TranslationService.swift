import Combine
import Foundation
import SwiftUI
import Translation


enum TranslationError: Error {
    case unsupportedSystem
    case emptyText
    case timeout
}

struct TranslationRequest {
    let id: UUID
    let source: Locale.Language?
    let target: Locale.Language
    let text: String
    let continuation: CheckedContinuation<String, Error>
}

@MainActor
final class TranslationBridge: ObservableObject {
    @Published private(set) var activeRequest: TranslationRequest?
    private var queuedRequests: [TranslationRequest] = []
    private var timeoutTasks: [UUID: Task<Void, Never>] = [:]

    func translate(text: String, source: Locale.Language?, target: Locale.Language, timeout: TimeInterval = 10.0) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TranslationError.emptyText
        }
        try Task.checkCancellation()

        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                let request = TranslationRequest(id: id, source: source, target: target, text: trimmed, continuation: continuation)
                // A continuation must be resumed explicitly; cancelling a task group cannot unblock it.
                timeoutTasks[id] = Task { [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    } catch {
                        return
                    }
                    self?.finishRequest(id: id, result: .failure(TranslationError.timeout))
                }
                enqueue(request)
            }
        } onCancel: {
            Task { @MainActor in
                self.finishRequest(id: id, result: .failure(CancellationError()))
            }
        }
    }

    func finishActiveRequest(id: UUID, result: Result<String, Error>) {
        guard let activeRequest, activeRequest.id == id else { return }
        finishRequest(id: id, result: result)
    }

    func cancelAllPendingRequests(with error: Error = CancellationError()) {
        for task in timeoutTasks.values { task.cancel() }
        timeoutTasks.removeAll()
        activeRequest?.continuation.resume(throwing: error)
        activeRequest = nil
        for request in queuedRequests {
            request.continuation.resume(throwing: error)
        }
        queuedRequests.removeAll()
    }

    private func finishRequest(id: UUID, result: Result<String, Error>) {
        let request: TranslationRequest
        if let activeRequest, activeRequest.id == id {
            request = activeRequest
            self.activeRequest = nil
        } else if let index = queuedRequests.firstIndex(where: { $0.id == id }) {
            request = queuedRequests.remove(at: index)
        } else {
            return
        }
        timeoutTasks.removeValue(forKey: id)?.cancel()
        request.continuation.resume(with: result)
        promoteNextRequestIfNeeded()
    }

    private func enqueue(_ request: TranslationRequest) {
        queuedRequests.append(request)
        promoteNextRequestIfNeeded()
    }

    private func promoteNextRequestIfNeeded() {
        guard activeRequest == nil, !queuedRequests.isEmpty else { return }
        activeRequest = queuedRequests.removeFirst()
    }
}

@available(macOS 15.0, *)
struct TranslationBridgeView: View {
    @ObservedObject var bridge: TranslationBridge
    @State private var configuration: TranslationSession.Configuration?
    @State private var configurationID = UUID()

    init(bridge: TranslationBridge) {
        self.bridge = bridge
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onAppear {
                syncConfiguration(for: bridge.activeRequest)
            }
            .onChange(of: bridge.activeRequest?.id) { _, _ in
                syncConfiguration(for: bridge.activeRequest)
            }
            .translationTask(configuration) { session in
                guard let request = bridge.activeRequest else {
                    return
                }

                do {
                    let response = try await session.translate(request.text)
                    bridge.finishActiveRequest(id: request.id, result: .success(response.targetText))
                } catch {
                    bridge.finishActiveRequest(id: request.id, result: .failure(error))
                }
            }
            .id(configurationID)
    }

    private func syncConfiguration(for request: TranslationRequest?) {
        guard let request else {
            configuration = nil
            return
        }

        configurationID = request.id
        configuration = TranslationSession.Configuration(
            source: request.source,
            target: request.target
        )
    }
}
