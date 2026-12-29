import SwiftUI

struct PreferencesAccessibilityPage: View {
    @ObservedObject var preferences: PreferencesStore

    var body: some View {
        PreferencesChrome.sectionCard {
            PreferencesChrome.sectionHeader(L10n.tabAccessibility)
            AccessibleControlOptions(preferences: preferences)
        }
    }
}

struct AccessibleControlOptions: View {
    @ObservedObject var preferences: PreferencesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.tr("accessibility.large"), isOn: $preferences.largeHUD)
            Toggle(L10n.tr("accessibility.contrast"), isOn: $preferences.highContrastHUD)
            Toggle(L10n.tr("accessibility.speak"), isOn: $preferences.speakMuteState)
            if preferences.speakMuteState {
                PreferencesChrome.caption(L10n.tr("accessibility.speak.privacy"))
            }
        }
    }
}
