import AppKit
import ApplicationServices
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var preferences: PreferencesStore
    @ObservedObject var mic: MicController
    let testMute: () -> Void
    @ObservedObject var meetings: MeetingAlertCoordinator
    let finish: () -> Void

    #if DEBUG
    // Debug builds: `-LockMicDebugPage 3` opens the wizard on that page (used to screenshot translations).
    @State private var page = UserDefaults.standard.integer(forKey: "LockMicDebugPage")
#else
    @State private var page = 0
#endif
    @State private var askedAccessibility = false
    @State private var askedCalendar = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                ForEach(0..<6, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Color.accentColor : Color.secondary.opacity(0.22))
                        .frame(width: index == page ? 28 : 8, height: 8)
                        .animation(.easeInOut(duration: 0.2), value: page)
                }
            }
            .padding(.top, 22)

            Group {
                switch page {
                case 0: welcomePage
                case 1: analyticsPage
                case 2: hudPage
                case 3: syncPage
                case 4: alertsPage
                default: readyPage
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            HStack {
                if page > 0 {
                    Button(L10n.tr("onboarding.back")) { page -= 1 }
                }
                Spacer()
                if page == 0 {
                    Button(L10n.tr("onboarding.continue")) { page = 1 }
                        .keyboardShortcut(.defaultAction)
                } else if page == 1 {
                    Button(L10n.tr("onboarding.agree")) {
                        preferences.shareAnonymousUsage = true
                        page = 2
                    }
                        .keyboardShortcut(.defaultAction)
                } else if page >= 2 && page <= 4 {
                    Button(L10n.tr("onboarding.continue")) { continueFromPage() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button(L10n.tr("onboarding.start")) {
                        preferences.hasCompletedOnboarding = true
                        finish()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
        .frame(width: 620, height: 660)
        .background(.ultraThinMaterial)
        .environment(\.layoutDirection, L10n.isRightToLeft ? .rightToLeft : .leftToRight)
    }

    /// "Preferences → General" with the translated names.
    private static func prefsPath(_ tab: String) -> String {
        "\(L10n.preferencesTitle) → \(tab)"
    }

    /// On the Sync and Alerts pages the permission is asked first; the page changes on the next press.
    private func continueFromPage() {
        if page == 3, !askedAccessibility, !AXIsProcessTrusted(),
           preferences.syncWebEnabled || preferences.syncTeamsAppEnabled || preferences.syncZoomAppEnabled {
            askedAccessibility = true
            AccessibilityPrompt.requestNow()
            return
        }
        if page == 4, !askedCalendar, preferences.meetingAlertsEnabled, meetings.access == .notDetermined {
            askedCalendar = true
            meetings.requestAccessAndEnable()
            return
        }
        page += 1
    }

    private var welcomePage: some View {
        VStack(spacing: 20) {
            PreferencesAppIcon(size: 92, muted: true)
            VStack(spacing: 8) {
                Text(L10n.tr("onboarding.welcome.title"))
                    .font(.system(size: 28, weight: .bold))
                Text(L10n.tr("onboarding.welcome.subtitle"))
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 14) {
                onboardingFeature("mic.slash.fill", L10n.tr("onboarding.welcome.f1"))
                onboardingFeature("arrow.left.arrow.right", L10n.tr("onboarding.welcome.f2"))
                onboardingFeature("keyboard", L10n.tr("onboarding.welcome.f3"))
                onboardingFeature("waveform", L10n.tr("onboarding.welcome.f4"))
            }
            .frame(maxWidth: 410, alignment: .leading)
        }
        .padding(36)
    }

    private var analyticsPage: some View {
        VStack(spacing: 14) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(.tint)
            Text(L10n.tr("onboarding.analytics.title"))
                .font(.system(size: 25, weight: .bold))
            Text(L10n.tr("onboarding.analytics.body"))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 470)

            VStack(alignment: .leading, spacing: 10) {
                Label(L10n.tr("onboarding.analytics.shared"), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.primary)
                Label(L10n.tr("onboarding.analytics.never"), systemImage: "lock.shield.fill")
                    .foregroundStyle(.primary)
            }
            .font(.callout)
            .frame(maxWidth: 470, alignment: .leading)
            .padding(16)
            .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))

            Link(L10n.tr("onboarding.analytics.privacy"), destination: URL(string: "https://lockmic.com/privacy.html")!)
                .font(.callout)

        }
        .padding(26)
    }

    private var readyPage: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 42))
                .foregroundStyle(.green)
            VStack(spacing: 4) {
                Text(L10n.tr("onboarding.ready.title"))
                    .font(.system(size: 24, weight: .bold))
                Text(L10n.tr("onboarding.ready.subtitle"))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                controlRow(icon: "mic.slash.fill", title: L10n.tr("keyboard.toggle"), detail: L10n.tr("onboarding.ready.toggle.detail"), shortcut: "⇧⌘M")
                controlRow(icon: "hand.tap.fill", title: L10n.tr("onboarding.ready.momentary.title"), detail: L10n.tr("onboarding.ready.momentary.detail"), shortcut: "⌥Space")
                controlRow(icon: "record.circle", title: L10n.tr("keyboard.start_recording"), detail: L10n.tr("onboarding.ready.record.detail"), shortcut: "⇧⌘R")
            }
            .frame(maxWidth: 470)

            VStack(alignment: .leading, spacing: 4) {
                Toggle(L10n.tr("onboarding.ready.dock"), isOn: $preferences.showInDock)
                    .toggleStyle(.checkbox)
                    .fontWeight(.medium)
                Text(L10n.format("onboarding.ready.dock.caption", Self.prefsPath(L10n.tabGeneral)))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 446, alignment: .leading)
            .padding(10)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            Text(L10n.format("onboarding.ready.footer", Self.prefsPath(L10n.tabGeneral)))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    private var hudPage: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text(L10n.tr("onboarding.hud.title"))
                    .font(.system(size: 24, weight: .bold))
                Text(L10n.tr("onboarding.hud.subtitle"))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            ZStack {
                LinearGradient(
                    colors: [Color(red: 0.88, green: 0.94, blue: 0.96),
                             Color(red: 0.63, green: 0.76, blue: 0.79)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                OnboardingHUDPreview(muted: mic.effectiveMuted)
                    .frame(width: 156, height: 156)
                Button(action: testMute) {
                    Color.clear
                        .frame(width: 140, height: 140)
                        .contentShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(mic.effectiveMuted ? L10n.tr("onboarding.hud.help.unmute") : L10n.tr("onboarding.hud.help.mute"))
                .accessibilityLabel(mic.effectiveMuted ? L10n.tr("onboarding.hud.label.unmute") : L10n.tr("onboarding.hud.label.mute"))
            }
            .frame(width: 310, height: 176)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.18))
            }
            .shadow(color: .black.opacity(0.12), radius: 8, y: 3)

            Label(L10n.tr("onboarding.hud.try"), systemImage: "hand.tap.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 8) {
                Toggle(L10n.tr("general.options.hud"), isOn: $preferences.hudEnabled)
                    .toggleStyle(.checkbox)
                Toggle(L10n.tr("general.options.floating"), isOn: $preferences.hudFloating)
                    .toggleStyle(.checkbox)

                Text(L10n.format("onboarding.hud.caption", Self.prefsPath(L10n.tabGeneral)))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "display.2")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.tr("onboarding.hud.place.title"))
                            .font(.callout.weight(.semibold))
                        Text(L10n.format("onboarding.hud.place.body", L10n.menuFloatingHUD))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .frame(maxWidth: 520)
            .padding(12)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(14)
    }

    private var alertsPage: some View {
        VStack(spacing: 12) {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.tint)
            VStack(spacing: 4) {
                Text(L10n.tr("onboarding.alerts.title"))
                    .font(.system(size: 24, weight: .bold))
                Text(L10n.tr("onboarding.alerts.subtitle"))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 470)
            }

            MeetingAlertPreview(soundEnabled: preferences.meetingAlertSoundEnabled)
                .frame(maxWidth: 360)

            VStack(alignment: .leading, spacing: 10) {
                Toggle(L10n.tr("meetings.enable"), isOn: $preferences.meetingAlertsEnabled)
                .toggleStyle(.checkbox)
                .fontWeight(.medium)
                Toggle(L10n.tr("onboarding.alerts.sound"), isOn: $preferences.meetingAlertSoundEnabled)
                    .toggleStyle(.checkbox)
                    .disabled(!preferences.meetingAlertsEnabled)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(12)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Label(L10n.tr("onboarding.alerts.privacy"), systemImage: "lock.shield.fill")
                Label(L10n.format("onboarding.alerts.caption", Self.prefsPath(L10n.tabAlerts)), systemImage: "gearshape.fill")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 520, alignment: .leading)

            CalendarAccessRow(meetings: meetings)
                .frame(maxWidth: 544)
        }
        .padding(14)
    }

    private var syncPage: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.left.arrow.right.circle.fill")
                .font(.system(size: 44, weight: .medium))
                .foregroundStyle(.tint)
            VStack(spacing: 4) {
                Text(L10n.tr("onboarding.sync.title"))
                    .font(.system(size: 24, weight: .bold))
                Text(L10n.tr("onboarding.sync.subtitle"))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 470)
            }

            VStack(alignment: .leading, spacing: 10) {
                syncOption(
                    L10n.tr("sync.web"),
                    detail: L10n.tr("onboarding.sync.web.detail"),
                    isOn: $preferences.syncWebEnabled
                )
                Divider()
                syncOption(
                    L10n.tr("sync.teamsApp"),
                    detail: L10n.tr("onboarding.sync.teams.detail"),
                    isOn: $preferences.syncTeamsAppEnabled
                )
                Divider()
                syncOption(
                    L10n.tr("sync.zoomApp"),
                    detail: L10n.tr("onboarding.sync.zoom.detail"),
                    isOn: $preferences.syncZoomAppEnabled
                )
            }
            .frame(maxWidth: 520)
            .padding(12)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 6) {
                Label(L10n.tr("onboarding.sync.privacy"), systemImage: "lock.shield.fill")
                Label(L10n.format("onboarding.sync.caption", Self.prefsPath(L10n.tabCalls)), systemImage: "gearshape.fill")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: 520, alignment: .leading)

            AccessibilityAccessRow()
                .frame(maxWidth: 544)
        }
        .padding(14)
    }

    private func syncOption(_ title: String, detail: String, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(title, isOn: isOn)
                .toggleStyle(.checkbox)
                .fontWeight(.medium)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 20)
        }
    }

    private func onboardingFeature(_ icon: String, _ title: String) -> some View {
        Label {
            Text(title).font(.body.weight(.medium))
        } icon: {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 24)
        }
    }

    private func controlRow(icon: String, title: String, detail: String, shortcut: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(shortcut)
                .font(.system(.body, design: .rounded, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }
        .padding(9)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

}

/// Uses the production HUD view so onboarding always matches what appears on screen.
private struct OnboardingHUDPreview: NSViewRepresentable {
    let muted: Bool

    func makeNSView(context: Context) -> HUDContentView {
        let view = HUDContentView(frame: NSRect(x: 0, y: 0, width: 156, height: 156))
        view.configureToast(muted: muted)
        return view
    }

    func updateNSView(_ view: HUDContentView, context: Context) {
        view.configureToast(muted: muted)
    }
}
