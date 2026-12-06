import Darwin
import Dispatch
import Foundation
import SystemConfiguration

struct InterfaceCounters: Equatable {
    let received: UInt64
    let sent: UInt64
}

struct LinkID: Hashable {
    let index: UInt16
    let name: String
    let address: [UInt8]
}

struct NetworkBaseline {
    let time: Double
    let counters: [LinkID: InterfaceCounters]

    func rate(since old: Self) -> NetworkRate? {
        let elapsed = time - old.time
        guard elapsed.isFinite, elapsed > 0 else { return nil }
        if counters.isEmpty { return NetworkRate(download: 0, upload: 0) }

        var download = 0.0
        var upload = 0.0
        var matched = false
        for (id, current) in counters {
            guard let previous = old.counters[id], current.received >= previous.received,
                  current.sent >= previous.sent else { continue }
            download += Double(current.received - previous.received)
            upload += Double(current.sent - previous.sent)
            matched = true
        }
        guard matched, (download / elapsed).isFinite, (upload / elapsed).isFinite else { return nil }
        return NetworkRate(download: download / elapsed, upload: upload / elapsed)
    }
}

struct RouteLink {
    let id: LinkID
    let active: Bool
    let counters: InterfaceCounters

    static func read(_ bytes: UnsafeRawBufferPointer) -> [Self]? {
        var links: [Self] = []
        var offset = 0
        let headerSize = MemoryLayout<if_msghdr2>.size
        guard let dataOffset = MemoryLayout<sockaddr_dl>.offset(of: \sockaddr_dl.sdl_data) else { return nil }

        while offset < bytes.count {
            guard bytes.count - offset >= 4 else { return nil }
            let length = Int(bytes.loadUnaligned(fromByteOffset: offset, as: UInt16.self))
            guard length >= 4, length <= bytes.count - offset else { return nil }
            defer { offset += length }
            guard bytes[offset + 2] == RTM_VERSION, bytes[offset + 3] == RTM_IFINFO2 else { continue }
            guard length >= headerSize + dataOffset else { return nil }
            let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
            // IFINFO2 records with RTA_IFP put the link sockaddr immediately after the header.
            guard header.ifm_addrs == RTA_IFP else { continue }
            let address = offset + headerSize
            guard bytes[address + 1] == AF_LINK else { continue }
            let addressLength = Int(bytes[address])
            let nameLength = Int(bytes[address + 5])
            let hardwareLength = Int(bytes[address + 6])
            guard addressLength <= length - headerSize,
                  dataOffset + nameLength + hardwareLength <= addressLength, nameLength > 0 else { return nil }

            let start = address + dataOffset
            let nameEnd = start + nameLength
            guard let name = String(bytes: bytes[start..<nameEnd], encoding: .utf8) else { continue }
            let hardware = Array(bytes[nameEnd..<(nameEnd + hardwareLength)])
            let mask = IFF_UP | IFF_RUNNING
            let active = header.ifm_flags & mask == mask && header.ifm_flags & IFF_LOOPBACK == 0
            let counters = InterfaceCounters(received: header.ifm_data.ifi_ibytes, sent: header.ifm_data.ifi_obytes)
            links.append(Self(id: LinkID(index: header.ifm_index, name: name, address: hardware),
                              active: active, counters: counters))
        }
        return links
    }
}

struct NetworkMonitor: PeriodicMonitor {
    private var buffer: [UInt8] = []
    private var baseline: NetworkBaseline?
    private var ethernetLinks: Set<LinkID> = []
    private var physicalNames: Set<String> = []
    private var connectedNames: Set<String> = []
    private(set) var reading: NetworkReading?

    mutating func start() { reset() }
    mutating func stop() { reset() }

    mutating func reset() {
        buffer.removeAll()
        baseline = nil
        ethernetLinks.removeAll()
        physicalNames.removeAll()
        connectedNames.removeAll()
        reading = nil
    }

