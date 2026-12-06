import Foundation

struct ThermalMonitor {
    private var observer: (any NSObjectProtocol)?
    private(set) var reading: ThermalReading?

    mutating func start(handler: @escaping @Sendable () -> Void) {
        // Foundation requires reading thermalState before registering for changes.
        sample()
        observer = NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                                          object: nil, queue: nil) { _ in handler() }
        sample()
    }

    mutating func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        reset()
    }

    mutating func sample() {
        reading = switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: nil
        }
    }

    mutating func reset() { reading = nil }
}
