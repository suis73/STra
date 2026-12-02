//
//  STraApp.swift
//  STra
//
//
import AppKit
import Combine
import SwiftUI
import SwiftData
import Translation
import os.log

@main
struct STraApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    NSApp.sendAction(#selector(AppDelegate.openSettingsWindow), to: nil, from: nil)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private static let logger = Logger(subsystem: "com.suis.stra", category: "AppDelegate")
    private let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private let modelContainer: ModelContainer
    private let modelContainerDidFallBackToMemory: Bool
    private var backgroundActivityToken: NSObjectProtocol?
    @MainActor private lazy var model: AppModel = {
        AppModel(modelContext: modelContainer.mainContext)
    }()
    private var cancellables = Set<AnyCancellable>()
    private var statusItem: NSStatusItem?
    private var settingsWindowController: SettingsWindowController?
    private var visibilityTask: Task<Void, Never>?
    private var isManualWindowOpen = false
    private var shouldShowWindowAfterPermissionGrant = false
    private var hasCompletedInitialLanguageAvailabilityCheck = false
    private var hasCompletedInitialSetup = false

    override init() {
        let schema = Schema([WordRecord.self])
        do {
            let applicationSupport = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let identifier = Bundle.main.bundleIdentifier ?? "com.suis.stra"
            let storeDirectory = applicationSupport.appendingPathComponent(identifier, isDirectory: true)
            try FileManager.default.createDirectory(at: storeDirectory, withIntermediateDirectories: true)
            let persistentConfiguration = ModelConfiguration(
                schema: schema,
                url: storeDirectory.appendingPathComponent("learning.store")
            )
            modelContainer = try ModelContainer(for: schema, configurations: [persistentConfiguration])
            modelContainerDidFallBackToMemory = false
        } catch {
            // Keep the app running if the persistent store cannot be opened.
            // The About screen reports that learning history is temporary.
            Self.logger.error("Persistent SwiftData container failed: \(error.localizedDescription, privacy: .public). Falling back to in-memory store.")
            do {
                let memoryConfiguration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                modelContainer = try ModelContainer(for: schema, configurations: [memoryConfiguration])
                modelContainerDidFallBackToMemory = true
            } catch {
                // If even the in-memory container can't be created, we genuinely
                // cannot continue — but log first so crash reports are actionable.
                Self.logger.fault("In-memory SwiftData container also failed: \(error.localizedDescription, privacy: .public)")
                fatalError("Failed to initialize SwiftData model container: \(error)")
            }
        }
        super.init()
    }

    private var settingsWindow: NSWindow? {
        settingsWindowController?.window
    }

    // Store menu items that need state updates
    private weak var pronunciationMenuItem: NSMenuItem?
    private weak var wordPronunciationMenuItem: NSMenuItem?
    private weak var sentencePronunciationMenuItem: NSMenuItem?
    private weak var copyMenuItem: NSMenuItem?
    private weak var copyWordMenuItem: NSMenuItem?
    private weak var copySentenceMenuItem: NSMenuItem?
    private weak var providerInfoMenuItem: NSMenuItem?
    private weak var developerMenuItem: NSMenuItem?
    private weak var ocrDebugMenuItem: NSMenuItem?

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }
        updateDockIconVisibility(show: model.settings.showDockIcon)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !isRunningTests else { return }

        // Keep the menu bar utility alive even when it has no visible windows.
        ProcessInfo.processInfo.disableAutomaticTermination("STra is a menu bar utility that must remain running")
        ProcessInfo.processInfo.disableSuddenTermination()

        // Hold a long-lived activity assertion so App Nap doesn't freeze our
        // global hotkey monitor / OCR pipeline while the app sits idle in the
        // menu bar. We pair this with `endActivity` in
        // `applicationWillTerminate`.
        backgroundActivityToken = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "STra menu bar agent"
        )

        if modelContainerDidFallBackToMemory {
            Self.logger.warning("Running with in-memory SwiftData store; learning history will not persist this session.")
        }

        MemoryMonitor.shared.start()
        model.prepareOCR()
        configureStatusItem()
        checkPermissionGrantRestart()

        model.permissions.$status
            .sink { [weak self] _ in
                self?.scheduleVisibilityUpdate()
            }
            .store(in: &cancellables)

        model.settings.$playWordPronunciation
            .combineLatest(model.settings.$playSentencePronunciation)
            .combineLatest(model.settings.$wordTTSProvider)
            .combineLatest(model.settings.$sentenceTTSProvider)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateDynamicMenuItems()
                }
            }
            .store(in: &cancellables)

        model.settings.$sourceLanguage
            .combineLatest(model.settings.$targetLanguage)
            .sink { [weak self] _, _ in
                self?.scheduleVisibilityUpdate()
            }
            .store(in: &cancellables)

        model.settings.$showMenuBarIcon
            .sink { [weak self] show in
                Task { @MainActor in
                    self?.updateStatusItemVisibility(show: show)
                }
            }
            .store(in: &cancellables)

        model.settings.$menuBarIconStyle
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateStatusItemImage()
                }
            }
            .store(in: &cancellables)

        model.settings.$showDockIcon
            .sink { [weak self] show in
                Task { @MainActor in
                    self?.updateDockIconVisibility(show: show)
                }
            }
            .store(in: &cancellables)

        // Listen for language changes to update menu
        NotificationCenter.default.publisher(for: .languageChanged)
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.updateMenuLanguage()
                }
            }
            .store(in: &cancellables)

        // Initialize localization manager with saved language
        LocalizationManager.shared.setLanguage(model.settings.appLanguage)

        // Load initial setup state from UserDefaults
        hasCompletedInitialSetup = UserDefaults.standard.bool(forKey: AppSettingKey.hasCompletedInitialSetup)

        Task {
            await refreshAndUpdateVisibility()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let token = backgroundActivityToken {
            ProcessInfo.processInfo.endActivity(token)
            backgroundActivityToken = nil
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        isManualWindowOpen = true
        updateDockIconVisibility(show: true)
        if let window = settingsWindow, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            showSettingsWindow()
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        hideDockIcon()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window == settingsWindow else { return }
        isManualWindowOpen = true
    }

    @MainActor private func configureStatusItem() {
        guard model.settings.showMenuBarIcon else { return }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = item.button {
            button.image = makeStatusBarImage()
            button.imagePosition = .imageOnly
            button.toolTip = "STra"
        }

        let menu = createStatusBarMenu()
        item.menu = menu

        statusItem = item
    }

    @MainActor private func updateStatusItemVisibility(show: Bool) {
        if show {
            if statusItem == nil {
                configureStatusItem()
            } else {
                updateStatusItemImage()
            }
        } else {
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    @MainActor private func updateStatusItemImage() {
        statusItem?.button?.image = makeStatusBarImage()
    }

    @MainActor private func createStatusBarMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self

        // Header section - STra title (styled as header, not disabled item)
        let titleItem = createHeaderMenuItem(title: "STra")
        menu.addItem(titleItem)

        menu.addItem(.separator())

        // Status section - toggle items with checkmarks
        // Pronunciation submenu
        let pronunciationSubmenu = NSMenu()

        let wordPronunciationItem = NSMenuItem(
            title: L("Word"),
            action: #selector(toggleWordPronunciation),
            keyEquivalent: ""
        )
        wordPronunciationItem.target = self
        pronunciationSubmenu.addItem(wordPronunciationItem)
        self.wordPronunciationMenuItem = wordPronunciationItem

        let sentencePronunciationItem = NSMenuItem(
            title: L("Sentence"),
            action: #selector(toggleSentencePronunciation),
            keyEquivalent: ""
        )
        sentencePronunciationItem.target = self
        pronunciationSubmenu.addItem(sentencePronunciationItem)
        self.sentencePronunciationMenuItem = sentencePronunciationItem

        // Provider info in submenu
        let providerItem = NSMenuItem(
            title: "",
            action: nil,
            keyEquivalent: ""
        )
        providerItem.isEnabled = false
        providerItem.indentationLevel = 1
        pronunciationSubmenu.addItem(providerItem)
        self.providerInfoMenuItem = providerItem

        let pronunciationMenuItem = NSMenuItem(
            title: L("Pronunciation"),
            action: nil,
            keyEquivalent: ""
        )
        pronunciationMenuItem.submenu = pronunciationSubmenu
        menu.addItem(pronunciationMenuItem)
        self.pronunciationMenuItem = pronunciationMenuItem

        // Copy to Clipboard submenu
        let copySubmenu = NSMenu()

        let copyWordItem = NSMenuItem(
            title: L("Word"),
            action: #selector(toggleCopyWord),
            keyEquivalent: ""
        )
        copyWordItem.target = self
        copySubmenu.addItem(copyWordItem)
        self.copyWordMenuItem = copyWordItem

        let copySentenceItem = NSMenuItem(
            title: L("Sentence"),
            action: #selector(toggleCopySentence),
            keyEquivalent: ""
        )
        copySentenceItem.target = self
        copySubmenu.addItem(copySentenceItem)
        self.copySentenceMenuItem = copySentenceItem

        let copyMenuItem = NSMenuItem(
            title: L("Copy to Clipboard"),
            action: nil,
            keyEquivalent: ""
        )
        copyMenuItem.submenu = copySubmenu
        menu.addItem(copyMenuItem)
        self.copyMenuItem = copyMenuItem

        // Actions section
        // Settings
        let settingsItem = NSMenuItem(
            title: L("Settings..."),
            action: #selector(openSettingsWindow),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        // About
        let aboutItem = NSMenuItem(
            title: L("About STra"),
            action: #selector(openAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        menu.addItem(aboutItem)

        let debugItem = NSMenuItem(
            title: L("Show OCR Area and Text Boxes"),
            action: #selector(toggleOCRDebug),
            keyEquivalent: ""
        )
        debugItem.target = self
        let developerSubmenu = NSMenu()
        developerSubmenu.addItem(debugItem)
        let developerItem = NSMenuItem(title: L("Developer Debugging"), action: nil, keyEquivalent: "")
        developerItem.submenu = developerSubmenu
        developerItem.isHidden = true
        menu.addItem(developerItem)
        developerMenuItem = developerItem
        ocrDebugMenuItem = debugItem

        // Quit
        let quitItem = NSMenuItem(
            title: L("Quit"),
            action: #selector(quitApp),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        // Update dynamic menu item states
        updateDynamicMenuItems()

        return menu
    }

    /// Creates a header-style menu item that looks like a title rather than a disabled item
    private func createHeaderMenuItem(title: String) -> NSMenuItem {
        let item = NSMenuItem()
        item.isEnabled = false

        // Use attributed string for better visual hierarchy
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]
        item.attributedTitle = NSAttributedString(string: title, attributes: attributes)

        return item
    }

    @MainActor private func updateDynamicMenuItems() {
        // Update pronunciation submenu item states
        wordPronunciationMenuItem?.state = model.settings.playWordPronunciation ? .on : .off
        sentencePronunciationMenuItem?.state = model.settings.playSentencePronunciation ? .on : .off

        // Update copy submenu item states
        copyWordMenuItem?.state = model.settings.copyWord ? .on : .off
        copySentenceMenuItem?.state = model.settings.copySentence ? .on : .off
        ocrDebugMenuItem?.state = model.settings.debugShowOcrRegion ? .on : .off

        // Update provider info item to show both Word and Sentence providers
        let wordProvider = model.settings.wordTTSProvider
        let sentenceProvider = model.settings.sentenceTTSProvider
        let wordName = wordProvider == .apple ? L("System") : wordProvider.displayName
        let sentenceName = sentenceProvider == .apple ? L("System") : sentenceProvider.displayName
        let providerTitle = "\(L("Word")): \(wordName)  ·  \(L("Sentence")): \(sentenceName)"

        // Style the provider info with secondary color
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor
        ]
        providerInfoMenuItem?.attributedTitle = NSAttributedString(
            string: providerTitle,
            attributes: attributes
        )
    }

    @MainActor private func updateMenuLanguage() {
        // Recreate menu with new language
        if let item = statusItem {
            let menu = createStatusBarMenu()
            item.menu = menu
        }
    }

    // MARK: - NSMenuDelegate

    @MainActor func menuNeedsUpdate(_ menu: NSMenu) {
        // AppKit permits item changes here, before tracking; menuWillOpen must not mutate them.
        developerMenuItem?.isHidden = !NSEvent.modifierFlags.contains(.option)
        // Update menu item states before showing
        updateDynamicMenuItems()
    }

    // This method is kept for compatibility but no longer used
    // When statusItem.menu is set, the system handles menu display automatically
    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {}

    @MainActor @objc private func toggleWordPronunciation() {
        model.settings.playWordPronunciation.toggle()
    }

    @MainActor @objc private func toggleSentencePronunciation() {
        model.settings.playSentencePronunciation.toggle()
    }

    @MainActor @objc private func toggleCopyWord() {
        model.settings.copyWord.toggle()
    }

    @MainActor @objc private func toggleCopySentence() {
        model.settings.copySentence.toggle()
    }

    @MainActor @objc private func toggleOCRDebug(_ sender: NSMenuItem) {
        model.settings.debugShowOcrRegion.toggle()
        sender.state = model.settings.debugShowOcrRegion ? .on : .off
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @MainActor @objc private func openAbout() {
        openSettings(initialTab: .about)
    }

    @MainActor @objc func openSettingsWindow() {
        openSettings(initialTab: .general)
    }

    @MainActor
    private func openSettings(initialTab: SettingsTab) {
        isManualWindowOpen = true
        updateDockIconVisibility(show: true)
        if let window = settingsWindow, window.isVisible {
            NotificationCenter.default.post(name: .switchSettingsTab, object: initialTab)
            // Defer activation to after the status bar menu fully closes,
            // otherwise makeKeyAndOrderFront may fail while the menu is dismissing.
            DispatchQueue.main.async {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } else {
            showSettingsWindow(initialTab: initialTab)
        }
    }

    private func makeStatusBarImage() -> NSImage? {
        guard let sourceImage = NSImage(named: "StatusBarIcon") ?? NSApp.applicationIconImage else {
            return nil
        }

        let size = NSSize(width: 18, height: 18)
        switch model.settings.menuBarIconStyle {
        case .auto:
            guard let image = sourceImage.copy() as? NSImage else { return nil }
            image.size = size
            image.isTemplate = true
            return image
        case .black:
            return fixedStatusBarImage(from: sourceImage, color: .black, size: size)
        case .white:
            return fixedStatusBarImage(from: sourceImage, color: .white, size: size)
        }
    }

    private func fixedStatusBarImage(from sourceImage: NSImage, color: NSColor, size: NSSize) -> NSImage {
        let image = NSImage(size: size)
        image.lockFocus()
        defer { image.unlockFocus() }

        let rect = NSRect(origin: .zero, size: size)
        sourceImage.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        color.setFill()
        rect.fill(using: .sourceAtop)
        image.isTemplate = false
        return image
    }

    private func checkPermissionGrantRestart() {
        let lastStatus = UserDefaults.standard.bool(forKey: AppSettingKey.lastScreenRecordingStatus)
        let currentStatus = CGPreflightScreenCaptureAccess()

        if !lastStatus && currentStatus {
            shouldShowWindowAfterPermissionGrant = true
        }

        UserDefaults.standard.set(currentStatus, forKey: AppSettingKey.lastScreenRecordingStatus)
    }

    private func refreshAndUpdateVisibility() async {
        await model.permissions.refreshStatusAsync()
        await updateVisibilityFromCurrentState()
    }

    private func scheduleVisibilityUpdate() {
        visibilityTask?.cancel()
        visibilityTask = Task { [weak self] in
            await self?.updateVisibilityFromCurrentState()
        }
    }

    @MainActor
    private func updateVisibilityFromCurrentState() async {
        if hasCompletedInitialSetup {
            return
        }

        var needsSettings = !model.permissions.status.screenRecording

        if #available(macOS 15.0, *) {
            let status = await model.refreshLanguageAvailabilityStatusForCurrentSettings(
                retryTransientStatus: !hasCompletedInitialLanguageAvailabilityCheck
            )
            hasCompletedInitialLanguageAvailabilityCheck = true
            needsSettings = needsSettings || status != .installed
        }

        if needsSettings {
            showSettingsWindow()
        } else if shouldShowWindowAfterPermissionGrant {
            shouldShowWindowAfterPermissionGrant = false
            isManualWindowOpen = true
            showSettingsWindow()
        } else if !isManualWindowOpen {
            hideDockIcon()
        }
    }

    @MainActor
    private func showSettingsWindow(initialTab: SettingsTab = .general) {
        let windowController = settingsWindowController ?? SettingsWindowController(model: model, initialTab: initialTab)
        settingsWindowController = windowController
        settingsWindow?.delegate = self
        updateDockIconVisibility(show: true)
        windowController.showWindow(nil)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func hideDockIcon() {
        isManualWindowOpen = false
        settingsWindow?.orderOut(nil)
        if !model.settings.showDockIcon {
            NSApp.setActivationPolicy(.accessory)
        }

        if !hasCompletedInitialSetup && model.permissions.status.screenRecording {
            hasCompletedInitialSetup = true
            UserDefaults.standard.set(true, forKey: AppSettingKey.hasCompletedInitialSetup)
        }
    }

    @MainActor
    private func updateDockIconVisibility(show: Bool) {
        NSApp.setActivationPolicy(show ? .regular : .accessory)
        guard show,
              let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let icon = NSImage(contentsOf: iconURL) else { return }

        // Redraw the tile when the Dock still has the previous icon cached.
        NSApp.applicationIconImage = icon
        let tile = NSApp.dockTile
        let imageView = NSImageView(frame: NSRect(origin: .zero, size: tile.size))
        imageView.image = icon
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.autoresizingMask = [.width, .height]
        tile.contentView = imageView
        tile.display()
    }

}

@MainActor
final class SettingsWindowController: NSWindowController {
    init(model: AppModel, initialTab: SettingsTab = .general) {
        let contentView = SettingsWindowView(initialTab: initialTab)
            .environmentObject(model)
        let hostingView = NSHostingView(rootView: contentView)
        let initialContentSize = SettingsWindowLayout.windowContentSize(for: initialTab)
        let initialContentRect = NSRect(origin: .zero, size: initialContentSize)
        hostingView.frame = initialContentRect

        let window = NSWindow(
            contentRect: initialContentRect,
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = hostingView
        window.title = L("Settings")
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

@available(macOS 15.0, *)
class TranslationServiceWindowHolder {
    static let shared = TranslationServiceWindowHolder()
    var window: NSWindow?
    private init() {}
}
