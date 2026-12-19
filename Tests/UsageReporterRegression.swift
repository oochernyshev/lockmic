// xcrun swiftc -parse-as-library Sources/LockMic/Core/{AppInstallMethod,UsageReporter}.swift Tests/UsageReporterRegression.swift -o build/usage-regression
// build/usage-regression
import Foundation

// Shadow Foundation's transport and defaults only in this standalone test executable.
final class URLSession {
    static var hits = [[String: String]]()
    init(configuration: URLSessionConfiguration) {}
    struct Task { func resume() {} }
    func dataTask(with request: URLRequest, completionHandler: (Data?, URLResponse?, Error?) -> Void) -> Task {
        let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        Self.hits.append(Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) }))
        completionHandler(nil, nil, nil)
        return Task()
    }
}

enum UserDefaults {
    static let name = "LockMicTest." + UUID().uuidString
    static let standard = Foundation.UserDefaults(suiteName: name)!
}

@main
enum UsageReporterRegression {
    @MainActor static func main() {
        defer { UserDefaults.standard.removePersistentDomain(forName: UserDefaults.name) }
        UsageReporter.record(.toggle, source: .keyboard)
        UsageReporter.start(isFirstLaunch: true, shareEnabled: false, hudMode: .visible)
        UsageReporter.flush()
        precondition(URLSession.hits.isEmpty && UserDefaults.standard.string(forKey: "usage.clientId") == nil)
        UsageReporter.setShareEnabled(true)
        UsageReporter.setShareEnabled(false)
        UsageReporter.record(.mute, source: .menu)
        UsageReporter.setShareEnabled(true)
        UsageReporter.record(.toggle, source: .keyboard)
        UsageReporter.flush()
        UsageReporter.start(isFirstLaunch: false, shareEnabled: true, hudMode: .visible)
        UsageReporter.start(isFirstLaunch: true, shareEnabled: true, hudMode: .visible) // existing ID
        precondition(URLSession.hits.map { $0["en"] } == ["first_launch", "action_toggle", "app_quit", "app_start", "app_start"])
        precondition(Set(URLSession.hits.compactMap { $0["cid"] }).count == 1)
        precondition(URLSession.hits.allSatisfy { $0["ep.install_method"] == AppInstallMethod.detect().rawValue })
        precondition([AppInstallMethod.appStore, .homebrew, .direct, .unknown].map(\.rawValue) == ["app_store", "homebrew", "direct", "unknown"])
        UserDefaults.standard.removePersistentDomain(forName: UserDefaults.name)
        UsageReporter.start(isFirstLaunch: false, shareEnabled: false, hudMode: .visible)
        UsageReporter.setShareEnabled(true)
        precondition(URLSession.hits.count == 5)
        print("PASS: consent, first launch, upgrades, repeat launches and installation methods")
    }
}
