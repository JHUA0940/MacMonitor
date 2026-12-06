import AppKit
import Foundation
import Observation

enum Appearance: String, CaseIterable {
    case system = "System", light = "Light", dark = "Dark"

    @MainActor var appKit: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

enum Language: String, CaseIterable {
    case system = "System", english = "en", chinese = "zh-Hans"

    var label: String {
        switch self {
        case .system: "System"
        case .english: "English"
        case .chinese: "简体中文"
        }
    }

    var bundle: Bundle {
        guard self != .system, let path = Bundle.main.path(forResource: rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }

    var locale: Locale {
        self == .system ? .autoupdatingCurrent : Locale(identifier: rawValue)
    }

    func text(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

@MainActor @Observable
final class Preferences {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    private(set) var enabled: Set<Module>
    private(set) var order: [Module]
    private(set) var intervals: [Module: Int]
    private(set) var compact: Bool
    private(set) var appearance: Appearance
    private(set) var language: Language

    nonisolated static let defaultIntervals = Dictionary(uniqueKeysWithValues: Module.allCases.compactMap { module in
        module.defaultInterval.map { (module, $0) }
    })

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = Set((defaults.stringArray(forKey: "modules") ?? ["network"]).compactMap(Module.init(rawValue:)))
        let storedOrder = (defaults.stringArray(forKey: "moduleOrder") ?? []).compactMap(Module.init(rawValue:))
        var seen: Set<Module> = []
        order = (storedOrder + Module.allCases).filter { seen.insert($0).inserted }
        intervals = Dictionary(uniqueKeysWithValues: Self.defaultIntervals.map { module, seconds in
            let stored = defaults.integer(forKey: module.rawValue + "Interval")
            return (module, module.intervals.contains(stored) ? stored : seconds)
        })
        compact = defaults.bool(forKey: "compact")
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        language = Language(rawValue: defaults.string(forKey: "language") ?? "") ?? .system

        // Argument-domain overrides make reproducible runtime checks possible without writing preferences.
        let arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        if let sample = arguments["monitorModules"] as? String {
            enabled = Set(sample.split(separator: ",").compactMap { Module(rawValue: String($0)) })
        }
        if let value = arguments["monitorAppearance"] as? String, let appearance = Appearance(rawValue: value) {
            self.appearance = appearance
        }
        if let value = arguments["monitorLanguage"] as? String, let language = Language(rawValue: value) {
            self.language = language
        }
        if let value = arguments["monitorCompact"] as? String {
            compact = value == "1"
        }
    }

    var visibleModules: [Module] { order.filter { enabled.contains($0) } }

    func setEnabled(_ module: Module, _ value: Bool) {
        if value { enabled.insert(module) } else { enabled.remove(module) }
        defaults.set(visibleModules.map(\.rawValue), forKey: "modules")
        onChange?()
    }

    func move(_ module: Module, by distance: Int) {
        guard let index = order.firstIndex(of: module), order.indices.contains(index + distance) else { return }
        order.swapAt(index, index + distance)
        defaults.set(order.map(\.rawValue), forKey: "moduleOrder")
        onChange?()
    }

    func setInterval(_ interval: Int, for module: Module) {
        guard module.intervals.contains(interval) else { return }
        intervals[module] = interval
        defaults.set(interval, forKey: module.rawValue + "Interval")
        onChange?()
    }

    func setCompact(_ value: Bool) {
        compact = value
        defaults.set(value, forKey: "compact")
        onChange?()
    }

    func setAppearance(_ value: Appearance) {
        appearance = value
        defaults.set(value.rawValue, forKey: "appearance")
        onChange?()
    }

    func setLanguage(_ value: Language) {
        language = value
        defaults.set(value.rawValue, forKey: "language")
        onChange?()
    }

    func restore() {
        enabled = [.network]
        order = Module.allCases
        intervals = Self.defaultIntervals
        compact = false
        appearance = .system
        language = .system
        let keys = ["modules", "moduleOrder", "compact", "appearance", "language"]
            + Self.defaultIntervals.keys.map { $0.rawValue + "Interval" }
        for key in keys { defaults.removeObject(forKey: key) }
        onChange?()
    }
}

extension Module {
    var label: String {
        switch self {
        case .network: "Network"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .thermal: "Thermal State"
        }
    }

    var symbol: String {
        switch self {
        case .network: "arrow.up.arrow.down"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .thermal: "thermometer.medium"
        }
    }
}

extension ThermalReading {
    var label: String { rawValue.capitalized }
}

extension MemoryPressure {
    var label: String { rawValue.capitalized }
}

struct ReadingFormat {
    static let menuRateOverflow = 1_000_000_000_000.0

    let language: Language

    func percent(_ fraction: Double?, compact: Bool = true) -> String {
        guard let fraction else { return "—" }
        return fraction.formatted(.percent.precision(.fractionLength(compact ? 0 : 1)).locale(language.locale))
    }

    func rate(_ value: Double?) -> String {
        guard var value, value.isFinite, value >= 0 else { return "—" }
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var unit = 0
        while value >= 999.5 && unit < units.count - 1 {
            value /= 1000
            unit += 1
        }
        let places = unit != 0 && value < 9.95 ? 1 : 0
        return rateNumber(value, places: places) + " " + units[unit]
    }

    func menuRateComponents(_ value: Double?, compact: Bool) -> (number: String, unit: String) {
        guard let value, value.isFinite, value >= 0 else { return ("—", "") }
        if value >= Self.menuRateOverflow {
            return ("≥" + rateNumber(1, places: 0), compact ? "T" : "TB/s")
        }

        let units = compact ? ["K", "M", "G"] : ["KB/s", "MB/s", "GB/s"]
        var scaled = value / 1_000
        var unit = 0
        while scaled >= 1_000 && unit < units.count - 1 {
            scaled /= 1_000
            unit += 1
        }
        let tenths = (scaled * 10).rounded() / 10
        if tenths < 100 {
            return (rateNumber(tenths, places: 1), units[unit])
        }
        // Show at most three digits until the actual reading reaches the next unit.
        return (rateNumber(min(scaled, 999), places: 0), units[unit])
    }

    private func rateNumber(_ value: Double, places: Int) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(places)).locale(language.locale))
    }

    func bytes(_ value: UInt64?) -> String {
        guard let value else { return "—" }
        return Int64(clamping: value).formatted(.byteCount(style: .memory).locale(language.locale))
    }
}
