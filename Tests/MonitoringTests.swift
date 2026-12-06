import AppKit
import Darwin
import Dispatch
import Foundation
import XCTest

final class MonitoringTests: XCTestCase {
    func testCPUTickRatiosAndCounterDiscontinuities() {
        let before = CPUTicks(user: 100, system: 10, nice: 5, idle: 40)
        let after = CPUTicks(user: 120, system: 18, nice: 7, idle: 110)
        let reading = after.usage(since: before)
        XCTAssertEqual(reading?.used ?? -1, 0.3, accuracy: 0.0001)
        XCTAssertEqual(reading?.idle, 0.7)
        XCTAssertNil(after.usage(since: after))
        XCTAssertNil(before.usage(since: after))
        let wrapStart = CPUTicks(user: .max - 9, system: 0, nice: 0, idle: 0)
        let wrapEnd = CPUTicks(user: 10, system: 0, nice: 0, idle: 80)
        XCTAssertEqual(wrapEnd.usage(since: wrapStart)?.used, 0.2)
    }

    func testNetworkTracksLinksIndependentlyAcrossDiscontinuities() {
        let link = LinkID(index: 1, name: "en0", address: [1])
        let reset = LinkID(index: 2, name: "en1", address: [2])
        let newLink = LinkID(index: 3, name: "en2", address: [3])
        let before = NetworkBaseline(time: 10, counters: [
            link: .init(received: UInt64.max - 10_000_000_000, sent: 1_000),
            reset: .init(received: 100_000, sent: 80_000)
        ])
        let after = NetworkBaseline(time: 12.5, counters: [
            link: .init(received: UInt64.max - 5_000_000_000, sent: 6_000),
            reset: .init(received: 1_000, sent: 1_000),
            newLink: .init(received: 9_000_000, sent: 9_000_000)
        ])
        XCTAssertEqual(after.rate(since: before), NetworkRate(download: 2_000_000_000, upload: 2_000))
        XCTAssertNil(after.rate(since: after))
        XCTAssertNil(NetworkBaseline(time: 14, counters: [newLink: .init(received: 1, sent: 1)]).rate(since: before))
        XCTAssertEqual(NetworkBaseline(time: 14, counters: [:]).rate(since: before)?.download, 0)
    }

    func testRouteParserRejectsTruncationAndSkipsUnknownMessages() {
        XCTAssertNil([UInt8](arrayLiteral: 0, 0, 0).withUnsafeBytes(RouteLink.read))
        XCTAssertNil([UInt8](arrayLiteral: 6, 0, 0, 0).withUnsafeBytes(RouteLink.read))
        XCTAssertNil([4, 0, UInt8(RTM_VERSION), UInt8(RTM_IFINFO2)].withUnsafeBytes(RouteLink.read))
        XCTAssertEqual([UInt8](arrayLiteral: 4, 0, 0, 0).withUnsafeBytes(RouteLink.read)?.count, 0)
    }

    func testMemorySeparatesFileCacheAndSwapFromUsed() {
        let pages = MemoryPages(internalPages: 400, wired: 100, compressed: 50, externalPages: 250,
                                purgeable: 100, active: 300, inactive: 200)
        let reading = pages.reading(total: 1_000_000, pageSize: 1_000, swap: 180_000, pressure: .warning)
        XCTAssertEqual(reading?.used, 450_000)
        XCTAssertEqual(reading?.available, 550_000)
        XCTAssertEqual(reading?.cached, 350_000)
        XCTAssertEqual(reading?.swap, 180_000)
        XCTAssertEqual(reading?.fraction, 0.45)
        XCTAssertNil(pages.reading(total: 1, pageSize: UInt64.max, swap: nil, pressure: nil))
    }

    func testHistoryRetainsOnlyRecentSamplesWithinFixedCapacity() {
        var history = History()
        for index in 0..<100 {
            history.append(HistoryPoint(time: Double(index) / 2, primary: Double(index)))
        }
        let points = history.points(at: 49.5)
        XCTAssertEqual(points.count, 64)
        XCTAssertEqual(points.first?.primary, 36)
        XCTAssertEqual(points.last?.primary, 99)
        XCTAssertEqual(history.points(at: 106).first?.time, 46)
        XCTAssertTrue(history.points(at: 110).isEmpty)
    }

    func testScheduleCombinationsAndCadence() {
        let modules = Module.allCases
        for bits in 0..<(1 << modules.count) {
            let enabled = modules.enumerated().filter { bits & (1 << $0.offset) != 0 }.map(\.element)
            let timers = Preferences.defaultIntervals.filter { enabled.contains($0.key) }
            var schedule = Schedule()
            schedule.configure(timers, at: 0)
            XCTAssertEqual(schedule.takeDue(at: 0), enabled.filter { $0 != .thermal })
            XCTAssertTrue(schedule.takeDue(at: 0).isEmpty)
            XCTAssertEqual(schedule.nextDeadline, timers.values.min().map(Double.init))
            schedule.configure([:], at: 1)
            XCTAssertNil(schedule.nextDeadline)
            XCTAssertTrue(schedule.takeDue(at: 100).isEmpty)
        }
        var schedule = Schedule()
        schedule.configure([.cpu: 2, .memory: 5], at: 10)
        XCTAssertEqual(schedule.takeDue(at: 10), [.cpu, .memory])
        XCTAssertEqual(schedule.takeDue(at: 15.1), [.cpu, .memory])
        XCTAssertEqual(schedule.nextDeadline, 16)
        schedule.configure([.cpu: 5, .memory: 5], at: 15.5)
        XCTAssertEqual(schedule.takeDue(at: 15.5), [.cpu])
        XCTAssertEqual(schedule.nextDeadline, 20)
    }

