# 重构报告

- 日期：2026-12-06（Australia/Sydney）
- 依据：[REFACTORING_PROPOSAL.md](REFACTORING_PROPOSAL.md)（已批准）及后续批准的技术决策
- 环境：macOS 27.2.1（26B131）、Xcode 27.2（27B52）、SDK 27.2、Swift 6.4.2、Apple M5 Pro（Mac17,9）、24 GiB、arm64
- 产物：`build.nosync/MacMonitor.app`（Apple Development 签名 Release 1.0.1 (2)，可执行文件 SHA-256 前缀 `170b991ee8e48213`）与 `build.nosync/MacMonitor.zip`
- 阶段完成度：P0 ✅ · P1 ✅ · P2 ✅ · UI 现代化 ✅（视觉验收待人工）· P3 ✅

## 1. 实施内容

### P0 — 基线与排查

- 以签名 Release 重建基线：六配置闭窗测量（`build.nosync/measurements-before/`）、9 项 XCTest、重构前截图（`screenshots-before/`）。
- 138 MB 尖峰：在编译负载下复现 5 次，`sample`/`lsof`/统一日志显示由系统 `MenuBarAgent` 对状态项的导航事件触发进程内 Liquid Glass 渲染栈（RenderBox/Metal/MPS/CoreMaterial）初始化，不是应用代码分配；详见 [PERFORMANCE.md](PERFORMANCE.md)。精确调用栈因 Hardened Runtime 阻止 Instruments 附加而保持 Pending。
- 空闲唤醒：全部关闭配置 0.3–0.7 次唤醒/秒，无周期任务，属 AppKit/系统事件；周期模块 1.6–6 次/秒，重构前后同量级。

### P1 — 官方 API 现代化

| 项 | 实现 | 依据 |
| --- | --- | --- |
| 展开界面会话 | macOS 27 起设置 `NSStatusItem.expandedInterfaceDelegate`，在 `statusItem(_:didBegin:)` 显示面板、`statusItemDidEndExpandedInterfaceSession(_:animated:)` 关闭；面板经 Escape/窗外点击/关闭按钮关闭后调用 `expandedInterfaceSession?.cancel()`。macOS 26 回退为按钮 target/action。删除手动 `button.highlight` 切换。 | `NSStatusItem.h`（`API_AVAILABLE(macos(27.0))`），Apple 文档 |
| 状态栏几何 | 图像高度、单行居中与双行位置全部由 `NSStatusBar.thickness` 派生（本机 22 pt），删除 23/11.5/16.75/6.25 常量。 | `NSStatusBar.thickness` |
| 原生材质 | 删除详情面板的自定义 `Rectangle().fill(.background)`，面板直接呈现系统 Liquid Glass 材质，手动外观仅设置 `popover.appearance`。 | Adopting Liquid Glass |

### P2 — 健壮性、能源与本地化

- 面板与设置窗口高度改为按 SwiftUI 理想尺寸（固定宽度）测量，删除按模块/按页的像素高度表；设置窗口按页面和语言缓存测量结果。
- 定时器 leeway 随下一个到期任务的间隔缩放（1 s → 250 ms，≥2 s → 500 ms），速率仍用实际经过时间计算。
- 内存压力在收到首个系统事件前显示“系统尚未报告”并附说明提示，不推断 Normal。
- 新增显式英文 `Localizable.strings`（82 键，与简体中文表完全一致），新增键一致性单元测试。
- 状态栏宽度样本按单元形状缓存，减少每次读数变化的文本测量。
- 测量入口补充 `-monitorAppearance`、`-monitorLanguage`、`-monitorCompact`（仅启动参数域，不写入偏好），并用于当时的截图验证。

### UI 现代化

设计语言与结构见 [DESIGN.md](DESIGN.md)：每个模块的区块标题右侧显示最值得一看的当前值；CPU、内存、热状态各有一条 6 pt 比例条（强调色透明度变体与系统四级标签色）；指标行以次要色标签和等宽数字数值构成；趋势图提高到 44 pt；面板无自定义背景、无渐变、无动画。菜单栏保留经人工调校的双行网速排版，仅修正几何来源。

### P3 — 测试与文档

- XCTest 从 9 项增加到 12 项：定时器 leeway、本地化键一致性、启动参数覆盖不持久化。测试期间发现并修复 `Schedule.nextInterval` 在两个任务同一截止时间时的非确定性选择。
- 更新 README、ARCHITECTURE、DESIGN、PERFORMANCE、SECURITY、TEST_REPORT。

## 2. 重构前后截图

历史视觉验证覆盖详情、设置、深色外观、简体中文和紧凑菜单栏。面板尺寸与基本布局经过自动化检查，完整人工视觉验收仍待进行。

## 3. 重构前后性能（签名 Release 实测）

