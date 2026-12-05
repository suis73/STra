//
//  SettingsWindowView.swift
//  STra
//
//  Settings window with tabbed interface (General, Dictionary, About).
//

import AppKit
import SwiftUI
import Translation

enum SettingsTab: String, CaseIterable {
    case general = "General"
    case service = "Service"
    case system = "System"
    case about = "About"
}

extension Notification.Name {
    static let switchSettingsTab = Notification.Name("switchSettingsTab")
}

enum SettingsWindowLayout {
    static let defaultContentWidth: CGFloat = 400
    static let aboutContentWidth: CGFloat = 370
    static let dictionaryContentWidth: CGFloat = 650
    static let generalContentHeight: CGFloat = 650
    static let dictionaryContentHeight: CGFloat = 550
    static let systemContentHeight: CGFloat = 360
    static let aboutContentHeight: CGFloat = 230
    static let outerPadding: CGFloat = 16
    static let animationDuration: TimeInterval = 0.24

    static func contentWidth(for tab: SettingsTab) -> CGFloat {
        switch tab {
        case .service:
            return dictionaryContentWidth
        case .about:
            return aboutContentWidth
        default:
            return defaultContentWidth
        }
    }

    static func contentHeight(for tab: SettingsTab) -> CGFloat {
        switch tab {
        case .general:
            return generalContentHeight
        case .service:
            return dictionaryContentHeight
        case .system:
            return systemContentHeight
        case .about:
            return aboutContentHeight
        }
    }

    static func windowContentSize(for tab: SettingsTab) -> CGSize {
        CGSize(
            width: contentWidth(for: tab) + (outerPadding * 2),
            height: contentHeight(for: tab) + (outerPadding * 2)
        )
    }
}

struct SettingsWindowView: View {
    @State private var selectedTab: SettingsTab
    @State private var languageRefreshToken = UUID()
    @State private var hidesTabScrollIndicator = false
    @State private var scrollIndicatorResetWorkItem: DispatchWorkItem?
    @State private var window: NSWindow?
    var initialTab: SettingsTab = .general

    init(initialTab: SettingsTab = .general) {
        self.initialTab = initialTab
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            GeneralSettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("General"), systemImage: "gear")
                }
                .tag(SettingsTab.general)

            DictionarySettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("Service"), systemImage: "square.grid.2x2")
                }
                .tag(SettingsTab.service)

            SystemSettingsView(
                hidesScrollIndicator: hidesTabScrollIndicator
            )
                .tabItem {
                    Label(L("System"), systemImage: "gearshape.2")
                }
                .tag(SettingsTab.system)

            AboutSettingsView()
                .tabItem {
                    Label(L("About"), systemImage: "info.circle")
                }
                .tag(SettingsTab.about)
        }
        .background(
            SettingsWindowAccessor(window: $window)
        )
        .onReceive(NotificationCenter.default.publisher(for: .switchSettingsTab)) { notification in
            if let tab = notification.object as? SettingsTab {
                selectedTab = tab
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .languageChanged)) { _ in
            // Force refresh when language changes
            languageRefreshToken = UUID()
        }
        .onAppear {
            updateTabScrollIndicator(for: selectedTab, animated: false)
            resizeWindow(for: selectedTab, animated: false)
        }
        .onChange(of: selectedTab) { _, newValue in
            updateTabScrollIndicator(for: newValue, animated: true)
            resizeWindow(for: newValue, animated: true)
        }
        .onDisappear {
            scrollIndicatorResetWorkItem?.cancel()
        }
        .id(languageRefreshToken)
        .frame(
            width: SettingsWindowLayout.contentWidth(for: selectedTab),
            height: SettingsWindowLayout.contentHeight(for: selectedTab)
        )
        .padding(SettingsWindowLayout.outerPadding)
    }

    private func resizeWindow(for tab: SettingsTab, animated: Bool) {
        guard let window else { return }

        let targetContentSize = SettingsWindowLayout.windowContentSize(for: tab)
        var targetFrame = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: targetContentSize)
        )
        let currentFrame = window.frame

        // Center horizontally when width changes
        targetFrame.origin.x = currentFrame.midX - targetFrame.width / 2
        // Anchor to top edge
        targetFrame.origin.y = currentFrame.maxY - targetFrame.height

        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SettingsWindowLayout.animationDuration
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                context.allowsImplicitAnimation = true
                window.animator().setFrame(targetFrame, display: true)
            }
        } else {
            window.setFrame(targetFrame, display: true)
        }
    }

    private func updateTabScrollIndicator(for tab: SettingsTab, animated: Bool) {
        scrollIndicatorResetWorkItem?.cancel()
        scrollIndicatorResetWorkItem = nil

        guard animated else {
            hidesTabScrollIndicator = false
            return
        }

        hidesTabScrollIndicator = true

        let workItem = DispatchWorkItem {
            hidesTabScrollIndicator = false
            scrollIndicatorResetWorkItem = nil
        }
        scrollIndicatorResetWorkItem = workItem

        DispatchQueue.main.asyncAfter(
            deadline: .now() + SettingsWindowLayout.animationDuration,
            execute: workItem
        )
    }
}

