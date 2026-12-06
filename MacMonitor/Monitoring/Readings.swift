import Foundation

enum Module: String, CaseIterable, Sendable, Identifiable {
    case network, cpu, memory, thermal

    var id: Self { self }

    var intervals: [Int] {
        switch self {
        case .network, .cpu: [1, 2, 3, 5]
        case .memory: [2, 5, 10, 30]
        case .thermal: []
        }
    }

    var defaultInterval: Int? {
        switch self {
        case .network, .cpu: 2
        case .memory: 5
        case .thermal: nil
        }
    }
}

struct NetworkRate: Equatable, Sendable {
    var download: Double
    var upload: Double
}

struct NetworkInterface: Equatable, Sendable {
    let name: String
    let addresses: [String]
}

struct NetworkReading: Equatable, Sendable {
    let rate: NetworkRate?
    let connected: Bool
    let interfaces: [NetworkInterface]
}

struct CPUReading: Equatable, Sendable {
    let user: Double
    let system: Double
    let nice: Double
    let idle: Double

    var used: Double { min(1, user + system + nice) }
}

enum MemoryPressure: String, Equatable, Sendable {
    case normal, warning, critical
}

struct MemoryReading: Equatable, Sendable {
    let total: UInt64
    let used: UInt64
    let wired: UInt64
    let compressed: UInt64
    let cached: UInt64
    let purgeable: UInt64
    let active: UInt64
    let inactive: UInt64
    let swap: UInt64?
    var pressure: MemoryPressure?

    var available: UInt64 { total - used }
    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

enum ThermalReading: String, CaseIterable, Equatable, Sendable {
    case nominal, fair, serious, critical
}

struct HistoryPoint: Equatable, Sendable {
    let time: Double
    let primary: Double?
    var secondary: Double? = nil
}

struct History: Sendable {
    static let duration = 60.0
    private var storage = [HistoryPoint?](repeating: nil, count: 64)
    private var next = 0
    private var count = 0

    mutating func append(_ point: HistoryPoint) {
        storage[next] = point
        next = (next + 1) % storage.count
        count = min(count + 1, storage.count)
    }

    func points(at time: Double) -> [HistoryPoint] {
        let oldest = (next + storage.count - count) % storage.count
        return (0..<count).compactMap { offset in
            guard let point = storage[(oldest + offset) % storage.count],
                  time - point.time <= Self.duration else { return nil }
            return point
        }
    }
}

struct Snapshot: Equatable, Sendable {
    var network: NetworkReading?
    var cpu: CPUReading?
    var memory: MemoryReading?
    var thermal: ThermalReading?
    var histories: [Module: [HistoryPoint]] = [:]
    var time: Double = 0
}

protocol PeriodicMonitor {
    mutating func start()
    mutating func stop()
    mutating func reset()
    mutating func sample()
}
