import SwiftUI

struct CredentialEditingState {
    enum Failure: Equatable {
        case read
        case save
    }

    var text = ""
    private(set) var isEditing = false
    private(set) var failure: Failure?

    mutating func beginEditing(load: () throws -> String?) {
        guard !isEditing else { return }
        do {
            text = try load() ?? ""
            failure = nil
            isEditing = true
        } catch {
            text = ""
            failure = .read
        }
    }

    @discardableResult
    mutating func save(using write: (String) -> Bool) -> Bool {
        guard isEditing else { return false }
        guard write(text) else {
            failure = .save
            return false
        }
        cancel()
        return true
    }

    mutating func cancel() {
        text = ""
        isEditing = false
        failure = nil
    }
}

struct CredentialEditor: View {
    @Binding var state: CredentialEditingState
    let placeholder: String
    let load: () throws -> String?
    let write: (String) -> Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if state.isEditing {
                HStack {
                    SecureField(placeholder, text: $state.text)
                    Button(L("Save")) {
                        state.save(using: write)
                    }
                    Button(L("Cancel")) {
                        state.cancel()
                    }
                }
            } else {
                Button(L("Edit Credentials")) {
                    state.beginEditing(load: load)
                }
            }

            if let failure = state.failure {
                Text(L(failure == .read ? "Could not read credentials." : "Could not save credentials."))
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .controlSize(.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear {
            state.cancel()
        }
    }
}
