import AppKit
import AVFoundation
import Combine
import SwiftUI

@MainActor
final class StatusItemController {
    private let mic: MicController
    private let preferences: PreferencesStore
    private let recorder: SessionRecorder
    private let hud: HUDPresenter
    private let hotkeys: HotkeyCoordinator
    private let recording: RecordingCoordinator
    private let meetings: MeetingAlertCoordinator
    let callSync: CallSyncCoordinator
    private let sounds: SoundFeedback
    private let speech = AVSpeechSynthesizer()
    private var pendingSpeech: Task<Void, Never>?
    private var spokenMuteState: Bool?
    private lazy var speechVoice: AVSpeechSynthesisVoice? = {
        guard let preferred = AVSpeechSynthesisVoice(language: Bundle.main.preferredLocalizations.first)
        else { return nil }
        // Preserve the system's chosen accent and use only voices already installed.
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == preferred.language && $0.quality.rawValue > preferred.quality.rawValue }
            .max { $0.quality.rawValue < $1.quality.rawValue } ?? preferred
    }()

    private var statusItem: NSStatusItem?
    private var preferencesWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var cancellables: [NSObjectProtocol] = []
    private var micCancellables = Set<AnyCancellable>()
    private var visibilityTimer: Timer?
    private var reportedMenuBarIconVisible: Bool?
    private var visibilityMismatchCount = 0
    /// Red “update available” badge overlaid on the menu bar button.
    private var updateBadgeView: NSView?
    /// Debounced: menu bar icon on-screen vs hidden (camera housing / overcrowding).
    var onMenuBarIconVisibilityChange: ((Bool) -> Void)?
    /// Last known consent so we only re-apply the feature gate on a real change.
    private var lastFeaturesEnabled: Bool?

    private var featuresEnabled: Bool { preferences.featuresEnabled }

    init(
        mic: MicController,
        preferences: PreferencesStore,
        recorder: SessionRecorder,
        audio: AudioDeviceService
    ) {
        self.mic = mic
        self.preferences = preferences
        self.recorder = recorder
        self.sounds = SoundFeedback(audio: audio)
        self.hud = HUDPresenter(preferences: preferences)
        self.hotkeys = HotkeyCoordinator(mic: mic, preferences: preferences)
        self.recording = RecordingCoordinator(recorder: recorder, preferences: preferences, mic: mic)
        self.meetings = MeetingAlertCoordinator(preferences: preferences, audio: audio)
        let webMeet = BrowserCallBridge(profile: .meet)
        let webTeams = BrowserCallBridge(profile: .teams)
        let webZoom = BrowserCallBridge(profile: .zoom)
        let teamsApp = TeamsBridge()
        let zoomApp = ZoomBridge()
        self.callSync = CallSyncCoordinator(
            mic: mic,
            preferences: preferences,
            // Events from every way of reaching a service are merged per service.
            services: [
                webMeet,
                CompositeCallService(id: .teams, children: [teamsApp, webTeams]),
                CompositeCallService(id: .zoom, children: [zoomApp, webZoom]),
            ],
            // Each source is switched on its own: web calls, the Teams app, the Zoom app.
            sources: [
                SyncSource(id: .webMeet, service: webMeet, enabled: Self.syncEnabled(preferences.$syncWebEnabled, preferences)),
                SyncSource(id: .webTeams, service: webTeams, enabled: Self.syncEnabled(preferences.$syncWebEnabled, preferences)),
                SyncSource(id: .webZoom, service: webZoom, enabled: Self.syncEnabled(preferences.$syncWebEnabled, preferences)),
                SyncSource(id: .teamsApp, service: teamsApp, enabled: Self.syncEnabled(preferences.$syncTeamsAppEnabled, preferences)),
                SyncSource(id: .zoomApp, service: zoomApp, enabled: Self.syncEnabled(preferences.$syncZoomAppEnabled, preferences)),
            ]
        )
        callSync.onRemoteMuteApplied = { [weak self] in
            self?.handleMuteChanged(showHUD: true)
        }

        hotkeys.onMuteChanged = { [weak self] showHUD, playSound in
            self?.handleMuteChanged(showHUD: showHUD, playSound: playSound)
        }
        hotkeys.onStartRecording = { [weak self] in
            self?.recording.startIfIdle(source: .keyboard)
        }
        hotkeys.onStopRecording = { [weak self] in
            self?.recording.stop(source: .keyboard)
        }
        hotkeys.onDismissMeeting = { [weak self] in
            self?.meetings.dismissCurrent()
        }
        recording.onSessionChanged = { [weak self] in
            self?.handleMuteChanged(showHUD: false)
        }
        recording.onToggleMute = { [weak self] in
            self?.toggleFromUser(source: .hud)
        }
        recording.onPresentError = { [weak self] error in
            self?.presentRecordingError(error)
        }
        recording.onSilenceStopWarningChanged = { [weak self] active in
            self?.hud.overlay.setSilenceStopWarning(active)
        }
        hud.overlay.onToggle = { [weak self] in
            self?.toggleFromUser(source: .hud)
        }
        hud.overlay.onStopRecording = { [weak self] in
            self?.recording.stop(source: .hud)
        }
        hud.overlay.onDisplayVisibilityChange = { [weak self] in
            self?.handleMuteChanged(showHUD: false)
        }
    }

    func start() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Persist position so users can ⌘-drag the icon among menu bar extras.
        item.autosaveName = "LockMicStatusItem"
        item.isVisible = true
        if let button = item.button {
            button.image = statusImage(symbolName: symbolName(for: mic.state))
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleProportionallyDown
            button.toolTip = "LockMic"
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        item.menu = nil
        statusItem = item

        applyFeatureAvailability(force: true)
        observeMic()
        preferences.$largeHUD.combineLatest(preferences.$highContrastHUD)
            .sink { [weak self] large, contrast in
                self?.hud.overlay.setAppearance(large: large, highContrast: contrast)
            }
            .store(in: &micCancellables)
        preferences.$menuBarIconStyle
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &micCancellables)
        recorder.$isRecording
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &micCancellables)
        mic.$state
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.updateIcon()
                    self.hud.syncPersistentState(
                        muted: self.mic.effectiveMuted,
                        hold: self.hotkeys.hudHold,
                        recording: self.recorder.isRecording,
                        featuresEnabled: self.featuresEnabled
                    )
                }
            }
            .store(in: &micCancellables)
        NotificationCenter.default.publisher(for: .lockMicOpenOnboarding)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.presentOnboarding() }
            .store(in: &micCancellables)
        observePreferenceHotkeys()
        observeUpdateAvailability()
        startMenuBarVisibilityMonitoring()
        meetings.start()
        callSync.start()
        refreshUpdateBadge()
    }

    /// Left-click Dock tile: toggle mute (or open Preferences when features are disabled).
    func handleDockClick() {
        if featuresEnabled {
            toggleFromUser(source: .dock)
        } else {
            presentOnboarding()
        }
    }

    func presentOnboardingIfNeeded() {
        guard !preferences.hasCompletedOnboarding else { return }
        presentOnboarding()
    }

    // MARK: - Menu bar icon visibility

    private func startMenuBarVisibilityMonitoring() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.refreshMenuBarIconVisibility(force: true)
        }

        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshMenuBarIconVisibility(force: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        visibilityTimer = timer

        cancellables.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshMenuBarIconVisibility(force: true)
                }
            }
        )
    }

    private func refreshMenuBarIconVisibility(force: Bool) {
        let visible = StatusItemVisibility.isIconVisiblyPlaced(statusItem: statusItem)

        if force || reportedMenuBarIconVisible == nil {
            visibilityMismatchCount = 0
            publishMenuBarIconVisibility(visible)
            return
        }
        if visible == reportedMenuBarIconVisible {
            visibilityMismatchCount = 0
            return
        }
        // Two consecutive samples (~4s) before flipping Dock policy — avoids flicker.
        visibilityMismatchCount += 1
        if visibilityMismatchCount >= 2 {
            visibilityMismatchCount = 0
            publishMenuBarIconVisibility(visible)
        }
    }

    private func publishMenuBarIconVisibility(_ visible: Bool) {
        guard reportedMenuBarIconVisible != visible else { return }
        reportedMenuBarIconVisible = visible
        onMenuBarIconVisibilityChange?(visible)
    }

    private func observeMic() {
        cancellables.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refreshMenuBarIconVisibility(force: false)
                    if self.hotkeys.isHoldActive {
                        self.mic.refreshDeviceList()
                        self.updateIcon()
                        return
                    }
                    self.mic.refreshFromHardware(applyDesired: true)
                    self.updateIcon()
                    self.recording.retryCaptureIfAccessGranted()
                    self.meetings.refreshAccess()
                }
            }
        )
    }

    private func observePreferenceHotkeys() {
        // Prefer-scoped updates: only re-register / re-show when those prefs actually change.
        // (HUD drag/hide writes UserDefaults frequently and must not thrash hotkeys.)
        cancellables.append(
            NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.applyFeatureAvailability()
                    self?.hotkeys.registerIfNeeded(enabled: self?.featuresEnabled == true)
                    self?.syncFloatingHUDIfNeeded()
                }
            }
        )
    }

    private func observeUpdateAvailability() {
        cancellables.append(
            NotificationCenter.default.addObserver(
                forName: .lockMicUpdatesDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.updateIcon()
                    self?.hud.refreshUpdateBadge()
                }
            }
        )
    }

    /// Enable or disable mute/hotkeys/HUD based on anonymous-stats agreement.
    private func applyFeatureAvailability(force: Bool = false) {
        let enabled = featuresEnabled
        guard force || lastFeaturesEnabled != enabled else { return }
        lastFeaturesEnabled = enabled

        if !enabled {
            hotkeys.disable()
            hud.hide()
            meetings.stop()
        } else {
            hotkeys.registerIfNeeded(force: true, enabled: true)
            syncFloatingHUDIfNeeded(force: true)
            meetings.syncEnabled()
        }
        updateIcon()
    }

    /// - Parameters:
    ///   - showHUD: present toast/floating update when appropriate.
    ///   - playSound: defaults to `showHUD`. Pass `false` for hold UI with no mute change.
    func handleMuteChanged(showHUD: Bool, playSound: Bool? = nil) {
        updateIcon()
        guard featuresEnabled else { return }

        let muted = mic.effectiveMuted
        let shouldPlay = playSound ?? showHUD

        if shouldPlay, preferences.speakMuteState {
            announceMuteState(muted)
        } else if shouldPlay, preferences.soundEnabled, !recorder.isRecording {
            sounds.play(muted: muted)
        }

        hud.present(
            muted: muted,
            userInitiated: showHUD,
            hold: hotkeys.hudHold,
            recording: recorder.isRecording,
            featuresEnabled: true
        )
    }

    private func announceMuteState(_ muted: Bool) {
        // Let rapid toggles settle before speaking. Never replay an in-progress status.
        pendingSpeech?.cancel()
        pendingSpeech = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled, let self, self.featuresEnabled,
                  self.preferences.speakMuteState, self.mic.effectiveMuted == muted else { return }
            if self.speech.isSpeaking {
                guard self.spokenMuteState != muted else { return }
                self.speech.stopSpeaking(at: .word)
            }
            let message = AVSpeechUtterance(string: muted ? L10n.tr("speech.muted") : L10n.tr("speech.unmuted"))
            message.voice = self.speechVoice
            message.rate = AVSpeechUtteranceDefaultSpeechRate * 0.94
            self.spokenMuteState = muted
            self.speech.speak(message)
        }
    }

    func syncFloatingHUD() {
        syncFloatingHUDIfNeeded(force: true)
    }

    private func syncFloatingHUDIfNeeded(force: Bool = false) {
        hud.syncFloating(
            muted: mic.effectiveMuted,
            hold: hotkeys.hudHold,
            recording: recorder.isRecording,
            featuresEnabled: featuresEnabled,
            force: force
        )
    }

    private func toggleFromUser(source: UsageReporter.ActivationSource) {
        guard featuresEnabled else {
            presentPreferences(source: .menuBar)
            return
        }
        UsageReporter.record(.toggle, source: source)
        mic.toggle()
        handleMuteChanged(showHUD: true)
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let event = NSApp.currentEvent else {
            if featuresEnabled {
                toggleFromUser(source: .menuBar)
            } else {
                showMenuFromStatusItem()
            }
            return
        }
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showMenuFromStatusItem()
        } else if featuresEnabled {
            toggleFromUser(source: .menuBar)
        } else {
            showMenuFromStatusItem()
        }
    }

    private func showMenuFromStatusItem() {
        guard let button = statusItem?.button else { return }
        let menu = makeContextMenu(includeQuit: true)
        statusItem?.menu = menu
        button.performClick(nil)
        DispatchQueue.main.async { [weak self] in
            self?.statusItem?.menu = nil
        }
    }

    /// Dock right-click menu (same actions as the menu bar; system already provides Quit).
    func makeDockMenu() -> NSMenu {
        makeContextMenu(includeQuit: false)
    }

    /// Shared menu for the status item and Dock tile.
    private func makeContextMenu(includeQuit: Bool) -> NSMenu {
        let menu = NSMenu()

        if !featuresEnabled {
            let disabled = NSMenuItem(
                title: L10n.menuStatusDisabled,
                action: nil,
                keyEquivalent: ""
            )
            disabled.isEnabled = false
            menu.addItem(disabled)

            let hint = NSMenuItem(
                title: L10n.menuAgreeHint,
                action: nil,
                keyEquivalent: ""
            )
            hint.isEnabled = false
            menu.addItem(hint)

            menu.addItem(.separator())

            let agree = NSMenuItem(
                title: L10n.tr("menu.setup"),
                action: #selector(openOnboarding),
                keyEquivalent: ""
            )
            agree.target = self
            menu.addItem(agree)

            menu.addItem(.separator())
            appendUpdateMenuItems(to: menu)

            let prefs = NSMenuItem(title: L10n.menuPreferences, action: #selector(openPreferences), keyEquivalent: "")
            prefs.target = self
            menu.addItem(prefs)

            if includeQuit {
                menu.addItem(.separator())
                let quit = NSMenuItem(title: L10n.menuQuit, action: #selector(quit), keyEquivalent: "q")
                quit.target = self
                menu.addItem(quit)
            }
            return menu
        }

        let toggle = NSMenuItem(
            title: mic.effectiveMuted ? L10n.menuUnmuteMic : L10n.menuMuteMic,
            action: #selector(menuToggle),
            keyEquivalent: ""
        )
        toggle.target = self
        toggle.image = NSImage.menuItemSymbol(mic.effectiveMuted ? "mic.slash.fill" : "mic.fill")
        applyShortcut(preferences.toggleShortcut, to: toggle)
        menu.addItem(toggle)

        let muteAll = NSMenuItem(
            title: L10n.menuMuteAll,
            action: #selector(toggleMuteAllInputs),
            keyEquivalent: ""
        )
        muteAll.target = self
        muteAll.state = preferences.muteAllInputs ? .on : .off
        menu.addItem(muteAll)

        menu.addItem(.separator())

        let record = NSMenuItem(
            title: recorder.isRecording ? L10n.menuStopRecording : L10n.menuStartRecording,
            action: #selector(toggleRecording),
            keyEquivalent: ""
        )
        record.target = self
        record.image = NSImage.menuItemSymbol(recorder.isRecording ? "stop.circle" : "record.circle")
        applyShortcut(
            recorder.isRecording ? preferences.stopRecordingShortcut : preferences.startRecordingShortcut,
            to: record
        )
        menu.addItem(record)

        let showRecordings = NSMenuItem(
            title: L10n.menuShowRecordings,
            action: #selector(showRecordingsFolder),
            keyEquivalent: ""
        )
        showRecordings.target = self
        menu.addItem(showRecordings)

        if recorder.isRecording {
            let showMonitor = NSMenuItem(
                title: L10n.menuShowRecordingMonitor,
                action: #selector(showRecordingMonitor),
                keyEquivalent: ""
            )
            showMonitor.target = self
            menu.addItem(showMonitor)
        }

        if preferences.hudFloating {
            menu.addItem(.separator())
            let floatingHUDItem = NSMenuItem(
                title: L10n.menuFloatingHUD,
                action: nil,
                keyEquivalent: ""
            )
            let floatingHUDMenu = NSMenu(title: L10n.menuFloatingHUD)
            // Each display is an independent checkbox, including the last one.
            floatingHUDMenu.selectionMode = .selectAny
            floatingHUDItem.submenu = floatingHUDMenu
            menu.addItem(floatingHUDItem)

            for screen in hud.overlay.screenVisibilities() {
                let item = NSMenuItem(
                    title: screen.name,
                    action: #selector(toggleFloatingHUDOnDisplay(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = screen.id
                item.identifier = NSUserInterfaceItemIdentifier("lockmic.hud.display.\(screen.id)")
                if let numeric = UInt32(screen.id) {
                    item.tag = Int(numeric)
                }
                item.state = screen.isVisible ? .on : .off
                floatingHUDMenu.addItem(item)
            }

            floatingHUDMenu.addItem(.separator())
            if hud.overlay.hasAnyVisibleDisplay() {
                let hideAll = NSMenuItem(
                    title: L10n.menuHideAllDisplays,
                    action: #selector(hideFloatingHUDOnAllDisplays),
                    keyEquivalent: ""
                )
                hideAll.target = self
                floatingHUDMenu.addItem(hideAll)
            }
            if hud.overlay.hasAnyHiddenDisplay() {
                let showAll = NSMenuItem(
                    title: L10n.menuShowAllDisplays,
                    action: #selector(showFloatingHUDOnAllDisplays),
                    keyEquivalent: ""
                )
                showAll.target = self
                floatingHUDMenu.addItem(showAll)
            }
        }

        menu.addItem(.separator())

        appendUpdateMenuItems(to: menu)

        let prefs = NSMenuItem(title: L10n.menuPreferences, action: #selector(openPreferences), keyEquivalent: "")
        prefs.target = self
        menu.addItem(prefs)

        if includeQuit {
            menu.addItem(.separator())
            let quit = NSMenuItem(title: L10n.menuQuit, action: #selector(quit), keyEquivalent: "q")
            quit.target = self
            menu.addItem(quit)
        }

        return menu
    }

    private func appendUpdateMenuItems(to menu: NSMenu) {
        guard let update = UpdateChecker.shared.availableUpdate else { return }

        let title = L10n.menuUpdateAvailable(update.version)
        let updateItem = NSMenuItem(
            title: title,
            action: #selector(installAvailableUpdate),
            keyEquivalent: ""
        )
        updateItem.target = self
        updateItem.attributedTitle = Self.updateMenuAttributedTitle(title)
        menu.addItem(updateItem)

        let skip = NSMenuItem(
            title: L10n.menuSkipUpdate,
            action: #selector(skipAvailableUpdate),
            keyEquivalent: ""
        )
        skip.target = self
        menu.addItem(skip)
        menu.addItem(.separator())
    }

    /// Red “● Update to …” — Dock menus ignore item images, so the marker lives in the title.
    private static func updateMenuAttributedTitle(_ title: String) -> NSAttributedString {
        let font = NSFont.menuFont(ofSize: 0)
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(
            string: "●  ",
            attributes: [
                .font: font,
                .foregroundColor: NSColor.systemRed,
            ]
        ))
        result.append(NSAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
            ]
        ))
        return result
    }

    @objc private func openOnboarding() { presentOnboarding() }

    @objc private func menuToggle() {
        toggleFromUser(source: .menu)
    }

    @objc private func toggleRecording() {
        recording.toggle(source: .menu)
    }

    @objc private func showRecordingMonitor() {
        recording.showMonitor()
    }

    @objc private func showRecordingsFolder() {
        recording.showRecordingsFolder()
    }

    func finalizeRecordingForQuit() async {
        await recording.finalizeForQuit()
    }

    private func presentRecordingError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.recordingAlertTitle
        alert.informativeText = error.localizedDescription
        alert.alertStyle = .warning
        alert.addButton(withTitle: L10n.recordingAlertOK)
        alert.runModal()
    }

    @objc private func toggleMuteAllInputs() {
        guard featuresEnabled else { return }
        preferences.muteAllInputs.toggle()
        mic.preferenceMuteScopeChanged()
        handleMuteChanged(showHUD: false)
    }

    @objc private func toggleFloatingHUDOnDisplay(_ sender: NSMenuItem) {
        guard let id = displayID(from: sender) else { return }
        hud.overlay.toggleDisplayHidden(id)
    }

    @objc private func hideFloatingHUDOnAllDisplays() {
        hud.overlay.setAllDisplaysHidden(true)
    }

    @objc private func showFloatingHUDOnAllDisplays() {
        hud.overlay.setAllDisplaysHidden(false)
    }

    /// Dock menus copy items and may drop `representedObject`; `tag` survives.
    private func displayID(from item: NSMenuItem) -> String? {
        if let id = item.representedObject as? String, !id.isEmpty {
            return id
        }
        if item.tag != 0 {
            return String(UInt32(truncatingIfNeeded: item.tag))
        }
        return nil
    }

    /// Mirrors a global hotkey on a menu item's trailing shortcut glyph, purely for display —
    /// the actual key handling still goes through `HotkeyManager`/Carbon.
    private func applyShortcut(_ pref: HotkeyPref, to item: NSMenuItem) {
        guard pref.enabled, !pref.chord.isEmpty,
              let key = HotkeyManager.menuKeyEquivalent(keyCode: pref.chord.keyCode) else {
            return
        }
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = HotkeyManager.nsEventModifiers(fromCarbon: pref.chord.modifiers)
    }

    @objc private func openPreferences() {
        presentPreferences(source: .menu)
    }

    /// Start observing selected sources only after setup is complete.
    private static func syncEnabled(_ switchValue: Published<Bool>.Publisher, _ preferences: PreferencesStore) -> AnyPublisher<Bool, Never> {
        switchValue
            .combineLatest(preferences.$hasCompletedOnboarding)
            .map { $0 && $1 }
            .eraseToAnyPublisher()
    }

    private func presentOnboarding() {
        if onboardingWindow == nil {
            let view = OnboardingView(
                preferences: preferences,
                mic: mic,
                testMute: { [weak self] in
                    guard let self else { return }
                    self.applyFeatureAvailability(force: true)
                    self.toggleFromUser(source: .menu)
                },
                meetings: meetings
            ) { [weak self] in
                self?.applyFeatureAvailability(force: true)
                self?.onboardingWindow?.performClose(nil)
            }
            .onExitCommand { [weak self] in
                self?.onboardingWindow?.performClose(nil)
            }
            let hosting = NSHostingController(rootView: view)
            let window = EscapeToCloseWindow(contentViewController: hosting)
            window.title = "LockMic — Getting Started"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = false
            window.isOpaque = true
            window.backgroundColor = .windowBackgroundColor
            window.center()
            window.isReleasedWhenClosed = false
            onboardingWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func installAvailableUpdate() {
        presentPreferences(source: .menu, tab: .about)
    }

    @objc private func skipAvailableUpdate() {
        UpdateChecker.shared.skipAvailableUpdate()
    }

    private func presentPreferences(
        source: UsageReporter.ActivationSource,
        tab: PreferencesTab = .general
    ) {
        if featuresEnabled {
            UsageReporter.record(.openPreferences, source: source)
        }
        var tab = tab
        #if DEBUG
        // Debug builds: `-LockMicDebugTab devices` opens that tab (used to screenshot translations).
        if let raw = UserDefaults.standard.string(forKey: "LockMicDebugTab"), let debugTab = PreferencesTab(rawValue: raw) {
            tab = debugTab
        }
        #endif
        if preferencesWindow == nil {
            let view = PreferencesView(
                preferences: preferences,
                mic: mic,
                recorder: recorder,
                meetings: meetings,
                callSync: callSync,
                initialTab: tab
            )
                .onExitCommand { [weak self] in
                    self?.preferencesWindow?.performClose(nil)
                }
            let hosting = NSHostingController(rootView: view)
            let window = EscapeToCloseWindow(contentViewController: hosting)
            window.title = "LockMic — \(L10n.preferencesTitle)"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.minSize = NSSize(
                width: PreferencesChrome.windowMinSize.width,
                height: PreferencesChrome.windowMinSize.height
            )
            window.setContentSize(NSSize(
                width: PreferencesChrome.windowIdealSize.width,
                height: PreferencesChrome.windowIdealSize.height
            ))
            window.isOpaque = false
            window.backgroundColor = .clear
            window.center()
            window.isReleasedWhenClosed = false
            preferencesWindow = window
        } else {
            NotificationCenter.default.post(
                name: .lockMicOpenPreferencesTab,
                object: tab.rawValue
            )
        }
        NSApp.activate(ignoringOtherApps: true)
        preferencesWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func updateIcon() {
        // The ON / OFF and red box icons are wider than the square slot; let the item grow so it isn't scaled down.
        let style = preferences.menuBarIconStyle
        let wide = featuresEnabled && (style == .textBadge || style == .redBox)
        statusItem?.length = wide ? NSStatusItem.variableLength : NSStatusItem.squareLength
        statusItem?.button?.imageScaling = wide ? .scaleNone : .scaleProportionallyDown
        statusItem?.button?.appearsDisabled = false
        statusItem?.button?.image = featuresEnabled
            ? statusImage(symbolName: symbolName(for: mic.state))
            : disabledStatusImage()
        statusItem?.button?.toolTip = tooltip(for: mic.state)
        statusItem?.isVisible = true
        refreshUpdateBadge()
    }

    /// Small red dot on the menu bar status button when a newer release exists.
    private func refreshUpdateBadge() {
        refreshDockBadge()

        guard let button = statusItem?.button else { return }
        let show = UpdateChecker.shared.availableUpdate != nil

        if !show {
            updateBadgeView?.removeFromSuperview()
            updateBadgeView = nil
            return
        }

        let badge: NSView
        if let existing = updateBadgeView {
            badge = existing
        } else {
            badge = NSView(frame: .zero)
            badge.wantsLayer = true
            badge.layer?.backgroundColor = NSColor.systemRed.cgColor
            badge.layer?.cornerRadius = 3.5
            badge.layer?.masksToBounds = true
            badge.translatesAutoresizingMaskIntoConstraints = true
            button.addSubview(badge)
            updateBadgeView = badge
        }

        let diameter: CGFloat = 7
        let inset: CGFloat = 1
        let size = button.bounds.size
        let isFlipped = button.isFlipped
        let x = max(0, size.width - diameter - inset)
        let y: CGFloat = isFlipped ? inset : max(0, size.height - diameter - inset)
        badge.frame = NSRect(x: x, y: y, width: diameter, height: diameter)
        badge.layer?.backgroundColor = NSColor.systemRed.cgColor
    }

    /// Synchronize the native Dock badge with the current application state.
    func refreshDockBadge(force: Bool = false) {
        let showUpdate = UpdateChecker.shared.availableUpdate != nil
        let badge = featuresEnabled && mic.effectiveMuted ? "×" : (showUpdate ? "•" : nil)
        let tile = NSApp.dockTile
        tile.contentView = nil
        if force, badge != nil, tile.badgeLabel == badge {
            // Dock can preserve the label property while recreating an unbadged tile.
            // Clearing first forces the same transition as a real mute-state change.
            tile.badgeLabel = nil
            tile.display()
        }
        tile.badgeLabel = badge
        tile.display()
    }

    private func symbolName(for state: MicState) -> String {
        switch state {
        case .muted: return "mic.slash.fill"
        case .unmuted: return "mic.fill"
        case .unknown: return "mic"
        case .unsupported: return "exclamationmark.triangle.fill"
        }
    }

    private func statusImage(symbolName: String) -> NSImage {
        MenuBarIconRenderer.image(
            symbol: symbolName,
            style: preferences.menuBarIconStyle,
            state: mic.state,
            recording: recorder.isRecording,
            description: "LockMic"
        )
    }

    private func disabledStatusImage() -> NSImage {
        MenuBarIconRenderer.image(
            symbol: "hand.raised.fill",
            style: .monochrome,
            state: .unknown,
            recording: false,
            description: L10n.statusAccessibilityDisabled,
            weight: .semibold
        )
    }

    private func tooltip(for state: MicState) -> String {
        if !featuresEnabled {
            return L10n.statusTooltipDisabled
        }

        let holdLine: String? = {
            switch hotkeys.hudHold {
            case .none: return nil
            case .talk: return L10n.statusTooltipHoldingTalk
            case .mute: return L10n.statusTooltipHoldingMute
            case .flip: return L10n.statusTooltipHoldingFlip
            }
        }()

        let base: String
        switch state {
        case .muted:
            base = L10n.statusTooltipMuted(mic.deviceName)
        case .unmuted:
            base = L10n.statusTooltipUnmuted(mic.deviceName)
        case .unknown:
            base = L10n.statusTooltipUnknown
        case .unsupported(let name):
            base = L10n.statusTooltipCantMute(name)
        }

        var lines = [base]
        if let holdLine {
            lines.append(holdLine)
        }
        if let update = UpdateChecker.shared.availableUpdate {
            lines.append(L10n.menuUpdateAvailable(update.version))
        }
        return lines.joined(separator: "\n")
    }
}

extension NSImage {
    /// Square template glyph for `NSMenuItem`. Raw SF Symbols carry a short, wide
    /// `alignmentRect` that AppKit uses to lay out menu icons, which squashes them.
    static func menuItemSymbol(_ name: String) -> NSImage? {
        let canvas = NSSize(width: 16, height: 16)
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        let image = NSImage(size: canvas, flipped: false) { bounds in
            let symbolSize = symbol.size
            let scale = min(bounds.width / max(symbolSize.width, 1), bounds.height / max(symbolSize.height, 1))
            let drawSize = NSSize(width: symbolSize.width * scale, height: symbolSize.height * scale)
            let origin = NSPoint(
                x: bounds.midX - drawSize.width / 2,
                y: bounds.midY - drawSize.height / 2
            )
            symbol.draw(
                in: NSRect(origin: origin, size: drawSize),
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high]
            )
            return true
        }
        image.isTemplate = true
        return image
    }
}
