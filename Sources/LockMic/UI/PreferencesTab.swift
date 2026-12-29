import Foundation

enum PreferencesTab: String, CaseIterable, Identifiable, Hashable {
    case general
    case appearance
    case accessibility
    case devices
    case recording
    case alerts
    case calls
    case keyboard
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return L10n.tabGeneral
        case .appearance: return L10n.tabAppearance
        case .accessibility: return L10n.tabAccessibility
        case .devices: return L10n.tabDevices
        case .recording: return L10n.tabRecording
        case .alerts: return L10n.tabAlerts
        case .calls: return L10n.tabCalls
        case .keyboard: return L10n.tabKeyboard
        case .about: return L10n.tabAbout
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .accessibility: return "accessibility"
        case .devices: return "mic.fill"
        case .recording: return "record.circle"
        case .alerts: return "bell"
        case .calls: return "arrow.triangle.2.circlepath"
        case .keyboard: return "keyboard"
        case .about: return "info.circle"
        }
    }
}