private struct SettingsWindowAccessor: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            window = view.window
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            window = nsView.window
        }
    }
}

// MARK: - General Settings Tab

struct GeneralSettingsView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var localizationManager = LocalizationManager.shared
    @State private var appeared = false
    @State private var window: NSWindow?
    var hidesScrollIndicator: Bool = false

    private var hasAnyTranslationCapability: Bool {
        model.permissions.status.accessibility
            && (model.permissions.status.screenRecording || model.settings.selectedTextTranslationEnabled)
    }

    @available(macOS 15.0, *)
    private var targetLanguageReady: Bool {
        requiredLanguagePairs.allSatisfy { pair in
            if pair.isSameLanguage {
                return true
            }
            return model.languagePackManager?.getStatus(
                from: pair.sourceIdentifier,
                to: pair.targetIdentifier
            ) == .installed
        }
    }

    @available(macOS 15.0, *)
    private var requiredLanguagePairs: [LookupLanguagePair] {
        model.requiredLanguagePairsForCurrentSettings()
    }

    @available(macOS 15.0, *)
    private func refreshLanguageStatuses() async {
        guard let manager = model.languagePackManager else { return }
        for pair in requiredLanguagePairs where !pair.isSameLanguage {
            _ = await manager.checkLanguagePair(from: pair.sourceIdentifier, to: pair.targetIdentifier)
        }
    }

    private var allReady: Bool {
        if #available(macOS 15.0, *) {
            return hasAnyTranslationCapability && targetLanguageReady
        }
        return hasAnyTranslationCapability
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                // Permissions Section
                VStack(spacing: 0) {
                    GeneralPermissionRow(
                        icon: "rectangle.dashed.badge.record",
                        title: L("Screen Recording"),
                        isGranted: model.permissions.status.screenRecording,
                        action: { model.permissions.requestAndOpenScreenRecording() }
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    GeneralPermissionRow(
                        icon: "figure.wave",
                        title: L("Accessibility"),
                        isGranted: model.permissions.status.accessibility,
                        action: { model.permissions.requestAndOpenAccessibility() }
                    )
                }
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

                // Settings Section
                VStack(spacing: 0) {
                    HotkeyRecorder()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    if #available(macOS 15.0, *) {
                        GeneralTranslationLanguageRow(
                            targetLanguage: $model.settings.targetLanguage,
                            sourceLanguage: $model.settings.sourceLanguage
                        )

                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.5)

                        ToggleRow(
                            title: L("Bidirectional Translation"),
                            subtitle: model.settings.sourceLanguage == LookupLanguagePair.automaticSourceIdentifier
                                ? L("Auto always translates into the target language")
                                : L("Automatically reverse direction when text matches the target language"),
                            isOn: $model.settings.bidirectionalTranslationEnabled
                        )
                        .disabled(model.settings.sourceLanguage == LookupLanguagePair.automaticSourceIdentifier)
                        .onChange(of: model.settings.bidirectionalTranslationEnabled) { _, _ in
                            Task { @MainActor in
                                await refreshLanguageStatuses()
                            }
                        }

                        Divider()
                            .padding(.horizontal, 14)
                            .opacity(0.5)
                    }

                    OCRPreferredLanguagesRow(selection: $model.settings.ocrPreferredLanguages)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Pronunciation"))
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(.primary)
                            Text(L("Audio playback after translation"))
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
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Copy to Clipboard"))
                                .font(.system(size: 13, weight: .regular))
                                .foregroundStyle(.primary)
                            Text(L("Auto-copy original text after translation"))
                                .font(.system(size: 11, weight: .regular))
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Text(L("Word"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(model.settings.copyWord ? Color.accentColor : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(model.settings.copyWord ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(model.settings.copyWord ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2), lineWidth: 1)
                                )
                                .onTapGesture {
                                    model.settings.copyWord.toggle()
                                }

                            Text(L("Sentence"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(model.settings.copySentence ? Color.accentColor : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(model.settings.copySentence ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.08))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(model.settings.copySentence ? Color.accentColor.opacity(0.5) : Color.secondary.opacity(0.2), lineWidth: 1)
                                )
                                .onTapGesture {
                                    model.settings.copySentence.toggle()
                                }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Clipboard Fallback"),
                        subtitle: L("Use Cmd+C to get selected text when accessibility fails (for WeChat, Telegram, etc.)"),
                        isOn: $model.settings.selectedTextClipboardFallback
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Hide Original Text"),
                        subtitle: L("Only show translated text in sentence overlays"),
                        isOn: $model.settings.hideOriginalTextInSentenceOverlay
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    SentenceTranslationPresentationModePickerRow(
                        mode: $model.settings.sentenceTranslationPresentationMode
                    )
                }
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

                // Status
                HStack(spacing: 12) {
                    if allReady {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.green)
                            Text(L("Ready to translate"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }

                    Spacer()
                }
            }
            .padding()
            .background(
                ScrollViewScrollerConfigurator(
                    hidesVerticalScroller: hidesScrollIndicator
                )
            )
        }
        .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
        .background(Color(nsColor: .windowBackgroundColor))
        .background(SettingsWindowAccessor(window: $window))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard let activatedWindow = notification.object as? NSWindow, activatedWindow === window else { return }
            model.refreshLanguageAvailabilityAfterActivation()
            model.permissions.refreshStatus()
        }
        .onAppear {
            model.refreshLanguageAvailabilityAfterActivation()
            Task { @MainActor in
                await model.permissions.refreshStatusAsync()
            }
        }
    }
}

