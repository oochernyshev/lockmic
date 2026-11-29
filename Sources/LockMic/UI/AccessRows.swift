import AppKit
import ApplicationServices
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
                    .focusable(false)
                    .focusEffectDisabled()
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
    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        AccessRow(
            granted: granted,
            neededIcon: "hand.raised.fill",
            title: granted ? "Accessibility access granted" : "Accessibility access needed",
            detail: "Lets LockMic sync mute with Meet, Teams and Zoom.",
            action: .init(title: "Allow Access…") { AccessibilityPrompt.requestNow() },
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
            detail: "Lets LockMic show the countdown before your meetings.",
            action: action,
            boxed: boxed
        )
        .onAppear { meetings.refreshAccess() }
        .onReceive(timer) { _ in meetings.refreshAccess() }
    }

    private var title: String {
        switch meetings.access {
        case .granted: return "Calendar access granted"
        case .notDetermined: return "Calendar access needed"
        case .denied: return "Calendar access is off"
        case .restricted: return "Calendar access is restricted"
        }
    }

    private var action: AccessRow.Action? {
        switch meetings.access {
        case .granted: return nil
        case .notDetermined: return .init(title: "Allow Access…") { meetings.requestAccessAndEnable() }
        case .denied, .restricted: return .init(title: "Open Settings…") { meetings.openPrivacySettings() }
        }
    }
}

/// Opens the first System Settings privacy URL that works (Settings and the older Preferences pane).
private func openPrivacySettings(_ urls: [String]) {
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
            title: access == .granted ? "Microphone access granted"
                : access == .denied ? "Microphone access is off" : "Microphone access needed",
            detail: "Lets LockMic record your voice.",
            action: access == .denied
                ? .init(title: "Open Settings…") {
                    openPrivacySettings([
                        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone",
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
                    ])
                }
                : .init(title: "Allow Access…") {
                    Task {
                        _ = await SessionPermissions.requestMicrophoneAccess()
                        access = SessionPermissions.liveMicrophoneAccess()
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
            title: access == .granted ? "System audio access granted"
                : access == .denied ? "System audio access is off" : "System audio access needed",
            detail: "Lets LockMic record what you hear, such as other call participants.",
            action: access == .denied
                ? .init(title: "Open Settings…") {
                    openPrivacySettings([
                        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture",
                        "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                    ])
                }
                : .init(title: "Allow Access…") {
                    Task {
                        _ = await SystemAudioAccess.request()
                        access = SystemAudioAccess.current
                    }
                },
            boxed: boxed
        )
        .onReceive(timer) { _ in access = SystemAudioAccess.current }
    }
}
