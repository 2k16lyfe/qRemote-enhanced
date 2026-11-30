import AppIntents
import SwiftUI
import WidgetKit

struct ServerIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "qBittorrent Server" }
    static var description: IntentDescription { IntentDescription("Enter your qBittorrent WebUI details.") }

    @Parameter(title: "WebUI URL", default: "http://192.168.1.10:8080")
    var url: String
    @Parameter(title: "Username")
    var username: String?
    @Parameter(title: "Password")
    var password: String?
    @Parameter(title: "Allow self-signed certificate", default: false)
    var insecure: Bool
}

struct StatsEntry: TimelineEntry {
    let date: Date
    let config: QBConfig
    let snapshot: QBSnapshot?
    let error: String?
}

struct StatsProvider: AppIntentTimelineProvider {
    private static let emptyConfig = QBConfig(url: "", username: "", password: "", insecure: false)

    func placeholder(in context: Context) -> StatsEntry {
        StatsEntry(date: .now, config: Self.emptyConfig,
                   snapshot: QBSnapshot(dl: 4_200_000, up: 800_000, downloading: 2, seeding: 5,
                                        paused: 0, total: 12, altSpeed: false, top: []),
                   error: nil)
    }

    func snapshot(for configuration: ServerIntent, in context: Context) async -> StatsEntry {
        await load(configuration)
    }

    func timeline(for configuration: ServerIntent, in context: Context) async -> Timeline<StatsEntry> {
        let entry = await load(configuration)
        return Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
    }

    private func load(_ c: ServerIntent) async -> StatsEntry {
        let cfg = QBConfig(url: c.url, username: c.username ?? "", password: c.password ?? "", insecure: c.insecure)
        do {
            return StatsEntry(date: .now, config: cfg, snapshot: try await QBClient(config: cfg).snapshot(), error: nil)
        } catch {
            return StatsEntry(date: .now, config: cfg, snapshot: nil, error: error.localizedDescription)
        }
    }
}

struct QBControlWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "QBControl", intent: ServerIntent.self, provider: StatsProvider()) { entry in
            ControlView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("qBittorrent")
        .description("Speeds, active torrents, and quick controls.")
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct ActionButton: View {
    let icon: String
    let title: String
    let intent: QBActionIntent
    var active = false
    var compact = false

    var body: some View {
        Button(intent: intent) {
            Group {
                if compact {
                    Image(systemName: icon)
                } else {
                    Label(title, systemImage: icon)
                }
            }
            .font(.caption.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(active ? Color.orange.opacity(0.35) : Color.primary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct ControlView: View {
    let entry: StatsEntry
    @Environment(\.widgetFamily) var family

    var body: some View {
        if let s = entry.snapshot {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: "arrow.down").font(.caption2)
                        Text(Fmt.short(s.dl)).font(.caption.bold())
                    }
                }
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Label(Fmt.speed(s.dl), systemImage: "arrow.down")
                    Label(Fmt.speed(s.up), systemImage: "arrow.up")
                    Text("\(s.downloading) downloading · \(s.seeding) seeding").font(.caption2)
                }
                .font(.caption.bold())
            case .accessoryInline:
                Text("↓\(Fmt.short(s.dl)) ↑\(Fmt.short(s.up))")
            case .systemMedium:
                mediumView(s)
            default:
                smallView(s)
            }
        } else if family == .accessoryInline {
            Text("qBit: no data")
        } else {
            VStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle")
                Text(entry.error ?? "No data").font(.caption).multilineTextAlignment(.center)
                Text("Edit widget to set server").font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private func pauseResume(_ s: QBSnapshot, compact: Bool) -> some View {
        let resume = s.shouldOfferResume
        return ActionButton(icon: resume ? "play.fill" : "pause.fill",
                            title: resume ? "Resume" : "Pause",
                            intent: QBActionIntent(config: entry.config, action: resume ? "resume" : "pause"),
                            compact: compact)
    }

    private func altSpeed(_ s: QBSnapshot, compact: Bool) -> some View {
        ActionButton(icon: "tortoise.fill", title: "Alt speed",
                     intent: QBActionIntent(config: entry.config, action: "alt"),
                     active: s.altSpeed, compact: compact)
    }

    private func smallView(_ s: QBSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(Fmt.speed(s.dl), systemImage: "arrow.down.circle.fill").foregroundStyle(.blue)
            Label(Fmt.speed(s.up), systemImage: "arrow.up.circle.fill").foregroundStyle(.green)
            Text("\(s.downloading) dl · \(s.seeding) seed").font(.caption2).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                pauseResume(s, compact: true)
                altSpeed(s, compact: true)
            }
        }
        .font(.caption.bold())
    }

    private func mediumView(_ s: QBSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(Fmt.speed(s.dl), systemImage: "arrow.down.circle.fill").foregroundStyle(.blue)
                Spacer(minLength: 0)
                Label(Fmt.speed(s.up), systemImage: "arrow.up.circle.fill").foregroundStyle(.green)
            }
            .font(.subheadline.bold())
            Text("\(s.downloading) downloading · \(s.seeding) seeding · \(s.paused) paused")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(s.top.prefix(2), id: \.hash) { t in
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.name).font(.caption).lineLimit(1)
                    ProgressView(value: t.progress)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                pauseResume(s, compact: false)
                altSpeed(s, compact: false)
            }
        }
    }
}
