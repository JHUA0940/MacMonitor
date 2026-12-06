# Verification report

## Automated checks

The current source was built with Xcode 27.2 and tested on an Apple M5 Pro running macOS 27.2.1. All 14 XCTest cases passed. Coverage includes counter discontinuities, route-message parsing, memory accounting, history retention, timer cadence, disabled-module behavior, preferences, localization, system readers, network units, and fixed menu bar width with all four indicators active.

An Apple Development-signed ARM64 Release built successfully. Its ZIP passed integrity and strict signature checks after extraction. The bundle contains the compiled MacMonitor app icon.

## Runtime observations

Native AppKit layout checks compared the same sampled inputs across three- and four-module arrangements. Standard display used approximately 6 pt between modules, while compact display used approximately 4 pt. The full item and a neighboring item stayed at the same screen coordinates while the sample readings changed.

The [performance report](PERFORMANCE.md) records a separate signed Release run with the details panel closed. Each of the six configurations was sampled for 10 seconds after a five-second warm-up.

## Pending

- macOS 26 details-popover fallback and a wider range of external-display arrangements.
- VoiceOver, full keyboard navigation, and the accessibility appearance settings.
- Sleep and wake, login registration, and long-duration Release stability.
- Controlled throughput and comparative resource readings across network transitions.