    func testEngineDoesNotSampleDisabledModulesWhileDetailsAreOpen() {
        let active = expectation(description: "Memory report while enabled")
        let stopped = expectation(description: "Empty report after all modules stop")
        let unwanted = expectation(description: "Unexpected report from an inactive module")
        unwanted.isInverted = true
        let engine = MonitoringEngine { snapshot, generation, detailsGeneration in
            if generation == 1, snapshot.memory != nil { active.fulfill() }
            if generation == 2, detailsGeneration == 0, snapshot == Snapshot() { stopped.fulfill() }
            if generation == 2, snapshot.network != nil || snapshot.cpu != nil
                || snapshot.memory != nil || snapshot.thermal != nil || !snapshot.histories.isEmpty {
                unwanted.fulfill()
            }
        }
        engine.configure([.memory], intervals: [.memory: 2], generation: 1)
        wait(for: [active], timeout: 2)
        engine.configure([], intervals: [:], generation: 2)
        wait(for: [stopped], timeout: 2)
        engine.setDetails(true, generation: 1)
        wait(for: [unwanted], timeout: 2.2)
    }

    @MainActor
    func testSettingsDefaultsPersistAndReset() throws {
        let suite = "MacMonitor.Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let initial = Preferences(defaults: defaults)
        XCTAssertEqual(initial.enabled, [.network])
        initial.setEnabled(.memory, true)
        initial.move(.memory, by: -1)
        initial.setInterval(30, for: .memory)
        initial.setCompact(true)
        initial.setLanguage(.chinese)
        let restored = Preferences(defaults: defaults)
        XCTAssertEqual(restored.visibleModules, [.network, .memory])
        XCTAssertEqual(restored.order, [.network, .memory, .cpu, .thermal])
        XCTAssertEqual(restored.intervals[.memory], 30)
        XCTAssertTrue(restored.compact)
        XCTAssertEqual(restored.language, .chinese)
        restored.restore()
        let fresh = Preferences(defaults: defaults)
        XCTAssertEqual(fresh.visibleModules, [.network])
        XCTAssertEqual(fresh.intervals[.memory], 5)
        XCTAssertFalse(fresh.compact)
        XCTAssertEqual(fresh.language, .system)
    }

    @MainActor
    func testStatusItemWidthFollowsSettingsInsteadOfReadings() throws {
        let suite = "MacMonitor.Tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Module.allCases.map(\.rawValue), forKey: "modules")
        defaults.set(["cpu", "memory", "network", "thermal"], forKey: "moduleOrder")
        let preferences = Preferences(defaults: defaults)
        let presentation = StatusPresentation()
        _ = NSApplication.shared
        let statusBar = NSStatusBar.system
        let item = statusBar.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = false
        defer { statusBar.removeStatusItem(item) }
        let button = try XCTUnwrap(item.button)

        func snapshot(upload: Double, download: Double, cpu: Double, memory: UInt64,
                      thermal: ThermalReading) -> Snapshot {
            Snapshot(network: NetworkReading(rate: NetworkRate(download: download, upload: upload),
                                             connected: true, interfaces: []),
                     cpu: CPUReading(user: cpu, system: 0, nice: 0, idle: 1 - cpu),
                     memory: MemoryReading(total: 100, used: memory, wired: 0, compressed: 0, cached: 0,
                                           purgeable: 0, active: 0, inactive: 0, swap: nil, pressure: nil),
                     thermal: thermal)
        }

        let samples = [
            Snapshot(),
            snapshot(upload: 0, download: 999, cpu: 0.08, memory: 9, thermal: .fair),
            snapshot(upload: 83_900, download: 18_900, cpu: 0.26, memory: 70, thermal: .nominal),
            snapshot(upload: 999_999, download: 1_000_000, cpu: 0.23, memory: 99, thermal: .serious),
            snapshot(upload: 99_900_000, download: 99_900_000_000, cpu: 1, memory: 100, thermal: .critical),
            snapshot(upload: .greatestFiniteMagnitude, download: 0, cpu: 0, memory: 0, thermal: .serious)
        ]
        var modeWidths: [CGFloat] = []
        for compact in [false, true] {
            preferences.setCompact(compact)
            presentation.update(item, preferences: preferences, snapshot: samples[0])
            let initial = try XCTUnwrap(button.image)
            modeWidths.append(initial.size.width)
            var previous = initial
            for sample in samples.dropFirst() {
                presentation.update(item, preferences: preferences, snapshot: sample)
                let image = try XCTUnwrap(button.image)
                XCTAssertEqual(image.size.width, initial.size.width)
                XCTAssertFalse(image === previous)
                previous = image
            }
        }
        XCTAssertLessThan(modeWidths[1], modeWidths[0])

        preferences.setEnabled(.network, false)
        presentation.update(item, preferences: preferences, snapshot: samples[0])
        XCTAssertLessThan(try XCTUnwrap(button.image).size.width, modeWidths[1])
    }

