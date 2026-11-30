//
//  DictionarySettingsView.swift
//  STra
//
//  Dictionary management tab with priority ordering.
//

import AppKit
import SwiftUI

struct TTSServiceRow: View {
    let provider: TTSProvider
    let isSelected: Bool
    let latency: TTSLatencyTester.LatencyResult
    let onSelect: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            selectionButton(isSelected: isSelected, action: onSelect)

            providerIcon
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(provider.displayName)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            latencyView
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func selectionButton(isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Circle()
                .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: 1.5)
                .frame(width: 16, height: 16)
                .overlay {
                    if isSelected {
                        Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: 24, height: 24)
    }

    @ViewBuilder
    private var providerIcon: some View {
        switch provider {
        case .apple:
            Image(systemName: "apple.logo")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        case .youdao:
            Image("TTSYoudao")
                .resizable()
                .interpolation(.high)
        case .bing:
            Image("TTSBing")
                .resizable()
                .interpolation(.high)
        case .google:
            Image("TTSGoogle")
                .resizable()
                .interpolation(.high)
        case .baidu:
            Image("TTSBaidu")
                .resizable()
                .interpolation(.high)
        }
    }

    private var subtitleText: String {
        provider.description
    }

    @ViewBuilder
    private var latencyView: some View {
        switch latency {
        case .pending:
            Text("--")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 60, alignment: .trailing)
        case .testing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
                Text(L("Testing"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 60)
        case .offline:
            Text(L("Local"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.secondary.opacity(0.1))
                )
                .frame(width: 60)
        case .success(let ms):
            Text(formattedLatency(ms))
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(ms < 500 ? .green : (ms < 1000 ? .orange : .red))
                .frame(width: 60, alignment: .trailing)
        case .failed:
            Text(L("Failed"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.red)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.red.opacity(0.1))
                )
                .frame(width: 60)
        }
    }

    private func formattedLatency(_ ms: TimeInterval) -> String {
        if ms < 1000 {
            return String(format: "%.0f ms", ms)
        } else {
            return String(format: "%.1f s", ms / 1000)
        }
    }
}

struct DictionarySource: Identifiable, Codable, Equatable {
    let id: UUID
    let name: String
    let type: SourceType
    var isEnabled: Bool

    static func == (lhs: DictionarySource, rhs: DictionarySource) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.type == rhs.type && lhs.isEnabled == rhs.isEnabled
    }

    enum SourceType: String, Codable {
        case system
        case youdao
        case google
        case freeDictionaryAPI
    }

    var displayName: String {
        type.displayName
    }
}

extension DictionarySource.SourceType {
    var displayName: String {
        switch self {
        case .system:
            return L("System Dictionary")
        case .youdao:
            return L("Youdao Dictionary")
        case .google:
            return L("Google Dictionary")
        case .freeDictionaryAPI:
            return L("Free Dictionary API")
        }
    }

    var subtitle: String {
        switch self {
        case .system:
            return L("macOS built-in dictionary")
        case .youdao:
            return L("Web dictionary for Chinese, English, Japanese, Korean, and French")
        case .google:
            return L("Structured web dictionary data")
        case .freeDictionaryAPI:
            return L("Free English dictionary API")
        }
    }

    var isOnline: Bool {
        switch self {
        case .system:
            return false
        case .youdao, .google, .freeDictionaryAPI:
            return true
        }
    }

    var isExperimental: Bool {
        switch self {
        case .youdao, .google:
            return true
        case .system, .freeDictionaryAPI:
            return false
        }
    }

    var badges: [String] {
        var results: [String] = []
        if isOnline {
            results.append(L("Requires network"))
        }
        if isExperimental {
            results.append(L("Experimental"))
        }
        return results
    }
}

struct DictionarySettingsView: View {
    @EnvironmentObject var model: AppModel
    @State private var sources: [DictionarySource] = []
    @State private var sentenceSources: [SentenceTranslationSource] = []
    @StateObject private var ttsTester = TTSLatencyTester()
    @StateObject private var sentenceLatencyTester = SentenceLatencyTester()
    @State private var hasTestedTTS = false
    @State private var hasTestedSentence = false
    @State private var selectedTab: DictionaryTab = .dictionary
    var hidesScrollIndicator: Bool = false

    enum DictionaryTab: String, CaseIterable {
        case dictionary
        case sentence
        case wordPronunciation
        case sentencePronunciation
        case learning

        var title: String {
            switch self {
            case .dictionary: return L("Word")
            case .sentence: return L("Sentence")
            case .learning: return L("Learning")
            case .wordPronunciation: return L("Word Pronunciation")
            case .sentencePronunciation: return L("Sentence Pronunciation")
            }
        }

