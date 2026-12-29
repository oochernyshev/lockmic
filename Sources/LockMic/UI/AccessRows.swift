import AppKit
import ApplicationServices
import Combine
import SwiftUI

/// One look for every permission LockMic asks for: icon, state, what it is for, and a button.
/// Used by the setup wizard and by Preferences, so they never drift apart.
struct AccessRow: View {
    struct Action {
        let title: String
        let perform: () -> Void
    }

    let granted: Bool
    /// SF Symbol shown while access is missing (the granted state always shows a green check).
    let neededIcon: String
    let title: String
    let detail: String
    var action: Action?
    /// False inside a card that already has its own background (Preferences).
    var boxed = true

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: granted ? "checkmark.circle.fill" : neededIcon)
                .foregroundStyle(granted ? Color.green : Color.orange)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if !granted, let action {
                Button(action.title, action: action.perform)
                    .fixedSize()
            }
        }
        .padding(boxed ? 10 : 0)
        .background {
            if boxed { RoundedRectangle(cornerRadius: 12).fill(Color.secondary.opacity(0.07)) }
        }
    }
}

/// Accessibility: lets LockMic sync mute with call apps.
struct AccessibilityAccessRow: View {
    var boxed = true
    @State private var granted = AXIsProcessTrusted()
    @State private var requested = false
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        AccessRow(
            granted: granted,
            neededIcon: "hand.raised.fill",
            title: granted ? L10n.tr("access.accessibility.granted") : L10n.tr("access.accessibility.needed"),
            detail: requested && !granted
                ? String(localized: "In System Settings → Privacy & Security → Accessibility, enable LockMic. If access stays off, sync is unavailable. You can continue without sync.")
                : L10n.tr("access.accessibility.detail"),
            action: .init(title: L10n.tr("access.open_settings")) {
                requested = true
                AccessibilityPrompt.openSettings()
            },
            boxed: boxed
        )
        .onReceive(timer) { _ in granted = AXIsProcessTrusted() }
    }
}

/// Calendar: lets LockMic show the countdown before meetings.
struct CalendarAccessRow: View {
    @ObservedObject var meetings: MeetingAlertCoordinator
    var boxed = true
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        AccessRow(
            granted: meetings.access == .granted,
            neededIcon: "calendar.badge.exclamationmark",
            title: title,
            detail: L10n.tr("access.calendar.detail"),
            action: action,
            boxed: boxed
        )
        .onAppear { meetings.refreshAccess() }
        .onReceive(timer) { _ in meetings.refreshAccess() }
    }

    private var title: String {
        switch meetings.access {
        case .granted: return L10n.tr("access.calendar.granted")
        case .notDetermined: return L10n.tr("access.calendar.needed")
        case .denied: return L10n.tr("access.calendar.off")
        case .restricted: return L10n.tr("access.calendar.restricted")
        }
    }

    private var action: AccessRow.Action? {
        switch meetings.access {
        case .granted: return nil
        case .notDetermined: return .init(title: L10n.tr("access.allow")) { meetings.requestAccessAndEnable() }
        case .denied, .restricted: return .init(title: L10n.tr("access.open_settings")) { meetings.openPrivacySettings() }
        }
    }
}

/// Opens the first System Settings privacy URL that works (Settings and the older Preferences pane).
private func openPrivacySettings(_ pane: String) {
    let urls = [
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_\(pane)",
        "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)",
    ]
    for raw in urls {
        if let url = URL(string: raw), NSWorkspace.shared.open(url) { return }
    }
}

/// Microphone: lets Recording capture your voice.
struct MicrophoneAccessRow: View {
    var boxed = true
    @State private var access = SessionPermissions.liveMicrophoneAccess()
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        AccessRow(
            granted: access == .granted,
            neededIcon: "mic.slash.fill",
            title: access == .granted ? L10n.tr("access.microphone.granted")
                : access == .denied ? L10n.tr("access.microphone.off") : L10n.tr("access.microphone.needed"),
            detail: L10n.tr("access.microphone.detail"),
            action: access == .denied
                ? .init(title: L10n.tr("access.open_settings")) {
                    openPrivacySettings("Microphone")
                }
                : .init(title: L10n.tr("access.allow")) {
                    Task {
                        _ = await SessionPermissions.requestMicrophoneAccess()
                        access = SessionPermissions.liveMicrophoneAccess()
                        if access == .unknown { openPrivacySettings("Microphone") }
                    }
                },
            boxed: boxed
        )
        .onReceive(timer) { _ in access = SessionPermissions.liveMicrophoneAccess() }
    }
}

/// System audio: lets Recording capture what the other participants say.
struct SystemAudioAccessRow: View {
    var boxed = true
    @State private var access = SystemAudioAccess.current
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        AccessRow(
            granted: access == .granted,
            neededIcon: "speaker.slash.fill",
            title: access == .granted ? L10n.tr("access.system_audio.granted")
                : access == .denied ? L10n.tr("access.system_audio.off") : L10n.tr("access.system_audio.needed"),
            detail: L10n.tr("access.system_audio.detail"),
            action: access == .denied
                ? .init(title: L10n.tr("access.open_settings")) {
                    openPrivacySettings("ScreenCapture")
                }
                : .init(title: L10n.tr("access.allow")) {
                    Task {
                        _ = await SystemAudioAccess.request()
                        access = SystemAudioAccess.current
                        if access == .unknown { openPrivacySettings("ScreenCapture") }
                    }
                },
            boxed: boxed
        )
        .onReceive(timer) { _ in access = SystemAudioAccess.current }
    }
}
