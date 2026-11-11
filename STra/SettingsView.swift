import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // MARK: - General
                SettingsSectionCard(
                    title: L("General"),
                    icon: "gear"
                ) {
                    VStack(spacing: 14) {
                        // App Language Selector
                        LanguageSelectorRow(
                            title: L("App Language"),
                            subtitle: L("Change the display language of the app"),
                            selection: $model.settings.appLanguage
                        )

                        Divider()
                            .opacity(0.5)

                        SettingsToggleRow(
                            title: L("Launch at login"),
                            subtitle: L("Start automatically when you log in"),
                            isOn: $model.settings.launchAtLogin
                        )
                    }
                }

                // MARK: - Shortcuts
                SettingsSectionCard(
                    title: L("Shortcuts"),
                    icon: "keyboard"
                ) {
                    SettingsRowView {
                        HotkeyRecorder()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                // MARK: - Translation
                SettingsSectionCard(
                    title: L("Translation"),
                    icon: "character.book.closed"
                ) {
                    VStack(spacing: 14) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("Pronunciation"))
                                    .font(.system(size: 13, weight: .regular))
                                    .foregroundStyle(.primary)
                                Text(L("Auto-play after translation"))
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
Text(L("Word"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(model.settings.playWordPronunciation ? Color.accentColor : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(model.settings.playWordPronunciation ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(model.settings.playWordPronunciation ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2), lineWidth: 1)
                                )
                                .onTapGesture {
                                    model.settings.playWordPronunciation.toggle()
                                }

                            Text(L("Sentence"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(model.settings.playSentencePronunciation ? Color.accentColor : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(model.settings.playSentencePronunciation ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(model.settings.playSentencePronunciation ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2), lineWidth: 1)
                                )
                                .onTapGesture {
                                    model.settings.playSentencePronunciation.toggle()
                                }
                            }
                        }
                    }
                }

                // MARK: - Permissions
                SettingsSectionCard(
                    title: L("Permissions"),
                    icon: "lock.shield"
                ) {
                    VStack(spacing: 14) {
                        PermissionRow(
                            title: L("Screen Recording"),
                            isGranted: model.permissions.status.screenRecording,
                            actionTitle: L("Open Settings"),
                            action: { model.permissions.requestAndOpenScreenRecording() }
                        )

                        Divider()
                            .opacity(0.5)

                        PermissionRow(
                            title: L("Input Monitoring"),
                            isGranted: model.permissions.status.inputMonitoring,
                            actionTitle: L("Open Settings"),
                            action: { model.permissions.requestAndOpenInputMonitoring() }
                        )

                        Divider()
                            .opacity(0.5)

                        HStack {
                            Spacer()
                            Button {
                                Task { await model.permissions.refreshStatusAsync() }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 11, weight: .medium))
                                    Text(L("Refresh Status"))
                                        .font(.system(size: 12, weight: .medium))
                                }
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(.quaternary)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                    }
                }
            }
            .padding(24)
        }
        .frame(width: 480)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            Task { await model.permissions.refreshStatusAsync() }
        }
    }
}

struct SettingsSectionCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .tracking(0.5)
            }

            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.background)
                .shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
                .shadow(color: .black.opacity(0.02), radius: 1, x: 0, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }
}

struct SettingsRowView<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 12) {
            content
        }
        .font(.system(size: 13))
    }
}

struct HotkeyRecorder: View {
    @EnvironmentObject private var model: AppModel
    @State private var monitor: Any?
    @State private var recording: HotkeyAction?
    @State private var hasConflict = false
    @State private var pendingModifier: SingleKey?
    @State private var pendingKey: HotkeyBinding?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            shortcutRow(L("Lookup Shortcut"), action: .lookup, binding: model.settings.hotkey)
            shortcutRow(L("Region Shortcut"), action: .region, binding: model.settings.regionHotkey)
            if hasConflict {
                Text(L("Choose a different shortcut for each action."))
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear { stopRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
            stopRecording()
        }
    }

    private func shortcutRow(_ title: String, action: HotkeyAction, binding: HotkeyBinding?) -> some View {
        let value = recording == action ? L("Press a shortcut…") : binding?.title ?? L("Not Assigned")
        return HStack {
            Text(title)
            Spacer()
            Button(value) {
                let wasRecording = recording == action
                stopRecording()
                if !wasRecording { startRecording(action) }
            }
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .help(L("Click to record a shortcut"))
        }
    }

    private func startRecording(_ action: HotkeyAction) {
        recording = action
        hasConflict = false
        model.setHotkeyRecording(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { event in
            switch event.type {
            case .keyDown:
                guard !event.isARepeat, pendingKey == nil else { return nil }
                let modifiers = HotkeyModifiers.normalized(event.modifierFlags)
                if event.keyCode == 53 && modifiers.isEmpty {
                    stopRecording()
                } else {
                    pendingKey = .key(code: event.keyCode, modifiers: modifiers.rawValue)
                }
            case .keyUp:
                if let pendingKey, case .key(let code, _) = pendingKey, event.keyCode == code {
                    save(pendingKey)
                }
            case .flagsChanged:
                if pendingKey == nil { recordModifier(from: event) }
            default:
                return event
            }
            return nil
        }
        if monitor == nil {
            stopRecording()
        }
    }

    private func recordModifier(from event: NSEvent) {
        guard let key = SingleKey.allCases.first(where: { SingleKeyMapping.keyCode(for: $0) == event.keyCode })
        else { return }
        let flags = event.modifierFlags
        if !SingleKeyMapping.isStandalone(key, in: flags) {
            pendingModifier = nil
        } else if SingleKeyMapping.isPressed(key, in: flags) {
            pendingModifier = key
        } else if pendingModifier == key {
            save(.modifier(key))
        }
    }

    private func save(_ binding: HotkeyBinding) {
        guard let recording else { return }
        switch recording {
        case .lookup:
            hasConflict = binding == model.settings.regionHotkey
            if !hasConflict { model.settings.hotkey = binding }
        case .region:
            hasConflict = binding == model.settings.hotkey
            if !hasConflict { model.settings.regionHotkey = binding }
        }
        stopRecording()
    }

    private func stopRecording() {
        guard recording != nil else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        pendingModifier = nil
        pendingKey = nil
        model.setHotkeyRecording(false)
    }
}

struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

struct PermissionRow: View {
    let title: String
    let isGranted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isGranted ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                    .shadow(color: isGranted ? .green.opacity(0.4) : .orange.opacity(0.4), radius: 3, x: 0, y: 0)
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
            }
            Spacer()
            Text(isGranted ? L("Granted") : L("Not granted"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isGranted ? .green : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(isGranted ? Color.green.opacity(0.1) : Color.secondary.opacity(0.1))
                )
            if !isGranted {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isGranted)
    }
}

// MARK: - Language Selector Row

struct LanguageSelectorRow: View {
    let title: String
    let subtitle: String
    @Binding var selection: AppLanguage
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Menu {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        selection = language
                    } label: {
                        HStack {
                            Text(language.displayName)
                                .font(.system(size: 13))
                            if selection == language {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(selection.displayName)
                        .font(.system(size: 12, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.quaternary.opacity(isHovering ? 0.7 : 0.5))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(.quaternary.opacity(0.5), lineWidth: 0.5)
                )
            }
            .menuStyle(.borderlessButton)
            .frame(width: 140)
            .onHover { hovering in
                isHovering = hovering
            }
        }
    }
}
