import Darwin

struct CPUTicks: Equatable {
    let user: UInt32
    let system: UInt32
    let nice: UInt32
    let idle: UInt32

    func usage(since previous: Self) -> CPUReading? {
        // The public counters are 32-bit. Accept only a crossing near the wrap boundary.
        func delta(_ current: UInt32, _ old: UInt32) -> UInt64? {
            if current >= old { return UInt64(current - old) }
            guard old > UInt32.max - 1_000_000, current < 1_000_000 else { return nil }
            return UInt64(current &- old)
        }

        guard let u = delta(user, previous.user), let s = delta(system, previous.system),
              let n = delta(nice, previous.nice), let i = delta(idle, previous.idle) else { return nil }
        let total = Double(u + s + n + i)
        guard total > 0 else { return nil }
        return CPUReading(user: Double(u) / total, system: Double(s) / total,
                          nice: Double(n) / total, idle: Double(i) / total)
    }
}

struct CPUMonitor: PeriodicMonitor {
    private var baseline: CPUTicks?
    private(set) var reading: CPUReading?

    mutating func start() { reset() }
    mutating func stop() { reset() }

    mutating func reset() {
        baseline = nil
        reading = nil
    }

    mutating func sample() {
        let host = mach_host_self()
        guard host != MACH_PORT_NULL else { reset(); return }
        defer { mach_port_deallocate(mach_task_self_, host) }

        var info = host_cpu_load_info_data_t()
        let capacity = MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { reset(); return }

        // Public CPU_STATE_* constants map to user, system, idle and nice, in that order.
        let ticks = CPUTicks(user: info.cpu_ticks.0, system: info.cpu_ticks.1,
                             nice: info.cpu_ticks.3, idle: info.cpu_ticks.2)
        reading = baseline.flatMap { ticks.usage(since: $0) }
        baseline = ticks
    }
}
