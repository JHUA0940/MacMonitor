import Darwin
import Dispatch
import Foundation

struct MemoryPages {
    let internalPages: UInt32
    let wired: UInt32
    let compressed: UInt32
    let externalPages: UInt32
    let purgeable: UInt32
    let active: UInt32
    let inactive: UInt32

    func reading(total: UInt64, pageSize: UInt64, swap: UInt64?,
                 pressure: MemoryPressure?) -> MemoryReading? {
        guard total > 0, pageSize > 0, pageSize <= UInt64.max / (3 * UInt64(UInt32.max)) else {
            return nil
        }
        let anonymous = UInt64(internalPages) - UInt64(min(internalPages, purgeable))
        let used = (anonymous + UInt64(wired) + UInt64(compressed)) * pageSize
        return MemoryReading(total: total, used: min(total, used), wired: UInt64(wired) * pageSize,
                             compressed: UInt64(compressed) * pageSize,
                             cached: min(total, (UInt64(externalPages) + UInt64(purgeable)) * pageSize),
                             purgeable: UInt64(purgeable) * pageSize, active: UInt64(active) * pageSize,
                             inactive: UInt64(inactive) * pageSize, swap: swap, pressure: pressure)
    }
}

struct MemoryMonitor: PeriodicMonitor {
    private var source: DispatchSourceMemoryPressure?
    private var pressure: MemoryPressure?
    private(set) var reading: MemoryReading?

    mutating func start() { reset() }

    mutating func observePressure(on queue: DispatchQueue, handler: @escaping @Sendable () -> Void) {
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical],
                                                              queue: queue)
        source.setEventHandler(handler: handler)
        self.source = source
        source.activate()
    }

    mutating func pressureChanged() {
        guard let event = source?.data, !event.isEmpty else { return }
        if event.contains(.critical) {
            pressure = .critical
        } else if event.contains(.warning) {
            pressure = .warning
        } else if event.contains(.normal) {
            pressure = .normal
        }
        reading?.pressure = pressure
    }

    mutating func stop() {
        source?.cancel()
        source = nil
        reset()
    }

    mutating func reset() {
        reading = nil
        pressure = nil
    }

    mutating func sample() {
        let host = mach_host_self()
        guard host != MACH_PORT_NULL else { reading = nil; return }
        defer { mach_port_deallocate(mach_task_self_, host) }

        var info = vm_statistics64_data_t()
        let capacity = MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { reading = nil; return }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        let swapResult = sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0)
        let swapUsed = swapResult == 0 && swapSize == MemoryLayout<xsw_usage>.size ? swap.xsu_used : nil

        let pages = MemoryPages(internalPages: info.internal_page_count, wired: info.wire_count,
                                compressed: info.compressor_page_count, externalPages: info.external_page_count,
                                purgeable: info.purgeable_count, active: info.active_count,
                                inactive: info.inactive_count)
        reading = pages.reading(total: ProcessInfo.processInfo.physicalMemory, pageSize: UInt64(max(0, getpagesize())),
                                swap: swapUsed, pressure: pressure)
    }
}
