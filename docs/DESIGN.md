# Design

## Menu bar

MacMonitor uses a native `NSStatusBarButton` with template artwork. The menu bar adapts the artwork to system appearance and selection. CPU, memory, network, and thermal state share one horizontal layout.

- Network shows two rows with an upload arrow above a download arrow. Each arrow sits about 2 pt from its reading.
- CPU, memory, and thermal state pair a system symbol with its reading. The standard gap is about 3 pt.
- The four modules use approximately 6 pt between their visible edges in standard mode and 4 pt in compact mode. Short readings leave the available room split across the ends of the app's artwork. AppKit supplies the system spacing to neighboring items.
- Standard network units start at `KB/s` and change at SI thresholds. The compact mode abbreviates the units. Percentages are sized for the usual two digits. A three-digit `100%` reading is fitted into that width.

## Details and settings

The native popover shows the active modules in the configured order. Sections show current values alongside recent trends, and the network section can expand to reveal active interfaces and numeric local addresses. CPU and memory show their breakdowns. The thermal section shows macOS thermal state, with a level indicator and text.

The settings window uses an AppKit preferences toolbar around SwiftUI forms. The four pages cover General, Menu Bar, Monitoring, and About. When all modules are disabled, the menu bar item exposes About, Settings, and Quit in a native menu.

Status item accessibility labels include module names and values. Settings reordering uses keyboard-accessible buttons. Trend summaries expose useful values to assistive technologies. Platform-wide accessibility checks are listed in the [verification report](TEST_REPORT.md).

## Design references

The menu bar follows Apple system controls and typography. The double-row layout and compact label treatment were reviewed against existing utilities. MacMonitor renders its own layout with AppKit and SF Symbols. [Apple menu bar guidance](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar) · [Stats speed widget](https://github.com/exelban/stats/blob/master/Kit/Widgets/Speed.swift) · [NetSpeed status item](https://github.com/jodacame/NetSpeed/blob/main/main.swift)

Tencent Lemon Cleaner was reviewed for status bar visual density and network sampling conventions. The research covered `QMStatusMonitorView`, `LMMonitorController`, and the network monitor sources at the pinned revision. [Tencent Lemon Cleaner source](https://github.com/Tencent/lemon-cleaner/tree/2ed3d0444719c974ed9599dc78de095322cb60a8)