    mutating func sample() {
        guard let links = routingLinks() else {
            baseline = nil
            connectedNames.removeAll()
            reading = nil
            return
        }

        // 'en' is only used as a prefilter. SystemConfiguration supplies hardware classification.
        let candidates = links.filter { link in
            link.id.name.hasPrefix("en") && !link.id.name.dropFirst(2).isEmpty
                && link.id.name.dropFirst(2).allSatisfy(\.isASCII) && link.id.name.dropFirst(2).allSatisfy(\.isNumber)
        }
        let identities = Set(candidates.map(\.id))
        if identities != ethernetLinks {
            guard let names = Self.physicalInterfaces() else {
                baseline = nil
                connectedNames.removeAll()
                reading = nil
                return
            }
            ethernetLinks = identities
            physicalNames = names
        }
        var counters: [LinkID: InterfaceCounters] = [:]
        for link in candidates where link.active && physicalNames.contains(link.id.name) {
            counters[link.id] = link.counters
        }
        connectedNames = Set(counters.keys.map(\.name))
        let current = NetworkBaseline(time: uptimeSeconds(), counters: counters)
        let rate = counters.isEmpty ? NetworkRate(download: 0, upload: 0) : baseline.flatMap {
            current.rate(since: $0)
        }
        baseline = current
        reading = NetworkReading(rate: rate, connected: !counters.isEmpty, interfaces: [])
    }

    func detailedReading() -> NetworkReading? {
        guard let reading else { return nil }
        return NetworkReading(rate: reading.rate, connected: reading.connected,
                              interfaces: Self.addresses(for: connectedNames))
    }

    private mutating func routingLinks() -> [RouteLink]? {
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        for _ in 0..<2 {
            if buffer.isEmpty {
                var needed = 0
                guard sysctl(&mib, u_int(mib.count), nil, &needed, nil, 0) == 0,
                      needed > 0, needed <= 1_048_576 else { return nil }
                buffer = [UInt8](repeating: 0, count: needed + 4096)
            }
            var size = buffer.count
            let status = buffer.withUnsafeMutableBytes { storage in
                sysctl(&mib, u_int(mib.count), storage.baseAddress, &size, nil, 0)
            }
            if status == 0, size <= buffer.count {
                return buffer.withUnsafeBytes { RouteLink.read(UnsafeRawBufferPointer(rebasing: $0[..<size])) }
            }
            guard errno == ENOMEM else { return nil }
            buffer.removeAll()
        }
        return nil
    }

    private static func physicalInterfaces() -> Set<String>? {
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return nil }
        let types = [kSCNetworkInterfaceTypeEthernet, kSCNetworkInterfaceTypeIEEE80211,
                     kSCNetworkInterfaceTypeWWAN] as [CFString]
        return Set(interfaces.compactMap { interface in
            guard SCNetworkInterfaceGetInterface(interface) == nil,
                  let type = SCNetworkInterfaceGetInterfaceType(interface),
                  types.contains(where: { CFEqual($0, type) }),
                  let name = SCNetworkInterfaceGetBSDName(interface) else { return nil }
            return name as String
        })
    }

    private static func addresses(for names: Set<String>) -> [NetworkInterface] {
        guard !names.isEmpty else { return [] }
        var list: UnsafeMutablePointer<ifaddrs>?
        var addresses: [String: Set<String>] = [:]
        if getifaddrs(&list) == 0, let first = list {
            defer { freeifaddrs(first) }
            var next: UnsafeMutablePointer<ifaddrs>? = first
            while let entry = next {
                let info = entry.pointee
                next = info.ifa_next
                guard let rawName = info.ifa_name, let name = String(validatingCString: rawName),
                      names.contains(name), let address = info.ifa_addr,
                      address.pointee.sa_family == AF_INET || address.pointee.sa_family == AF_INET6 else { continue }
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(address, socklen_t(address.pointee.sa_len),
                                         &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
                if result == 0, let terminator = host.firstIndex(of: 0) {
                    let text = String(decoding: host[..<terminator].map { UInt8(bitPattern: $0) }, as: UTF8.self)
                    addresses[name, default: []].insert(text)
                }
            }
        }
        return names.sorted().map { NetworkInterface(name: $0, addresses: addresses[$0, default: []].sorted()) }
    }
}

func uptimeSeconds() -> Double {
    Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
}
