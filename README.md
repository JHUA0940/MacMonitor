# MacMonitor

<img src="MacMonitor/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" width="96" height="96" alt="MacMonitor icon">

MacMonitor is a native macOS menu bar monitor for Apple silicon. It shows upload and download speeds, CPU usage, memory usage, and macOS thermal state. Enable or reorder each module in Settings.

- The four indicators share one fixed-width menu bar item. Readings update without shifting neighboring menu bar items. Compact Display uses shorter network units and tighter spacing.
- The default network readout starts at `0.0 KB/s` and switches units at SI thresholds. Click the menu bar item for recent trends, precise low-speed readings, and active physical interfaces.
- Sampling runs locally. Preferences stay on the Mac. The app sends no telemetry and requires no third-party runtime dependencies.
- English and Simplified Chinese are available.

## Build and run

The app targets Apple silicon Macs running macOS 26 or later. Building requires Xcode with the macOS 27 SDK. The tested development environment uses Xcode 27.2. Open `MacMonitor.xcodeproj` and run the shared `MacMonitor` scheme, or use the commands below from the repository root.

```sh
./scripts/build.sh
open build.nosync/MacMonitor.app
./scripts/test.sh
```

The build uses local ad hoc signing by default and writes `build.nosync/MacMonitor.app` and `build.nosync/MacMonitor.zip`. Click the menu bar item to open details, then use the settings or quit button at the bottom. With all four modules disabled, the remaining icon opens a commands menu.

The General settings page controls appearance, language, launch at login, and restoring defaults. The Menu Bar page controls module order and compact display. The Monitoring page sets the network, CPU, and memory refresh intervals.

## 简体中文

MacMonitor 是 Apple 芯片 Mac 上的原生菜单栏监控工具，可显示实时上传和下载速度、CPU 使用率、内存使用率及 macOS 热状态。四个模块可单独开启和排序。读数更新时，整个菜单栏项目的宽度保持稳定。开启「紧凑显示」可缩短网速单位并收紧间距。

应用支持 macOS 26 或更新版本，构建需使用带 macOS 27 SDK 的 Xcode。可用上面的命令构建、启动及运行测试。点击菜单栏项目可查看详情和打开设置。

## Project documentation

See the [documentation index](docs/README.md) for architecture, design, data handling, benchmark reproduction, and verification results.

## Licensing

The repository is public. The project license is pending.
