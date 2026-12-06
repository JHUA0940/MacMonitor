import Observation
import SwiftUI

@MainActor @Observable
final class DetailsModel {
    var snapshot: Snapshot

    init(_ snapshot: Snapshot) {
        self.snapshot = snapshot
    }
}

struct DetailsView: View {
    let preferences: Preferences
    let model: DetailsModel
    let close: () -> Void
    let settings: (SettingsPage) -> Void
    let quit: () -> Void

    private var snapshot: Snapshot { model.snapshot }
    private var format: ReadingFormat { ReadingFormat(language: preferences.language) }
    private func t(_ key: String) -> String { preferences.language.text(key) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("MacMonitor").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(t("Close"))
                    .help(t("Close"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()
            // No custom background: the system popover material (Liquid Glass) shows through.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(preferences.visibleModules) { module in
                        section(module)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        if module != preferences.visibleModules.last { Divider() }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.top)

            Divider()
            HStack {
                Button(t("Settings…")) { settings(.general) }
                    .keyboardShortcut(",", modifiers: .command)
                Button(t("About")) { settings(.about) }
                Spacer()
                Button(t("Quit"), action: quit)
                    .keyboardShortcut("q", modifiers: .command)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .onExitCommand(perform: close)
        .transaction { $0.animation = nil }
    }

    // MARK: Sections

    private func section(_ module: Module) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Label(t(module.label), systemImage: module.symbol)
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                primary(module)
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
            }
            switch module {
            case .network: network
            case .cpu: cpu
            case .memory: memory
            case .thermal: thermal
            }
        }
    }

    /// The one number a person glances at, set at the right of the section title.
    @ViewBuilder private func primary(_ module: Module) -> some View {
        switch module {
        case .network:
            HStack(spacing: 8) {
                speed(snapshot.network?.rate?.download, symbol: "arrow.down", label: "Download")
                speed(snapshot.network?.rate?.upload, symbol: "arrow.up", label: "Upload")
            }
        case .cpu:
            Text(format.percent(snapshot.cpu?.used, compact: false))
        case .memory:
            Text(format.percent(snapshot.memory?.fraction, compact: false))
        case .thermal:
            Text(snapshot.thermal.map { t($0.label) } ?? "—")
        }
    }

    private func speed(_ value: Double?, symbol: String, label: String) -> some View {
        HStack(spacing: 3) {
            Image(systemName: symbol).font(.caption2).foregroundStyle(.secondary)
            Text(format.rate(value))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t(label))
        .accessibilityValue(value.map { format.rate($0) } ?? t("Unavailable"))
    }

    private var network: some View {
        VStack(alignment: .leading, spacing: 8) {
            trend(.network)
            metric("Download peak", format.rate(snapshot.histories[.network]?.compactMap(\.primary).max()))
            metric("Upload peak", format.rate(snapshot.histories[.network]?.compactMap(\.secondary).max()))
            if snapshot.network?.connected == false {
                Text(t("No active physical interface")).font(.callout).foregroundStyle(.secondary)
            }
            if let interfaces = snapshot.network?.interfaces, !interfaces.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(interfaces, id: \.name) { interface in
                            metric(interface.name, interface.addresses.isEmpty ? "—" : interface.addresses.joined(separator: "\n"))
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Text(t("Interfaces and Local IP")).font(.callout)
                }
            }
            Text(t("Physical Wi-Fi and Ethernet links. VPN traffic is counted at the physical link."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var cpu: some View {
        let reading = snapshot.cpu
        return VStack(alignment: .leading, spacing: 8) {
            SegmentedBar(segments: [
                (reading?.user ?? 0, .accentColor),
                (reading?.system ?? 0, .accentColor.opacity(0.55)),
                (reading?.nice ?? 0, .accentColor.opacity(0.3)),
                (reading?.idle ?? 0, SegmentedBar.track),
            ])
            metric("User", format.percent(reading?.user, compact: false))
            metric("System", format.percent(reading?.system, compact: false))
            metric("Nice", format.percent(reading?.nice, compact: false))
            metric("Idle", format.percent(reading?.idle, compact: false))
            trend(.cpu)
        }
    }

    private var memory: some View {
        let reading = snapshot.memory
        let total = Double(reading?.total ?? 0)
        func share(_ bytes: UInt64?) -> Double { total > 0 ? Double(bytes ?? 0) / total : 0 }
        let wired = share(reading?.wired), compressed = share(reading?.compressed)
        let other = max(0, share(reading?.used) - wired - compressed)
        return VStack(alignment: .leading, spacing: 8) {
            SegmentedBar(segments: [(wired, .accentColor), (compressed, .accentColor.opacity(0.6)),
                                    (other, .accentColor.opacity(0.3)), (share(reading?.available), SegmentedBar.track)])
            metric("Memory Used", format.bytes(reading?.used))
            metric("Available", format.bytes(reading?.available))
            metric("Wired", format.bytes(reading?.wired))
            metric("Compressed", format.bytes(reading?.compressed))
            metric("Cached Files (estimate)", format.bytes(reading?.cached))
            metric("Purgeable", format.bytes(reading?.purgeable))
            metric("Active", format.bytes(reading?.active))
            metric("Inactive", format.bytes(reading?.inactive))
            metric("Swap Used", format.bytes(reading?.swap))
            metric("Memory Pressure", reading?.pressure.map { t($0.label) } ?? t("Not yet reported by the system"))
                .help(t("macOS reports memory pressure only when its level changes."))
            trend(.memory)
        }
    }

    private var thermal: some View {
        let state = snapshot.thermal
        let activeIndex = state.flatMap { ThermalReading.allCases.firstIndex(of: $0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 3) {
                ForEach(Array(ThermalReading.allCases.enumerated()), id: \.offset) { offset, level in
                    Capsule().fill(color(level))
                        .frame(height: 5)
                        .frame(maxWidth: .infinity)
                        .opacity(activeIndex.map { offset <= $0 } ?? false ? 1 : 0.25)
                }
            }
            .accessibilityHidden(true)
            metric("System Thermal State", state.map { t($0.label) } ?? t("Unavailable"))
            Text(t("System-reported thermal pressure. Updated when macOS reports a change."))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func color(_ level: ThermalReading) -> Color {
        switch level {
        case .nominal: .green
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(t(label)).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t(label))
        .accessibilityValue(value)
    }

    private func trend(_ module: Module) -> some View {
        let points = snapshot.histories[module] ?? []
        let network = module == .network
        let ceiling = network ? max(1, points.map { max($0.primary ?? 0, $0.secondary ?? 0) }.max() ?? 1) : 1
        let primary = points.compactMap(\.primary)
        let secondary = points.compactMap(\.secondary)
        let summary = network
            ? t("Download peak") + " " + format.rate(primary.max()) + ", "
                + t("Upload peak") + " " + format.rate(secondary.max())
            : t("Minimum") + " " + format.percent(primary.min()) + ", "
                + t("Peak") + " " + format.percent(primary.max())
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(t("Last 60 seconds"))
                Spacer()
                if network { Text(t("Download · Upload (dashed)")) }
            }
            .font(.caption).foregroundStyle(.secondary)
            TrendPlot(points: points, time: snapshot.time, ceiling: ceiling, network: network)
                .frame(height: 44)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(t(module.label) + ", " + t("Last 60 seconds"))
        .accessibilityValue(primary.isEmpty && secondary.isEmpty ? t("Awaiting samples") : summary)
    }
}

/// A thin proportional bar drawn with plain shapes; the remainder uses the system quaternary fill.
private struct SegmentedBar: View {
    static let track = Color(NSColor.quaternaryLabelColor)
    let segments: [(fraction: Double, color: Color)]

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, segment in
                    Rectangle().fill(segment.color).frame(width: max(0, segment.fraction) * proxy.size.width)
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
    }
}

private struct TrendPlot: NSViewRepresentable {
    let points: [HistoryPoint]
    let time: Double
    let ceiling: Double
    let network: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func makeNSView(context: Context) -> TrendDrawing {
        TrendDrawing()
    }

    func updateNSView(_ view: TrendDrawing, context: Context) {
        view.update(.init(points: points, time: time, ceiling: ceiling,
                          network: network, increasedContrast: contrast == .increased))
    }
}

private final class TrendDrawing: NSView {
    struct Input: Equatable {
        let points: [HistoryPoint]
        let time: Double
        let ceiling: Double
        let network: Bool
        let increasedContrast: Bool
    }

    private var input: Input?
    override var isFlipped: Bool { true }

    func update(_ input: Input) {
        guard self.input != input else { return }
        self.input = input
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let input, bounds.width >= 4, bounds.height >= 4 else { return }
        let baseline = bounds.height - 1
        let axis = NSBezierPath()
        axis.move(to: CGPoint(x: 0, y: baseline))
        axis.line(to: CGPoint(x: bounds.width, y: baseline))
        NSColor.labelColor.withAlphaComponent(input.increasedContrast ? 0.55 : 0.22).setStroke()
        axis.lineWidth = 1
        axis.stroke()

        drawSeries(\.primary, input: input, baseline: baseline,
                   color: input.increasedContrast ? .labelColor : .controlAccentColor, dashed: false)
        if input.network {
            drawSeries(\.secondary, input: input, baseline: baseline, color: .labelColor, dashed: true)
        }
    }

    private func drawSeries(_ values: KeyPath<HistoryPoint, Double?>, input: Input,
                            baseline: CGFloat, color: NSColor, dashed: Bool) {
        let lines = NSBezierPath()
        lines.lineWidth = input.increasedContrast ? 2 : 1.5
        lines.lineCapStyle = .round
        if dashed { lines.setLineDash([3, 3], count: 2, phase: 0) }
        let dots = NSBezierPath()
        var previous: CGPoint?
        var count = 0

        func finishSegment() {
            if count == 1, let previous {
                dots.appendOval(in: CGRect(x: previous.x - 1.5, y: previous.y - 1.5, width: 3, height: 3))
            }
            previous = nil
            count = 0
        }

        for point in input.points {
            guard let value = point[keyPath: values] else { finishSegment(); continue }
            let fraction = min(1, max(0, 1 - (input.time - point.time) / History.duration))
            let x = 2 + fraction * (bounds.width - 4)
            let y = baseline - min(1, max(0, value / input.ceiling)) * (baseline - 2)
            let location = CGPoint(x: x, y: y)
            if previous == nil { lines.move(to: location) } else { lines.line(to: location) }
            previous = location
            count += 1
        }
        finishSegment()
        color.setStroke()
        lines.stroke()
        color.setFill()
        dots.fill()
    }
}