    func testMenuRateUsesKilobytesAndPromotesUnitsAtActualThresholds() {
        let format = ReadingFormat(language: .english)
        let limit = ReadingFormat.menuRateOverflow
        let samples: [(Double, String, String)] = [
            (0, "0.0", "KB/s"),
            (49, "0.0", "KB/s"),
            (50, "0.1", "KB/s"),
            (18_000, "18.0", "KB/s"),
            (99_900, "99.9", "KB/s"),
            (99_950, "100", "KB/s"),
            (999_999, "999", "KB/s"),
            (1_000_000, "1.0", "MB/s"),
            (1_000_000_000, "1.0", "GB/s"),
            (limit.nextDown, "999", "GB/s"),
            (limit, "≥1", "TB/s")
        ]
        for (rate, number, unit) in samples {
            let reading = format.menuRateComponents(rate, compact: false)
            XCTAssertEqual(reading.number, number, "Rate \(rate)")
            XCTAssertEqual(reading.unit, unit, "Rate \(rate)")
        }
        XCTAssertEqual(format.menuRateComponents(18_000, compact: true).unit, "K")
        XCTAssertEqual(format.menuRateComponents(nil, compact: false).number, "—")
        XCTAssertEqual(format.menuRateComponents(.infinity, compact: false).number, "—")
        XCTAssertEqual(format.rate(49), "49 B/s")
        XCTAssertEqual(format.rate(limit), "1000 GB/s")
    }

    func testLocalSystemReaders() {
        var cpu = CPUMonitor()
        cpu.start()
        cpu.sample()
        XCTAssertNil(cpu.reading)
        usleep(250_000)
        cpu.sample()
        XCTAssertNotNil(cpu.reading)

        var memory = MemoryMonitor()
        memory.start()
        memory.sample()
        XCTAssertGreaterThan(memory.reading?.total ?? 0, 0)

        var network = NetworkMonitor()
        network.start()
        network.sample()
        XCTAssertNotNil(network.reading)
        if network.reading?.connected == true {
            XCTAssertFalse(network.detailedReading()?.interfaces.isEmpty ?? true)
        }

        var thermal = ThermalMonitor()
        thermal.start {}
        XCTAssertNotNil(thermal.reading)
        thermal.stop()
        XCTAssertNil(thermal.reading)
    }

    func testTimerLeewayFollowsTheNextInterval() {
        var schedule = Schedule()
        XCTAssertNil(schedule.leeway)
        schedule.configure([.cpu: 1], at: 0)
        XCTAssertEqual(schedule.leeway, .milliseconds(250))
        schedule.configure([.cpu: 1, .memory: 30], at: 0)
        XCTAssertEqual(schedule.leeway, .milliseconds(250))
        schedule.configure([.memory: 5], at: 0)
        XCTAssertEqual(schedule.leeway, .milliseconds(500))
        _ = schedule.takeDue(at: 0)
        XCTAssertEqual(schedule.nextInterval, 5)
    }

    func testLocalizationTablesShareIdenticalKeys() throws {
        let bundle = Bundle(for: MonitoringTests.self)
        func keys(_ localization: String) throws -> Set<String> {
            let path = try XCTUnwrap(bundle.path(forResource: "Localizable", ofType: "strings",
                                                 inDirectory: nil, forLocalization: localization))
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            let table = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
            return Set(table.keys)
        }
        let english = try keys("en")
        XCTAssertFalse(english.isEmpty)
        XCTAssertEqual(english, try keys("zh-Hans"))
    }

    @MainActor
    func testArgumentOverridesNeverPersist() {
        let suite = "MacMonitor.Tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        // The argument domain is process-wide, so it must be cleared for the tests that follow.
        defer {
            defaults.removePersistentDomain(forName: suite)
            defaults.setVolatileDomain([:], forName: UserDefaults.argumentDomain)
        }
        defaults.setVolatileDomain(["monitorModules": "cpu,memory", "monitorAppearance": "Dark",
                                    "monitorLanguage": "zh-Hans", "monitorCompact": "1"], forName: UserDefaults.argumentDomain)
        let preferences = Preferences(defaults: defaults)
        XCTAssertEqual(preferences.enabled, [.cpu, .memory])
        XCTAssertEqual(preferences.appearance, .dark)
        XCTAssertEqual(preferences.language, .chinese)
        XCTAssertTrue(preferences.compact)
        preferences.setCompact(false)
        XCTAssertNil(defaults.object(forKey: "modules"))
        XCTAssertNil(defaults.object(forKey: "appearance"))
        XCTAssertNil(defaults.object(forKey: "language"))
        XCTAssertEqual(defaults.bool(forKey: "compact"), false)
    }
}
