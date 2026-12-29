// xcrun swiftc -parse-as-library Sources/LockMic/{UI/HUDContentView,UI/HUDHoldKind,Util/L10n,CallSync/CallService,CallSync/CompositeCallService}.swift Tests/AccessibleControlRegression.swift -o build/accessible-control-test
// build/accessible-control-test
import AppKit

@MainActor
private final class TestCall: CallService {
    let id = CallServiceID.teams
    var hasActiveCall = false
    var status: CallServiceStatus { hasActiveCall ? .inCall : .off }
    var appDetected = true
    var callCount: Int { hasActiveCall ? 1 : 0 }
    var backgroundCallTabs = 0
    var onEvent: ((CallServiceEvent) -> Void)?
    var writes: [Bool] = []
    func observedMuted(truth: Bool) -> Bool? { writes.last }
    func start() { hasActiveCall = true }
    func stop() { hasActiveCall = false }
    func push(muted: Bool) { writes.append(muted) }
}

@main
enum AccessibleControlRegression {
    @MainActor static func main() {
        _ = NSApplication.shared
        let web = TestCall()
        let desktop = TestCall()
        let service = CompositeCallService(id: .teams, children: [web, desktop])
        web.start()
        service.push(muted: true)
        precondition(web.writes == [true] && desktop.writes.isEmpty)
        desktop.start()
        service.push(muted: false)
        precondition(web.writes == [true, false] && desktop.writes == [false])
        web.onEvent?(.init(muted: true, inCall: true))
        web.onEvent?(.init(muted: true, inCall: true))
        precondition(desktop.writes.last == true)
        desktop.stop()
        web.onEvent?(.init(muted: false, inCall: true))
        precondition(desktop.writes == [false, true])

        let view = HUDContentView(frame: NSRect(x: 0, y: 0, width: 230, height: 230))
        var presses = 0
        view.onToggle = { presses += 1 }
        view.configureToast(muted: false)
        precondition(!view.accessibilityPerformPress())
        view.isInteractive = true
        view.configureToast(muted: false)
        let outer = NSPoint(x: 20, y: 115)
        precondition(view.hitTest(outer) == nil)
        view.configureToast(muted: true, large: true, highContrast: true)
        precondition(view.hitTest(outer) === view)
        precondition(view.accessibilityRole() == .button)
        precondition(view.accessibilityLabel() == L10n.menuUnmuteMic)
        precondition(view.accessibilityPerformPress() && presses == 1)
        view.configureToast(muted: false)
        precondition(view.accessibilityLabel() == L10n.menuMuteMic)
        precondition(view.hitTest(outer) == nil)
        print("Accessible control and call opt-out checks passed")
    }
}
