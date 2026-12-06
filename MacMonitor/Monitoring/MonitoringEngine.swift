import Dispatch
import Foundation

struct Schedule: Sendable {
    struct Job: Equatable, Sendable {
        var interval: Int
        var deadline: Double
    }

    private(set) var jobs: [Module: Job] = [:]

    mutating func configure(_ intervals: [Module: Int], at now: Double) {
        jobs = intervals.mapValues { Job(interval: $0, deadline: now) }.reduce(into: [:]) { result, entry in
            let (module, newJob) = entry
            result[module] = jobs[module]?.interval == newJob.interval ? jobs[module] : newJob
        }
    }

    mutating func takeDue(at now: Double) -> [Module] {
        let due = Module.allCases.filter { jobs[$0].map { $0.deadline <= now } ?? false }
        for module in due {
            guard var job = jobs[module] else { continue }
            let period = Double(job.interval)
            job.deadline += (floor((now - job.deadline) / period) + 1) * period
            jobs[module] = job
        }
        return due
    }

    var nextDeadline: Double? { jobs.values.map(\.deadline).min() }

    /// The shortest interval among the jobs due at the next deadline; it bounds the allowed leeway.
    var nextInterval: Int? {
        guard let next = nextDeadline else { return nil }
        return jobs.values.filter { $0.deadline == next }.map(\.interval).min()
    }

    /// A wider leeway lets the system coalesce timers; rates use the measured elapsed time, so
    /// sampling later never skews them. 1 s intervals keep a tight 250 ms, longer ones get 500 ms.
    var leeway: DispatchTimeInterval? {
        nextInterval.map { .milliseconds(min(500, max(120, $0 * 250))) }
    }
}

// Every mutable property is confined to the serial queue. Callbacks carry only Sendable values.
final class MonitoringEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "MacMonitor.sampling", qos: .utility)
    private let deliver: @Sendable (Snapshot, Int, Int) -> Void
    private var network = NetworkMonitor()
    private var cpu = CPUMonitor()
    private var memory = MemoryMonitor()
    private var thermal = ThermalMonitor()
    private var generation = 0
    private var detailsGeneration = 0
    private var details = false
    private var active: Set<Module> = []
    private var history: [Module: History] = [:]
    private var schedule = Schedule()
    private var timer: DispatchSourceTimer?
    private var lastSnapshot: Snapshot?
    private var networkDetails: NetworkReading?
    private var listenerID: [Module: UUID] = [:]

    init(deliver: @escaping @Sendable (Snapshot, Int, Int) -> Void) {
        self.deliver = deliver
    }

    func configure(_ modules: Set<Module>, intervals: [Module: Int], generation: Int) {
        queue.async { [self] in
            self.generation = generation
            for module in active.subtracting(modules) { stop(module) }
            for module in modules.subtracting(active) { start(module) }
            active = modules
            schedule.configure(intervals.filter { modules.contains($0.key) }, at: uptimeSeconds())
            lastSnapshot = nil
            tick()
        }
    }

    func setDetails(_ enabled: Bool, generation: Int) {
        queue.async { [self] in
            details = enabled
            detailsGeneration = generation
            networkDetails = enabled ? network.detailedReading() : nil
            publish()
        }
    }

    private func start(_ module: Module) {
        switch module {
        case .network: network.start()
        case .cpu: cpu.start()
        case .memory:
            memory.start()
            let id = UUID()
            listenerID[.memory] = id
            memory.observePressure(on: queue) { [weak self] in
                guard let self, listenerID[.memory] == id else { return }
                memory.pressureChanged()
                publish()
            }
        case .thermal:
            let id = UUID()
            listenerID[.thermal] = id
            thermal.start { [weak self] in
                guard let self else { return }
                queue.async { [weak self] in
                    guard let self, listenerID[.thermal] == id else { return }
                    thermal.sample()
                    publish()
                }
            }
        }
    }

    private func stop(_ module: Module) {
        listenerID[module] = nil
        history[module] = nil
        switch module {
        case .network:
            network.stop()
            networkDetails = nil
        case .cpu: cpu.stop()
        case .memory: memory.stop()
        case .thermal: thermal.stop()
        }
    }

    private func tick() {
        dispatchPrecondition(condition: .onQueue(queue))
        autoreleasepool {
            for module in schedule.takeDue(at: uptimeSeconds()) {
                switch module {
                case .network:
                    network.sample()
                    let rate = network.reading?.rate
                    record(module, primary: rate?.download, secondary: rate?.upload)
                    if details { networkDetails = network.detailedReading() }
                case .cpu:
                    cpu.sample()
                    record(module, primary: cpu.reading?.used)
                case .memory:
                    memory.sample()
                    record(module, primary: memory.reading?.fraction)
                case .thermal: break
                }
            }
            publish()
        }
        armNextTick()
    }

    private func record(_ module: Module, primary: Double?, secondary: Double? = nil) {
        history[module, default: History()].append(
            HistoryPoint(time: uptimeSeconds(), primary: primary, secondary: secondary)
        )
    }

    private func publish() {
        let now = details ? uptimeSeconds() : 0
        let value = Snapshot(network: details ? networkDetails : network.reading, cpu: cpu.reading,
                             memory: memory.reading, thermal: thermal.reading,
                             histories: details ? history.mapValues { $0.points(at: now) } : [:],
                             time: now)
        guard value != lastSnapshot else { return }
        lastSnapshot = value
        deliver(value, generation, detailsGeneration)
    }

    private func armNextTick() {
        guard let next = schedule.nextDeadline else {
            timer?.cancel()
            timer = nil
            return
        }
        if timer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.activate()
        }
        timer?.schedule(deadline: .now() + max(0, next - uptimeSeconds()), leeway: schedule.leeway ?? .milliseconds(120))
    }
}