        var icon: String {
            switch self {
            case .dictionary: return "books.vertical"
            case .sentence: return "text.bubble"
            case .learning: return "graduationcap"
            case .wordPronunciation: return "speaker.wave.2"
            case .sentencePronunciation: return "megaphone"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            leftSidebar
                .frame(width: 190)

            Divider()

            rightContent
                .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            loadSources()
            loadSentenceSources()
            if !hasTestedTTS {
                hasTestedTTS = true
                Task { await ttsTester.testAllProviders() }
            }
            if !hasTestedSentence {
                hasTestedSentence = true
                Task {
                    await sentenceLatencyTester.testAll(
                        sources: sentenceSources,
                        configurations: model.settings.llmProviderConfigurations
                    )
                }
            }
        }
    }

    private var leftSidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            sidebarButton(for: .dictionary)
            sidebarButton(for: .sentence)
            Divider()
                .padding(.vertical, 4)
            sidebarButton(for: .wordPronunciation)
            sidebarButton(for: .sentencePronunciation)
            Divider()
                .padding(.vertical, 4)
            sidebarButton(for: .learning)
            Spacer()
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private func sidebarButton(for tab: DictionaryTab) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 14, weight: .medium))
                    .frame(width: 20)
                Text(tab.title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
    }

    @ViewBuilder
    private var rightContent: some View {
        GeometryReader { proxy in
            if selectedTab == .learning {
                learningSection
                    .padding()
                    .frame(
                        width: proxy.size.width,
                        height: proxy.size.height,
                        alignment: .topLeading
                    )
            } else {
                ScrollView {
                    nonLearningSection
                        .padding()
                        .frame(width: proxy.size.width, alignment: .topLeading)
                        .background(
                            ScrollViewScrollerConfigurator(
                                hidesVerticalScroller: hidesScrollIndicator
                            )
                        )
                }
                .scrollIndicators(hidesScrollIndicator ? .hidden : .automatic, axes: .vertical)
            }
        }
    }

    @ViewBuilder
    private var nonLearningSection: some View {
        switch selectedTab {
        case .dictionary:
            dictionarySection
        case .sentence:
            sentenceTranslationSection
        case .learning:
            EmptyView()
        case .wordPronunciation:
            wordPronunciationSection
        case .sentencePronunciation:
            sentencePronunciationSection
        }
    }

    private var dictionarySection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Dictionary Priority"))
                    .font(.headline)
                Text(L("Drag the handle to reorder lookup priority. The first enabled dictionary will be queried first."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.top)

            ReorderableVStack(items: $sources, content: { source, _ in
                IntegratedDictionaryRow(
                    source: source,
                    settings: model.settings,
                    systemDictionaryService: model.systemDictionaryService,
                    onToggle: { updateSources() }
                )
            }, onMove: moveSource)
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    private var wordPronunciationSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Word Pronunciation Service"))
                    .font(.headline)
                Text(L("Select TTS service for word pronunciation. Apple is offline, others require network."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal)
            .padding(.top)

            VStack(spacing: 6) {
                ForEach(TTSProvider.allCases) { provider in
                    TTSServiceRow(
                        provider: provider,
                        isSelected: model.settings.wordTTSProvider == provider,
                        latency: ttsTester.latencies[provider] ?? .pending,
                        onSelect: { model.settings.wordTTSProvider = provider }
                    )
                }
            }
            .padding(.horizontal)

            englishAccentSection(for: model.settings.wordTTSProvider)

            HStack {
                Spacer()
                Button {
                    Task { await ttsTester.testAllProviders() }
                } label: {
                    HStack(spacing: 6) {
                        if ttsTester.isTesting {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(L("Refresh Latency"))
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
                .disabled(ttsTester.isTesting)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    private var sentencePronunciationSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Sentence Pronunciation Service"))
                    .font(.headline)
                Text(L("Select TTS service for sentence pronunciation. Apple is offline, others require network."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal)
            .padding(.top)

            VStack(spacing: 6) {
                ForEach(TTSProvider.allCases) { provider in
                    TTSServiceRow(
                        provider: provider,
                        isSelected: model.settings.sentenceTTSProvider == provider,
                        latency: ttsTester.latencies[provider] ?? .pending,
                        onSelect: { model.settings.sentenceTTSProvider = provider }
                    )
                }
            }
            .padding(.horizontal)

            englishAccentSection(for: model.settings.sentenceTTSProvider)

            HStack {
                Spacer()
                Button {
                    Task { await ttsTester.testAllProviders() }
                } label: {
                    HStack(spacing: 6) {
                        if ttsTester.isTesting {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(L("Refresh Latency"))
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
                .disabled(ttsTester.isTesting)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    @ViewBuilder
    private func englishAccentSection(for provider: TTSProvider) -> some View {
        if provider != .apple && provider != .google {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(L("English Accent"))
                        .font(.system(size: 13))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { model.settings.englishAccent },
                        set: { newValue in
                            DispatchQueue.main.async {
                                model.settings.englishAccent = newValue
                            }
                        }
                    )) {
                        ForEach(EnglishAccent.allCases) { accent in
                            Text(accent.displayName).tag(accent)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(.quaternary, lineWidth: 0.5)
                )
                .padding(.horizontal)

                Text(L("Apple uses system voice and does not support accent selection"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal)
            }
        }
    }

    private var sentenceTranslationSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L("Sentence Translation"))
                    .font(.headline)
                Text(L("Drag to reorder service priority. Enabled services will be shown in the paragraph translation panel."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            .padding(.top)

            ReorderableVStack(items: $sentenceSources, content: { source, index in
                SentenceServiceRow(
                    source: source,
                    settings: model.settings,
                    latency: sentenceLatencyTester.latencies[source.wrappedValue.type] ?? .pending,
                    onToggle: { updateSentenceSources() },
                    onConfigurationChange: refreshSentenceLatencyState
                )
            }, onMove: moveSentenceSource)
            .padding(.horizontal)

            ImageTranslationSettingsSection(settings: model.settings)
                .padding(.horizontal)

            HStack {
                Spacer()
                Button {
                    Task {
                        await sentenceLatencyTester.testAll(
                            sources: sentenceSources,
                            configurations: model.settings.llmProviderConfigurations
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        if sentenceLatencyTester.isTesting {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11, weight: .medium))
                        }
                        Text(L("Refresh Latency"))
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
                .disabled(sentenceLatencyTester.isTesting)
            }
            .padding(.horizontal)
            .padding(.bottom)
        }
    }

    private var learningSection: some View {
        LearningSettingsView(
            modelContext: model.modelContext,
            hidesScrollIndicator: hidesScrollIndicator
        )
    }

    // MARK: - Private Helpers

    private func loadSources() {
        sources = model.settings.dictionarySources
    }

    private func loadSentenceSources() {
        sentenceSources = model.settings.sentenceTranslationSources
    }

    private func updateSources() {
        model.settings.dictionarySources = sources
    }

    private func updateSentenceSources() {
        model.settings.sentenceTranslationSources = sentenceSources
    }

    private func refreshSentenceLatencyState() {
        for source in sentenceSources where source.type.isLLMProvider {
            sentenceLatencyTester.latencies[source.type] = .pending
        }
    }

    private func moveSource(from indices: IndexSet, to offset: Int) {
        sources.move(fromOffsets: indices, toOffset: offset)
        updateSources()
    }

    private func moveSentenceSource(from indices: IndexSet, to offset: Int) {
        sentenceSources.move(fromOffsets: indices, toOffset: offset)
        updateSentenceSources()
    }
}

// MARK: - Reorderable VStack

struct ReorderableVStack<Content: View, Item: Identifiable & Equatable>: View {
    @Binding var items: [Item]
    @ViewBuilder let content: (Binding<Item>, Int) -> Content
    let onMove: (IndexSet, Int) -> Void
    @State private var draggingItem: Item?
    @State private var draggedIndex: Int?
    @State private var targetIndex: Int?
    @State private var itemFrames: [Int: CGRect] = [:]
    @State private var dragPosition: CGPoint?

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                ForEach(Array($items.enumerated()), id: \.element.id) { index, item in
                    ZStack(alignment: .top) {
                        content(item, index)
                            .opacity(draggedIndex == index ? 0.3 : 1)
                            .background(
                                GeometryReader { geo in
                                    Color.clear
                                        .preference(key: ItemFrameKey.self, value: [index: geo.frame(in: .named("reorderableContainer"))])
                                }
                            )

                        // Insertion indicator above current item
                        if let target = targetIndex, target == index, draggedIndex != index {
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(height: 2)
                                .shadow(color: Color.accentColor.opacity(0.5), radius: 2)
                                .offset(y: -5)
                        }

                        // Insertion indicator at the end (after last item)
                        if index == items.count - 1,
                           let target = targetIndex,
                           target == items.count,
                           draggedIndex != items.count - 1 {
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(height: 2)
                                .shadow(color: Color.accentColor.opacity(0.5), radius: 2)
                                .offset(y: geoHeight(for: index) - 3)
                        }
                    }
                    .contentShape(.rect)
                    .gesture(
                        DragGesture(minimumDistance: 5, coordinateSpace: .named("reorderableContainer"))
                            .onChanged { value in
                                if draggedIndex == nil {
                                    draggedIndex = index
                                    draggingItem = items[index]
                                    // Initialize drag position to item's center
                                    if let frame = itemFrames[index] {
                                        dragPosition = CGPoint(x: frame.midX, y: frame.midY)
                                    }
                                }

                                // Update drag position to follow mouse
                                dragPosition = value.location

                                // Calculate target index based on actual frame positions
                                let target = calculateTargetIndex(at: value.location)
                                if target != targetIndex {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        targetIndex = target
                                    }
                                }
                            }
                            .onEnded { _ in
                                if let from = draggedIndex, let to = targetIndex {
                                    let actualTo = to > from ? to : to
                                    if from != actualTo && from != actualTo - 1 {
                                        withAnimation(.spring(duration: 0.3)) {
                                            onMove(IndexSet([from]), actualTo)
                                        }
                                    }
                                }
                                draggingItem = nil
                                draggedIndex = nil
                                targetIndex = nil
                                dragPosition = nil
                            }
                    )
                }
            }
            .coordinateSpace(name: "reorderableContainer")
            .onPreferenceChange(ItemFrameKey.self) { frames in
                itemFrames = frames
            }

            // Floating dragged item that follows mouse
            if let draggedIndex = draggedIndex,
               let item = draggingItem,
               let position = dragPosition,
               let frame = itemFrames[draggedIndex] {
                content(Binding(
                    get: { item },
                    set: { _ in }
                ), draggedIndex)
                .frame(width: frame.width, height: frame.height)
                .position(x: position.x, y: position.y)
                .scaleEffect(1.03)
                .shadow(color: .black.opacity(0.15), radius: 12, x: 0, y: 4)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(Color.accentColor.opacity(0.6), lineWidth: 2)
                )
                .opacity(0.95)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.05), value: position)
            }
        }
    }

    private func geoHeight(for index: Int) -> CGFloat {
        itemFrames[index]?.height ?? 76
    }

    private func calculateTargetIndex(at point: CGPoint) -> Int {
        guard !itemFrames.isEmpty else { return 0 }

        let sortedFrames = itemFrames.sorted { $0.key < $1.key }

        // Handle before first item
        if let first = sortedFrames.first, point.y < first.value.midY {
            return first.key
        }

        // Handle between items
        for (i, frame) in sortedFrames {
            guard let next = sortedFrames.first(where: { $0.key > i }) else { continue }
            let midY = (frame.midY + next.value.midY) / 2
            if point.y >= frame.midY && point.y < midY {
                return next.key
            }
        }

        // Handle after last item
        if let last = sortedFrames.last {
            return last.key + 1
        }

        return 0
    }
}

struct ItemFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

struct ScrollViewScrollerConfigurator: NSViewRepresentable {
    let hidesVerticalScroller: Bool

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            guard let scrollView = nsView.enclosingScrollView ?? nsView.firstSuperview(of: NSScrollView.self) else {
                return
            }

            scrollView.scrollerStyle = .overlay
            scrollView.autohidesScrollers = true
            scrollView.hasHorizontalScroller = false
            scrollView.hasVerticalScroller = !hidesVerticalScroller
            scrollView.verticalScroller?.isHidden = hidesVerticalScroller
            scrollView.verticalScroller?.alphaValue = hidesVerticalScroller ? 0 : 1
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

}

extension NSView {
    func firstSuperview<T: NSView>(of type: T.Type) -> T? {
        var candidate = superview
        while let view = candidate {
            if let match = view as? T {
                return match
            }
            candidate = view.superview
        }
        return nil
    }
}

// MARK: - Integrated Dictionary Row

struct IntegratedDictionaryRow: View {
    @Binding var source: DictionarySource
    @ObservedObject var settings: SettingsStore
    let systemDictionaryService: SystemDictionaryService
    var onToggle: () -> Void

    private var dictionaryLocale: Locale {
        LocalizationManager.shared.currentLanguage.localeIdentifier.map(Locale.init(identifier:)) ?? .current
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Top: Drag handle + Icon + Name + Toggle (single row)
            HStack(spacing: 12) {
                // Drag handle (aligned with first row)
                Image(systemName: "line.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(width: 16)

                // Icon
                iconView
                    .frame(width: 24)

                // Name and description
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.displayName)
                        .font(.system(size: 13, weight: .medium))
                    Text(source.type.subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 6) {
                        if !source.type.badges.isEmpty {
                            ForEach(source.type.badges, id: \.self) { badge in
                                Text(badge)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule()
                                            .fill(Color.secondary.opacity(0.1))
                                    )
                            }
                        }
                    }
                }

                Spacer()

                // Toggle
                Toggle("", isOn: $source.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .onChange(of: source.isEnabled) { _, _ in
                        onToggle()
                    }
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())

            if source.type == .system {
                Divider()
                    .padding(.vertical, 8)
                    .padding(.leading, 52)

                SystemDictionarySelection(settings: settings, service: systemDictionaryService, isEnabled: source.isEnabled)
                    .padding(.leading, 52)
            } else if source.type == .youdao {
                Divider()
                    .padding(.vertical, 8)
                    .padding(.leading, 52)

                YoudaoChineseTargetSelection(settings: settings)
                    .padding(.leading, 52)
                    .disabled(!source.isEnabled)
            } else if source.type == .google {
                Divider()
                    .padding(.vertical, 8)
                    .padding(.leading, 52)

                Picker(L("Google Dictionary Target Language"), selection: $settings.googleDictionaryTarget) {
                    Text(L("Select a target language")).tag(nil as GoogleDictionaryLanguage?)
                    ForEach(GoogleDictionaryLanguage.allCases, id: \.self) { language in
                        Text(language.label(locale: dictionaryLocale)).tag(Optional(language))
                    }
                }
                .padding(.leading, 52)
                .disabled(!source.isEnabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.quaternary, lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private var iconView: some View {
        switch source.type {
        case .system:
            Image(systemName: "text.book.closed")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
        case .youdao:
            Image(systemName: "character.book.closed")
                .font(.system(size: 16))
                .foregroundStyle(.orange)
        case .google:
            Image(systemName: "globe")
                .font(.system(size: 16))
                .foregroundStyle(.blue)
        case .freeDictionaryAPI:
            Image(systemName: "books.vertical")
                .font(.system(size: 16))
                .foregroundStyle(.green)
        }
    }
}

private struct SystemDictionarySelection: View {
    @ObservedObject var settings: SettingsStore
    let service: SystemDictionaryService
    let isEnabled: Bool

    @State private var dictionaries: [SystemDictionary]?
    @State private var hasLoaded = false
    @State private var refreshID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let dictionaries {
                if dictionaries.isEmpty {
                    status("No installed system dictionaries with language information.")
                } else {
                    status("Select the system dictionaries to search for selected text and OCR words.")
                    ForEach(dictionaries) { dictionary in
                        Toggle(isOn: selection(for: dictionary.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dictionary.name)
                                Text(languageNames(for: dictionary))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(!isEnabled)
                    }
                }
            } else if hasLoaded {
                status("System dictionary selection is unavailable on this Mac.")
            } else {
                ProgressView()
                    .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: refreshID) {
            let catalog = await service.catalog()
            guard !Task.isCancelled else { return }
            dictionaries = catalog
            hasLoaded = true
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshID = UUID()
        }
    }

    private func status(_ key: String) -> some View {
        Text(L(key))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func selection(for id: String) -> Binding<Bool> {
        Binding(
            get: { settings.selectedSystemDictionaryIDs.contains(id) },
            set: { isSelected in
                if isSelected {
                    settings.selectedSystemDictionaryIDs.insert(id)
                } else {
                    settings.selectedSystemDictionaryIDs.remove(id)
                }
            }
        )
    }

    private func languageNames(for dictionary: SystemDictionary) -> String {
        let locale = LocalizationManager.shared.currentLanguage.localeIdentifier.map(Locale.init(identifier:)) ?? .current
        return dictionary.sourceLanguages.map { locale.localizedString(forIdentifier: $0) ?? $0 }.joined(separator: " · ")
    }
}

private struct YoudaoChineseTargetSelection: View {
    @ObservedObject var settings: SettingsStore

    var body: some View {
        let locale = LocalizationManager.shared.currentLanguage.localeIdentifier.map(Locale.init(identifier:)) ?? .current
        VStack(alignment: .leading, spacing: 8) {
            Text(L("Youdao lookup targets for Chinese words"))
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(YoudaoDictionaryRoute.Mode.allCases, id: \.self) { mode in
                Toggle(
                    locale.localizedString(forLanguageCode: mode.language) ?? mode.language,
                    isOn: Binding(
                        get: { settings.youdaoChineseTargets.contains(mode) },
                        set: { selected in
                            if selected {
                                settings.youdaoChineseTargets.insert(mode)
                            } else {
                                settings.youdaoChineseTargets.remove(mode)
                            }
                        }
                    )
                )
                .toggleStyle(.checkbox)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
