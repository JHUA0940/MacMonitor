import AppKit
import CoreText

@MainActor
final class StatusPresentation {
    private struct Label: Equatable {
        let text: String
        var unit = ""
    }

    private struct Cell: Equatable {
        let module: Module?
        let symbols: [String]
        let labels: [Label]

        var isNetwork: Bool { symbols.count == 2 }
    }

    private struct Symbol {
        let image: NSImage
        let left: CGFloat
        let width: CGFloat

        init(_ image: NSImage) {
            self.image = image
            // Measure the visible symbol once at Retina scale. SF Symbols include
            // transparent margins that vary independently of their point size.
            let pixelsWide = Int(ceil(image.size.width * 2))
            let pixelsHigh = Int(ceil(image.size.height * 2))
            guard let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ), let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
                left = 0
                width = image.size.width
                return
            }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = graphics
            image.draw(in: NSRect(x: 0, y: 0, width: pixelsWide, height: pixelsHigh))
            NSGraphicsContext.restoreGraphicsState()
            let painted = (0..<pixelsWide).filter { x in
                (0..<pixelsHigh).contains { y in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.25 }
            }
            if let first = painted.first, let last = painted.last {
                left = CGFloat(first) / 2
                width = CGFloat(last - first + 1) / 2
            } else {
                left = 0
                width = image.size.width
            }
        }
    }

    private struct Readout {
        let text: NSAttributedString
        let bounds: CGRect
        let height: CGFloat

        init(_ text: NSAttributedString) {
            self.text = text
            let size = text.size()
            height = size.height
            let ink = CTLineGetImageBounds(CTLineCreateWithAttributedString(text), nil)
            bounds = ink.isEmpty ? CGRect(origin: .zero, size: size) : ink
        }
    }

    private struct CellLayout {
        let icons: [Symbol?]
        let readouts: [Readout]
        let iconWidth: CGFloat
        let textOffset: CGFloat
        let textWidth: CGFloat
        let width: CGFloat
        let reservedWidth: CGFloat
    }

    private struct DisplayStyle: Equatable {
        let compact: Bool
        let language: Language
        let locale: Locale
    }

    private let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    private let speedFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
    private let unitFont = NSFont.systemFont(ofSize: 8.5, weight: .regular)
    private var renderedCells: [Cell] = []
    private var renderedStyle: DisplayStyle?
    private var lastAccessibility = ""
    private var lastHelp = ""
    private var symbols: [String: Symbol] = [:]
    private var textWidths: [Module: CGFloat] = [:]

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
                    let parts = format.menuRateComponents(value, compact: compact)
                    return Label(text: parts.number, unit: parts.unit)
                }
                cells.append(Cell(module: module, symbols: ["arrow.up", "arrow.down"], labels: [speed(up), speed(down)]))
                spoken += [t("Upload") + " " + (up.map { format.rate($0) } ?? t("Unavailable")),
                           t("Download") + " " + (down.map { format.rate($0) } ?? t("Unavailable"))]
            case .cpu, .memory:
                let value = module == .cpu ? snapshot.cpu?.used : snapshot.memory?.fraction
                let text = format.percent(value)
                cells.append(Cell(module: module, symbols: [module.symbol], labels: [Label(text: text)]))
                spoken.append(t(module.label) + " " + (value == nil ? t("Unavailable") : text))
            case .thermal:
                let label = snapshot.thermal.map { t($0.label) } ?? "—"
                cells.append(Cell(module: module, symbols: [module.symbol], labels: [Label(text: label)]))
                spoken.append(t(module.label) + " " + (snapshot.thermal == nil ? t("Unavailable") : label))
            }
        }
        if cells.isEmpty {
            cells = [Cell(module: nil, symbols: ["gauge.with.dots.needle.50percent"], labels: [])]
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
        let language = preferences.language
        let style = DisplayStyle(compact: compact, language: language,
                                 locale: language == .system ? .current : language.locale)
        guard renderedCells != cells || renderedStyle != style else { return }
        if renderedStyle != style {
            textWidths.removeAll(keepingCapacity: true)
            renderedStyle = style
        }
        renderedCells = cells

        let layouts = cells.map { layout($0, compact: compact, format: format) }
        let spacing: CGFloat = compact ? 4 : 6
        let totalSpacing = CGFloat(layouts.count - 1) * spacing
        let width = ceil(layouts.reduce(totalSpacing) { $0 + $1.reservedWidth })
        let contentWidth = layouts.reduce(totalSpacing) { $0 + $1.width }
        // Menu bar height is a system metric (22 pt on notched displays); derive every vertical position from it.
        let height = max(item.statusBar?.thickness ?? 22, 18)
        let size = NSSize(width: width, height: height)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            var x = (width - contentWidth) / 2
            for layout in layouts {
                for (index, icon) in layout.icons.enumerated() {
                    let centerY = layout.icons.count == 1 ? height / 2 : (index == 0 ? height * 0.73 : height * 0.27)
                    if let icon {
                        let iconX = x + (layout.iconWidth - icon.width) / 2 - icon.left
                        icon.image.draw(at: NSPoint(x: iconX, y: centerY - icon.image.size.height / 2),
                                        from: .zero, operation: .sourceOver, fraction: 1)
                    }
                    if layout.readouts.indices.contains(index) {
                        let readout = layout.readouts[index]
                        let scale = readout.bounds.width > layout.textWidth ? layout.textWidth / readout.bounds.width : 1
                        context.saveGState()
                        context.translateBy(x: x + layout.textOffset, y: centerY - readout.height / 2)
                        context.scaleBy(x: scale, y: 1)
                        readout.text.draw(at: NSPoint(x: -readout.bounds.minX, y: 0))
                        context.restoreGState()
                    }
                }
                x += layout.width + spacing
            }
            return true
        }
        image.isTemplate = true
        button.image = image
    }

    private func layout(_ cell: Cell, compact: Bool, format: ReadingFormat) -> CellLayout {
        let icons: [Symbol?] = cell.symbols.map { name in
            if let symbol = symbols[name] { return symbol }
            let size: CGFloat = cell.isNetwork ? 8 : 12
            let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
            guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { return nil }
            let symbol = Symbol(image)
            symbols[name] = symbol
            return symbol
        }
        let iconWidth = icons.compactMap { $0?.width }.max() ?? 0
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
        guard let module = cell.module else {
            return CellLayout(icons: icons, readouts: [], iconWidth: iconWidth,
                              textOffset: 0, textWidth: 0, width: iconWidth, reservedWidth: iconWidth)
        }
        let textWidth: CGFloat
        if let cached = textWidths[module] {
            textWidth = cached
        } else {
            let samples = widthSamples(for: module, compact: compact, format: format) + [Label(text: "—")]
            textWidth = ceil(samples.map { Readout(styled($0)).bounds.width }.max() ?? 0)
            textWidths[module] = textWidth
        }
        let gap: CGFloat = cell.isNetwork || compact ? 2 : 3
        let labelStart = iconWidth > 0 ? iconWidth + gap : 0
        let readouts = cell.labels.map { Readout(styled($0)) }
        let visibleTextWidth = min(textWidth, readouts.map(\.bounds.width).max() ?? 0)
        return CellLayout(icons: icons, readouts: readouts, iconWidth: iconWidth,
                          textOffset: labelStart, textWidth: textWidth,
                          width: labelStart + visibleTextWidth, reservedWidth: labelStart + textWidth)
    }

    private func widthSamples(for module: Module, compact: Bool, format: ReadingFormat) -> [Label] {
        switch module {
        case .network:
            // 99.9 includes the localized decimal separator and three tabular digits.
            return [99_900, 99_900_000, 99_900_000_000, ReadingFormat.menuRateOverflow].map {
                let parts = format.menuRateComponents($0, compact: compact)
                return Label(text: parts.number, unit: parts.unit)
            }
        case .cpu, .memory:
            // Most readings are two digits. Fit 100% within the same width.
            return [Label(text: format.percent(0.99))]
        case .thermal:
            return ThermalReading.allCases.map { Label(text: format.language.text($0.label)) }
        }
    }
}
