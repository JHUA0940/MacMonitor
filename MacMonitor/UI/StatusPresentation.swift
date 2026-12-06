import AppKit

@MainActor
final class StatusPresentation {
    private struct Label: Equatable {
        let text: String
        var unit = ""
    }

    private struct Cell: Equatable {
        let symbols: [String]
        let labels: [Label]

        var isNetwork: Bool { symbols.count == 2 }
    }

    private struct CellLayout {
        let icons: [NSImage?]
        let labels: [NSAttributedString]
        let iconWidth: CGFloat
        let textOffset: CGFloat
        let width: CGFloat
    }

    private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
    private let unitFont = NSFont.systemFont(ofSize: 8.5, weight: .regular)
    private var renderedCells: [Cell] = []
    private var renderedCompact = false
    private var lastAccessibility = ""
    private var lastHelp = ""
    private var symbols: [String: NSImage] = [:]

    func update(_ item: NSStatusItem, preferences: Preferences, snapshot: Snapshot) {
        guard let button = item.button else { return }
        let t = preferences.language.text
        let format = ReadingFormat(language: preferences.language)
        let compact = preferences.compact
        var cells: [Cell] = []
        var spoken = ["MacMonitor"]
        for module in preferences.visibleModules {
            switch module {
            case .network:
                let down = snapshot.network?.rate?.download
                let up = snapshot.network?.rate?.upload
                func speed(_ value: Double?) -> Label {
                    let parts = format.rateComponents(value, compact: compact)
                    return Label(text: parts.number, unit: parts.unit)
                }
                cells.append(Cell(symbols: ["arrow.up", "arrow.down"], labels: [speed(up), speed(down)]))
                spoken += [t("Upload") + " " + (up.map { format.rate($0) } ?? t("Unavailable")),
                           t("Download") + " " + (down.map { format.rate($0) } ?? t("Unavailable"))]
            case .cpu, .memory:
                let value = module == .cpu ? snapshot.cpu?.used : snapshot.memory?.fraction
                let text = format.percent(value)
                cells.append(Cell(symbols: [module.symbol], labels: [Label(text: text)]))
                spoken.append(t(module.label) + " " + (value == nil ? t("Unavailable") : text))
            case .thermal:
                let label = snapshot.thermal.map { t($0.label) } ?? "—"
                cells.append(Cell(symbols: [module.symbol], labels: [Label(text: label)]))
                spoken.append(t(module.label) + " " + (snapshot.thermal == nil ? t("Unavailable") : label))
            }
        }
        if cells.isEmpty {
            cells = [Cell(symbols: ["gauge.with.dots.needle.50percent"], labels: [])]
        }

        let accessibility = spoken.joined(separator: ", ")
        if accessibility != lastAccessibility {
            button.setAccessibilityLabel(accessibility)
            lastAccessibility = accessibility
        }
        let help = t(preferences.enabled.isEmpty ? "Open MacMonitor commands" : "Open monitoring details")
        if help != lastHelp {
            button.setAccessibilityHelp(help)
            lastHelp = help
        }
        guard renderedCells != cells || renderedCompact != compact else { return }
        renderedCells = cells
        renderedCompact = compact

        let layouts = cells.map { layout($0, compact: compact) }
        let spacing: CGFloat = compact ? 4 : 6
        let width = layouts.reduce(0) { $0 + $1.width } + CGFloat(layouts.count - 1) * spacing
        // Menu bar height is a system metric (22 pt on notched displays); derive every vertical position from it.
        let height = max(item.statusBar?.thickness ?? 22, 18)
        let size = NSSize(width: width, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            var x: CGFloat = 0
            for layout in layouts {
                for (index, icon) in layout.icons.enumerated() {
                    let centerY = layout.icons.count == 1 ? height / 2 : (index == 0 ? height * 0.73 : height * 0.27)
                    if let icon {
                        let iconX = x + (layout.iconWidth - icon.size.width) / 2
                        icon.draw(at: NSPoint(x: iconX, y: centerY - icon.size.height / 2),
                                  from: .zero, operation: .sourceOver, fraction: 1)
                    }
                    if layout.labels.indices.contains(index) {
                        let label = layout.labels[index]
                        label.draw(at: NSPoint(x: x + layout.textOffset, y: centerY - label.size().height / 2))
                    }
                }
                x += layout.width + spacing
            }
            return true
        }
        image.isTemplate = true
        button.image = image
    }

    private func layout(_ cell: Cell, compact: Bool) -> CellLayout {
        let icons: [NSImage?] = cell.symbols.map { name in
            if let symbol = symbols[name] { return symbol }
            let size: CGFloat = cell.isNetwork ? 8 : 12
            let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration)
            symbols[name] = symbol
            return symbol
        }
        let iconWidth = ceil(icons.compactMap { $0?.size.width }.max() ?? 0)
        let font = cell.isNetwork ? speedFont : valueFont
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        func styled(_ label: Label) -> NSAttributedString {
            let text = NSMutableAttributedString(string: label.text, attributes: attributes)
            if !label.unit.isEmpty {
                let suffix = compact ? label.unit : "\u{202F}" + label.unit
                text.append(NSAttributedString(string: suffix, attributes: [.font: unitFont, .foregroundColor: NSColor.black]))
            }
            return text
        }
        let labels = cell.labels.map(styled)
        let textWidth = labels.map { $0.size().width }.max() ?? 0
        let gap: CGFloat = cell.isNetwork || compact ? 2 : 3
        let textOffset = labels.isEmpty ? iconWidth : iconWidth + gap
        return CellLayout(icons: icons, labels: labels, iconWidth: iconWidth,
                          textOffset: textOffset, width: ceil(textOffset + textWidth))
    }
}
