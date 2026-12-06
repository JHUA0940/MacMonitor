# Architecture

MacMonitor runs as a menu bar application with no Dock icon. AppKit manages the status item, menus, and windows. SwiftUI renders the settings and details views. The trend graphs are drawn using AppKit. Preferences use `UserDefaults`.

## Sampling and lifecycle

The monitoring engine owns its readers and history on a serial utility queue. A single one-shot timer services overdue network, CPU, and memory work. Timer leeway is 250 ms for a 1-second interval and 500 ms for longer intervals. Network rates use the measured time between samples. Thermal state is event-driven. Snapshots cross to the main actor with generation counters so stale configuration and details updates can be discarded.

Disabling a module releases its sampling state, listeners, and history. Disabling all timed modules cancels the timer. Sleep suspends sampling and wake establishes new baselines. Each timed module retains up to 64 points and exposes at most the most recent 60 seconds to the details view. Interface address enumeration runs while network details are open.

## Calculations

| Module | Data and interpretation | Default interval |
| --- | --- | --- |
| Network | `NET_RT_IFLIST2` supplies 64-bit counters per interface. System Configuration identifies active physical Wi-Fi, Ethernet, and WWAN interfaces. Rates use valid per-link deltas divided by elapsed time. The first sample and counter discontinuities establish new baselines. | 2 s |
| CPU | `host_statistics(HOST_CPU_LOAD_INFO)` provides user, system, nice, and idle ticks. Usage is the share of elapsed ticks accounted for by user, system, and nice work across all cores. | 2 s |
| Memory | `host_statistics64(HOST_VM_INFO64)` supplies page counts. Used memory estimates internal pages minus purgeable pages, plus wired and compressed pages. Available is the remainder. Cache, swap, and macOS memory pressure are reported separately. | 5 s |
| Thermal state | `ProcessInfo.thermalState` reports nominal, fair, serious, and critical. Updates come from the thermal-state change notification. | System event |

Network counters include traffic traversing the selected physical interfaces, including LAN traffic and VPN transport on those links. Interface details use `getifaddrs` and numeric address formatting. Memory pressure displays an unavailable state until macOS sends a pressure event.

## Menu bar and details

One `NSStatusItem` holds the enabled modules in user order. The fixed width for a configuration depends on the enabled modules, display mode, and locale. The renderer measures visible glyph bounds, packs the modules at a common gap, and centers the resulting artwork. `NSStatusBar.thickness` controls vertical geometry. Updates change the artwork while preserving the item's width.

macOS 27 uses `NSStatusItem.expandedInterfaceDelegate` for the details popover. macOS 26 uses the status button's target and action. The details view is measured at a fixed width and scrolls when its ideal height exceeds the available space.

## Development arguments

| Argument | Values |
| --- | --- |
| `-monitorModules` | Comma-separated `network,cpu,memory,thermal`, or `none` |
| `-monitorShow` | `details` or `settings` |
| `-monitorAppearance` | `System`, `Light`, or `Dark` |
| `-monitorLanguage` | `System`, `en`, or `zh-Hans` |
| `-monitorCompact` | `0` or `1` |

Arguments override settings for the current launch. The performance script uses `-monitorModules` to produce comparable configurations.
