# MacMonitor

<img src="MacMonitor/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-128.png" width="96" height="96" alt="MacMonitor icon">

MacMonitor is a native macOS menu bar monitor for Apple silicon. It shows live upload and download speeds, CPU usage, memory usage, and macOS thermal state. Enable and reorder each module in Settings.

- The menu bar item grows and shrinks with the displayed readings. Compact Display uses shorter network units and tighter spacing.
- Click the menu bar item for current readings and recent trends. Network details include the active physical interfaces.
- Sampling runs locally. Preferences stay on the Mac. The app sends no telemetry and requires no third-party runtime dependencies.
- English and Simplified Chinese are available.

## Build and run

Requires an Apple silicon Mac running macOS 26 or later and Xcode 27 or later. You can open `MacMonitor.xcodeproj` and run the `MacMonitor` scheme, or use the scripts below.

```sh
./scripts/build.sh
open build.nosync/MacMonitor.app
./scripts/test.sh
```

The default build uses local ad hoc signing and writes the app and a ZIP to `build.nosync/`. MacMonitor runs in the menu bar. Click its item to open details, settings, or the Quit command.

## 简体中文

MacMonitor 是 Apple 芯片 Mac 上的原生菜单栏监控工具，可显示实时上传和下载速度、CPU 使用率、内存使用率及 macOS 热状态。可在设置中单独开启或调整各模块的顺序。菜单栏宽度随读数变化，开启「紧凑显示」可进一步缩短网速单位并收紧间距。

在 macOS 26 或更新版本上，使用 Xcode 27 或更新版本打开项目并运行 `MacMonitor` 方案，也可以执行上面的命令构建及运行。应用启动后会出现在菜单栏，点击即可查看详情和打开设置。

## Project documentation

See the [documentation archive](docs/archive/README.md) for architecture, design references, historical performance and verification reports, and third-party notices.
