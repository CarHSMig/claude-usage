import SwiftUI
import WidgetKit

// Widget do Uso Claude (extensão WidgetKit montada pelo scripts/build-app.sh com swiftc, fora do SwiftPM).
// Lê o status.json que o app grava a cada atualização; o formato é o StatusSnapshot do UsoClaudeCore.

private struct Snapshot: Decodable {
    struct Entry: Decodable {
        let label: String
        let session: Int?
        let weekly: Int?
        let exhaustsAt: Date?
    }
    let generatedAt: Date
    let recommended: String?
    let accounts: [Entry]

    /// A extensão roda em sandbox: o caminho vem da pasta pessoal real (não a do contêiner),
    /// liberada só para leitura pela exceção temporária nos entitlements.
    static func load() -> Snapshot? {
        guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
        let url = URL(fileURLWithPath: String(cString: home))
            .appendingPathComponent("Library/Application Support/UsoClaude/status.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Snapshot.self, from: data)
    }
}

private struct UsageEntry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> UsageEntry { UsageEntry(date: Date(), snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (UsageEntry) -> Void) {
        completion(UsageEntry(date: Date(), snapshot: Snapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<UsageEntry>) -> Void) {
        let entry = UsageEntry(date: Date(), snapshot: Snapshot.load())
        // O app também pede recarga a cada atualização; isto é só a rede de segurança.
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(300))))
    }
}

private let ink = Color(white: 0.93)
private let muted = Color(white: 0.6)
private let track = Color(white: 0.24)
private let crit = Color(red: 0.95, green: 0.33, blue: 0.35)
private let warn = Color(red: 0.96, green: 0.65, blue: 0.14)

private struct Bar: View {
    let percent: Int
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(percent >= 90 ? crit : percent >= 80 ? warn : ink)
                    .frame(width: geo.size.width * CGFloat(min(percent, 100)) / 100)
            }
        }
        .frame(height: 5)
    }
}

private struct WidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: UsageEntry

    private var stale: Bool { entry.snapshot.map { entry.date.timeIntervalSince($0.generatedAt) > 900 } ?? true }

    var body: some View {
        Group {
            if let snapshot = entry.snapshot, !stale {
                if family == .systemSmall { small(snapshot) } else { medium(snapshot) }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Uso Claude").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                    Text("Sem dados recentes. Abra o app.").font(.system(size: 12)).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.165, green: 0.172, blue: 0.2), Color(red: 0.09, green: 0.094, blue: 0.11)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    private func small(_ snapshot: Snapshot) -> some View {
        let pick = snapshot.accounts.first { $0.label == snapshot.recommended } ?? snapshot.accounts.first
        return VStack(alignment: .leading, spacing: 0) {
            Text(pick.map { "Use \($0.label)" } ?? "Uso Claude").font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let pick, let session = pick.session, let weekly = pick.weekly {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(100 - session)").font(.system(size: 40, weight: .semibold).monospacedDigit()).foregroundStyle(ink)
                    Text("% livre").font(.system(size: 12, weight: .medium)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                VStack(spacing: 4) { Bar(percent: session); Bar(percent: weekly).opacity(0.7) }
            }
        }
    }

    private func medium(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Uso Claude").font(.system(size: 13, weight: .semibold)).foregroundStyle(ink)
                Spacer()
                if let pick = snapshot.recommended {
                    Text("Use \(pick)").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(red: 0.24, green: 0.84, blue: 0.55))
                }
            }
            ForEach(snapshot.accounts.prefix(3), id: \.label) { account in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(account.label).font(.system(size: 12, weight: .medium)).foregroundStyle(ink).lineLimit(1)
                        Spacer()
                        if let end = account.exhaustsAt {
                            Text("acaba ~\(end, format: .dateTime.hour().minute())").font(.system(size: 11)).foregroundStyle(crit)
                        } else if let session = account.session, let weekly = account.weekly {
                            Text("\(session)% · sem \(weekly)%").font(.system(size: 11).monospacedDigit()).foregroundStyle(muted)
                        } else {
                            Text("sem leitura").font(.system(size: 11)).foregroundStyle(muted)
                        }
                    }
                    if let session = account.session { Bar(percent: session) }
                }
            }
            Spacer(minLength: 0)
        }
    }
}

@main
struct UsoClaudeWidgets: WidgetBundle {
    var body: some Widget { UsageWidget() }
}

struct UsageWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "UsoClaudeUsage", provider: Provider()) { entry in
            WidgetView(entry: entry)
        }
        .configurationDisplayName("Uso do Claude")
        .description("Quanto resta de cada conta e qual usar agora.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