| 配置 | 平均 CPU 前→后 | 峰值 Footprint MB 前→后 | 唤醒/秒 前→后 |
| --- | --- | --- | --- |
| 全部关闭 | 0.002% → 0.001% | 16.48 → 16.04 | 0.69 → 0.31 |
| 仅网络 | 0.016% → 0.014% | 18.63 → 18.91 | 3.81 → 4.56 |
| 仅 CPU | 0.012% → 0.012% | 17.12 → 18.11 | 3.75 → 6.12 |
| 仅内存 | 0.009% → 0.003% | 17.86 → 17.40 | 3.38 → 1.62 |
| 仅热状态 | 0.000% → 0.000% | 16.58 → 16.89 | 0.44 → 0.50 |
| 全部开启（闭窗） | 0.017% → 0.019% | 20.27 → 21.15 | 4.75 → 4.56 |
| 详情打开（全部） | 0.017%（1.0）→ 0.023% | 40.60（1.0）→ 47.15 | 5.05 → 5.14 |
| 设置打开（仅网络） | 0.008%（1.0）→ 0.012% | 36.34（1.0）→ 41.49 | 4.00 → 3.00 |

闭窗运行在噪声内一致；详情打开峰值 +6.5 MB 来自更丰富的面板内容，仍在 ≤ 50 MB 目标内。各配置磁盘读写 0，无网络套接字，无子进程。完整表格、方法与尖峰排查见 [PERFORMANCE.md](PERFORMANCE.md)。

## 4. Apple 公开 API 与权限合规审查

| 检查 | 结果 |
| --- | --- |
| 链接依赖 | `otool -L`：仅 `/System/Library/Frameworks/*` 与 `/usr/lib/swift/*`（AppKit、Foundation、CoreFoundation、CoreGraphics、ServiceManagement、SystemConfiguration、SwiftUI、libobjc、libSystem）。零第三方依赖，单进程。 |
| 未定义符号 | `nm -u` 仅公开符号：`host_statistics`/`host_statistics64`、`sysctl`/`sysctlbyname`、`getifaddrs`/`getnameinfo`、`SCNetworkInterface*`、`NSProcessInfoThermalStateDidChangeNotification`、`SMAppService`、AppKit/SwiftUI 类。新增的 `NSStatusItem.expandedInterfaceDelegate` 为 macOS 27 公开 API。 |
| 私有接口扫描 | `strings` 不含 AppleSMC、IOHIDEvent、IOReport、memorystatus、`/dev/`、sudo、launchd、`NET_RT_FLAGS_PRIV`、`HOST_CPU_COUNTERS_INFO`。 |
| Entitlements | 仅 `com.apple.security.app-sandbox = true`；`CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO`。无网络、文件、TCC 或自动化权限；无 Root、Helper、Daemon、XPC。 |
| 签名 | Apple Development，Hardened Runtime `0x10000(runtime)`；工作区产物与 ZIP 解包副本均通过 `codesign --verify --strict`。 |
| 网络 | 源码无 URLSession/NWConnection/socket 调用；`lsof -i` 六配置与开窗抽查均为空。 |
| 存储 | 仅沙盒容器内 UserDefaults；无其它文件写入（开发截图/测量脚本不随应用分发）。 |
| 明确拒绝的替代方案 | `HOST_CPU_COUNTERS_INFO`（公开声明但返回 `KERN_NO_ACCESS`）、`kern.memorystatus_level`（未公开声明）、AppleSMC/IOKit 温度通道。 |

## 5. 测试报告（摘要）

- XCTest 12/12 通过；AddressSanitizer 与 ThreadSanitizer 各运行 12/12 通过（TSan 连续 3 次）。
- 构建无 Swift 警告（`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`，Swift 6 严格并发）。
- 运行时：macOS 27 展开界面会话的打开/关闭链路各触发一次且无重复；退出后 PID 消失。
- 完整清单与 Pending 项见 [TEST_REPORT.md](TEST_REPORT.md)。

## 6. 安装与彻底卸载

安装：从 `build.nosync/MacMonitor.zip` 解压到普通本地目录（iCloud 管理的 Desktop 可能给应用包附加 Finder 元数据，影响严格签名校验），双击 `MacMonitor.app`。应用为菜单栏应用，不出现在 Dock 或应用切换器。

卸载：若开启了“登录时启动”，先在设置的通用页关闭；退出应用并把 `MacMonitor.app` 移到废纸篓；可选删除 `~/Library/Containers/com.macmonitor.MacMonitor`。应用不写入其它位置，没有 Helper、Daemon、LaunchAgent 或缓存目录。设置键保持与 1.0 兼容，现有用户配置直接沿用。

## 7. 尚未解决与待实机验证

| 项 | 状态 | 说明 |
| --- | --- | --- |
| 视觉验收 | 待人工 | 见第 2 节。 |
| 138 MB 瞬时尖峰的精确调用栈 | 待现场捕获 | 已归因到系统菜单栏导航事件触发的 Liquid Glass 渲染初始化；需在允许调试的构建上用 Instruments 捕获。应用侧无可消除点。 |
| 定时器 leeway 的唤醒收益 | 未测得 | 理论上利于定时器合并，16 个样本的测量窗内无可测量差异。 |
| macOS 26 回退路径 | 待实机 | 需在 macOS 26 上验证按钮 target/action 回退。 |
| 无障碍与辅助显示 | 待实机 | VoiceOver、Reduce Motion/Transparency/Increase Contrast、完整键盘导航（含展开界面会话）。 |
| 睡眠/唤醒、登录启动、外接屏排列、长期稳定性、受控吞吐与 Activity Monitor 同步精度 | 待实机 | 见 TEST_REPORT.md Pending 表。 |
