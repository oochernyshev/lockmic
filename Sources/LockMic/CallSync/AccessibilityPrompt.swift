import AppKit
import ApplicationServices

@MainActor
enum AccessibilityPrompt {
    /// A system prompt can be suppressed after a previous decision. Always provide
    /// a direct route to the pane and show manual instructions in the calling view.
    static func openSettings() {
        guard !AXIsProcessTrusted() else { return }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        for path in [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        ] {
            if let url = URL(string: path), NSWorkspace.shared.open(url) { break }
        }
    }
}
