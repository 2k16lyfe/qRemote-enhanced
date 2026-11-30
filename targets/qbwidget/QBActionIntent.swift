import AppIntents
import WidgetKit

/// Button action run from the widget. Carries the server details itself because
/// the widget can't share settings with the app (no App Groups on a free Apple ID).
struct QBActionIntent: AppIntent {
    static var title: LocalizedStringResource { "qBittorrent Action" }
    static var isDiscoverable: Bool { false }

    @Parameter(title: "URL") var url: String
    @Parameter(title: "Username") var username: String
    @Parameter(title: "Password") var password: String
    @Parameter(title: "Allow self-signed") var insecure: Bool
    @Parameter(title: "Action") var action: String   // "pause" | "resume" | "alt"

    init() {}

    init(config: QBConfig, action: String) {
        self.url = config.url
        self.username = config.username
        self.password = config.password
        self.insecure = config.insecure
        self.action = action
    }

    func perform() async throws -> some IntentResult {
        let client = QBClient(config: QBConfig(url: url, username: username, password: password, insecure: insecure))
        switch action {
        case "pause": try await client.pauseAll()
        case "resume": try await client.resumeAll()
        case "alt": try await client.toggleAltSpeed()
        default: break
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
        WidgetCenter.shared.reloadTimelines(ofKind: "QBControl")
        return .result()
    }
}