// MARK: - Helper Views

struct GeneralPermissionRow: View {
    let icon: String
    let title: String
    var subtitle: String? = nil
    let isGranted: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isGranted ? .green : .secondary)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.primary)
                    if let subtitle = subtitle {
                        Text(subtitle)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(.tertiary)
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    Circle()
                        .fill(isGranted ? Color.green : Color.orange)
                        .frame(width: 6, height: 6)
                        .shadow(color: isGranted ? .green.opacity(0.5) : .orange.opacity(0.5), radius: 3)

                    Text(isGranted ? L("Granted") : L("Required"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(isGranted ? .green : .orange)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isGranted ? Color.green.opacity(0.1) : Color.orange.opacity(0.1))
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.25), value: isGranted)
    }
}

struct ToggleRow: View {
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct SentenceTranslationPresentationModePickerRow: View {
    @Binding var mode: SentenceTranslationPresentationMode

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Sentence Display"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(L("Choose how sentence translations are shown"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Picker("", selection: $mode) {
                ForEach(SentenceTranslationPresentationMode.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .frame(width: 180, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

private struct OCRPreferredLanguagesRow: View {
    @Binding var selection: [String]
    @State private var supported: [String]?

    private var unselected: [String] {
        (supported ?? []).filter { !selection.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("OCR Preferred Languages"))
                        .font(.system(size: 13))
                    Text(L("Vision detects languages automatically. The list sets their priority."))
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Menu(L("Add OCR Language")) {
                    ForEach(unselected, id: \.self) { language in
                        Button(languageName(language)) { selection.append(language) }
                    }
                }
                .fixedSize()
                .disabled(unselected.isEmpty)
            }

            if supported?.isEmpty == true {
                Text(L("OCR languages are unavailable."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(Array(selection.enumerated()), id: \.element) { index, language in
                HStack(spacing: 8) {
                    Text("\(index + 1). \(languageName(language))")
                    Spacer()
                    Button {
                        selection.swapAt(index, index - 1)
                    } label: {
                        Image(systemName: "chevron.up")
                    }
                    .disabled(index == 0)
                    .accessibilityLabel(L("Move OCR Language Up"))
                    .help(L("Move OCR Language Up"))
                    Button {
                        selection.swapAt(index, index + 1)
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .disabled(index == selection.count - 1)
                    .accessibilityLabel(L("Move OCR Language Down"))
                    .help(L("Move OCR Language Down"))
                    Button {
                        selection.remove(at: index)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(L("Remove"))
                    .help(L("Remove"))
                }
                .font(.system(size: 12))
                .controlSize(.small)
            }
        }
        .task {
            guard supported == nil else { return }
            let languages = await Task.detached(priority: .utility) {
                (try? OCRRecognitionExecutor.supportedLanguages(for: .accurate)) ?? []
            }.value
            supported = languages.sorted {
                languageName($0).localizedStandardCompare(languageName($1)) == .orderedAscending
            }
        }
    }

    private func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }
}

@available(macOS 15.0, *)
struct GeneralTranslationLanguageRow: View {
    @Binding var targetLanguage: String
    @Binding var sourceLanguage: String
    @EnvironmentObject var model: AppModel
    @State private var showingUnavailableAlert = false
    @State private var alertLanguageIdentifier = ""
    @State private var alertDownloadStatus = LanguagePackManager.DownloadStatus.unknown
    @State private var selectionTask: Task<Void, Never>?
    @State private var settingsOpened: Bool?

    private let commonLanguages: [(id: String, name: String)] = [
        ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"),
        ("ja", "日本語"), ("ko", "한국어"), ("fr", "Français"), ("de", "Deutsch"),
        ("es", "Español"), ("it", "Italiano"), ("pt", "Português"), ("ru", "Русский"),
        ("ar", "العربية"), ("th", "ไทย"), ("vi", "Tiếng Việt"),
    ]

    private enum LanguageRole { case source, target }

    private var probeKey: String {
        "\(sourceLanguage)->\(targetLanguage)|\(model.settings.bidirectionalTranslationEnabled)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            languagePicker(for: .source)
            languagePicker(for: .target)

            Divider().opacity(0.5)
            HStack {
                Text(L("macOS Native Translation"))
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Button(L("Manage Language Packs")) { openTranslationSettings() }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
            }
            if sourceLanguage == LookupLanguagePair.automaticSourceIdentifier {
                Text(L("Support is checked after detecting the source language"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if sourceLanguage == targetLanguage {
                Text(L("Same language: original text is shown"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.requiredLanguagePairsForCurrentSettings(), id: \.key) { pair in
                    HStack(alignment: .firstTextBaseline) {
                        Text(verbatim: "\(languageName(for: pair.sourceIdentifier)) → \(languageName(for: pair.targetIdentifier))")
                        Spacer()
                        Text(pairSupportText(pair))
                            .foregroundStyle(pairStatus(pair) == .unsupported ? Color.orange : Color.secondary)
                    }
                    .font(.system(size: 11))
                }
            }
            Text(L("Menu symbols show traditional language pack downloads, not translation pair support."))
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
            if let settingsOpened {
                Text(settingsOpened ? settingsInstructions : L("Could not open System Settings.") + " " + settingsInstructions)
                    .font(.system(size: 11))
                    .foregroundStyle(settingsOpened ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .onChange(of: sourceLanguage) { _, _ in checkSelectedLanguage(for: .source) }
        .onChange(of: targetLanguage) { _, _ in checkSelectedLanguage(for: .target) }
        .task(id: probeKey) {
            for pair in model.requiredLanguagePairsForCurrentSettings() where !pair.isSameLanguage {
                guard !Task.isCancelled else { return }
                _ = await model.refreshLanguageAvailabilityStatus(from: pair.sourceIdentifier, to: pair.targetIdentifier)
            }
            guard !Task.isCancelled else { return }
            await model.languagePackManager?.refreshDownloadStatuses(for: commonLanguages.map(\.id))
        }
        .onDisappear { selectionTask?.cancel() }
        .alert(alertDownloadStatus == .notInstalled ? L("Language Pack Required") : L("Language Pack Status"),
               isPresented: $showingUnavailableAlert) {
            Button(L("Open Settings")) { openTranslationSettings() }
            Button(L("Cancel"), role: .cancel) { }
        } message: {
            Text(alertMessage)
        }
    }

    private func languagePicker(for role: LanguageRole) -> some View {
        HStack(spacing: 12) {
            Text(role == .source ? L("Source Language") : L("Target Language"))
                .font(.system(size: 13))
            Spacer()
            languageStatusIcon(for: role)
            Picker("", selection: role == .source ? $sourceLanguage : $targetLanguage) {
                if role == .source {
                    Text(L("Detect Automatically")).tag(LookupLanguagePair.automaticSourceIdentifier)
                }
                ForEach(commonLanguages, id: \.id) { language in
                    Text(verbatim: "\(downloadStatus(language.id).symbol) \(language.name)")
                        .tag(language.id)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .accessibilityLabel(role == .source ? L("Source Language") : L("Target Language"))
        }
    }

    @ViewBuilder
    private func languageStatusIcon(for role: LanguageRole) -> some View {
        let identifier = role == .source ? sourceLanguage : targetLanguage
        let status = downloadStatus(identifier)
        if identifier == LookupLanguagePair.automaticSourceIdentifier {
            Image(systemName: "sparkles").foregroundStyle(.secondary).help(L("Detect Automatically"))
        } else if model.languagePackManager?.isCheckingDownloads == true {
            ProgressView().controlSize(.small).scaleEffect(0.7)
        } else if status == .installed {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .help(status.description)
                .accessibilityLabel(status.description)
        } else {
            Button { checkSelectedLanguage(for: role) } label: {
                Image(systemName: status == .notInstalled ? "xmark.circle.fill" : "questionmark.circle")
                    .foregroundStyle(status == .notInstalled ? Color.orange : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(status.description)
            .accessibilityLabel(status.description)
        }
    }

    private func downloadStatus(_ identifier: String) -> LanguagePackManager.DownloadStatus {
        model.languagePackManager?.downloadStatus(for: identifier) ?? .unknown
    }

    private func checkSelectedLanguage(for role: LanguageRole) {
        selectionTask?.cancel()
        showingUnavailableAlert = false
        let identifier = role == .source ? sourceLanguage : targetLanguage
        guard identifier != LookupLanguagePair.automaticSourceIdentifier else { return }
        selectionTask = Task { @MainActor in
            await model.languagePackManager?.refreshDownloadStatuses(for: commonLanguages.map(\.id))
            guard !Task.isCancelled,
                  identifier == (role == .source ? sourceLanguage : targetLanguage) else { return }
            let status = downloadStatus(identifier)
            guard status != .installed else { return }
            alertLanguageIdentifier = identifier
            alertDownloadStatus = status
            showingUnavailableAlert = true
        }
    }

    private var alertMessage: String {
        let name = languageName(for: alertLanguageIdentifier)
        let message = alertDownloadStatus == .notInstalled
            ? L("The %@ language pack is not downloaded. This only affects traditional macOS translation models.", name)
            : L("The download status for %@ could not be confirmed. Check the language in System Settings.", name)
        return message + "\n\n" + settingsInstructions
    }

    private var settingsInstructions: String {
        L("System Settings > General > Language & Region > Translation Languages. If the download screen does not appear, click Translation Languages.")
    }

    private func openTranslationSettings() {
        settingsOpened = model.languagePackManager?.openTranslationSettings() ?? false
    }

    private func pairStatus(_ pair: LookupLanguagePair) -> LanguageAvailability.Status? {
        model.languagePackManager?.getStatus(from: pair.sourceIdentifier, to: pair.targetIdentifier)
    }

    private func pairSupportText(_ pair: LookupLanguagePair) -> String {
        switch pairStatus(pair) {
        case .installed?, .supported?: return L("Translation pair supported")
        case .unsupported?: return L("Translation pair unsupported")
        default: return L("Checking translation support…")
        }
    }

    private func languageName(for identifier: String) -> String {
        commonLanguages.first(where: { $0.id == identifier })?.name ?? identifier
    }
}

// MARK: - App Language Picker

struct AppLanguagePickerRow: View {
    @Binding var language: AppLanguage

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("App Language"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(L("Change the display language of the app"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("", selection: $language) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - System Settings View

struct SystemSettingsView: View {
    @EnvironmentObject var model: AppModel
    var hidesScrollIndicator: Bool = false

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 0) {
                    ToggleRow(
                        title: L("Launch at Login"),
                        subtitle: L("Start automatically when you log in"),
                        isOn: $model.settings.launchAtLogin
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Show Menu Bar Icon"),
                        subtitle: L("Display app icon in the status bar"),
                        isOn: $model.settings.showMenuBarIcon
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    MenuBarIconStylePickerRow(
                        style: $model.settings.menuBarIconStyle
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    ToggleRow(
                        title: L("Show Dock Icon"),
                        subtitle: L("Display app icon in the Dock"),
                        isOn: $model.settings.showDockIcon
                    )

                    Divider()
                        .padding(.horizontal, 14)
                        .opacity(0.5)

                    AppLanguagePickerRow(
                        language: $model.settings.appLanguage
                    )
                }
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
            .padding()
            .background(
                ScrollViewScrollerConfigurator(
                    hidesVerticalScroller: hidesScrollIndicator
                )
            )
        }
        .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

struct MenuBarIconStylePickerRow: View {
    @Binding var style: MenuBarIconStyle

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Menu Bar Icon Style"))
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.primary)
                Text(L("Choose automatic, black, or white status bar icon rendering"))
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Picker("", selection: $style) {
                ForEach(MenuBarIconStyle.allCases) { iconStyle in
                    Text(iconStyle.displayName).tag(iconStyle)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .tint(.accentColor)
            .frame(width: 112, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
