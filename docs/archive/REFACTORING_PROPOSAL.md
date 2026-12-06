# MacMonitor 源码审查与重构方案（分析阶段 · 待批准）

- 日期：2026-12-06（Australia/Sydney）
- 审查对象：本仓库全部源码、工程配置、脚本、文档与已签名 Release 产物（1.0.1 / build 2）
- 审查环境（实测核对）：macOS 27.2.1（26B131）、Xcode 27.2（27B52）、SDK MacOSX27.2、Swift 6.4.2、Apple M5 Pro（Mac17,9）、24 GiB、arm64
- 阶段约束：**本阶段未修改任何项目代码、配置或依赖**。本文件为新增交付物。所有探针均在 `/tmp` 独立运行，只读系统状态，不触碰项目。
- 证据分级：
  - ✅ **已验证**：直接来自源码行号、SDK 头文件、二进制审计、本机只读探针或仓库内原始测量数据。
  - 🔶 **推测/判断**：基于源码与官方指南的工程推断，未实机复现。
  - ⏳ **待实测**：需要签名 Release + Instruments/受控负载/实机交互才能定论。
- 诚实披露：本会话模型不具备图像输入能力，**未能逐像素查看 screenshots/**。视觉类结论基于源码、DESIGN.md 描述与 Apple 官方指南；最终视觉验收列为 ⏳。

---

## 0. 总体结论（先读这一段）

**当前项目已经高度符合你的核心要求，不需要推倒重写。** 它是单进程、零第三方依赖、App Sandbox + Hardened Runtime、仅一个沙盒 entitlement、无网络套接字、无遥测、无特权 Helper/Daemon、按需采样、事件驱动（热状态/内存压力）、Swift 6 严格并发、原生 AppKit+SwiftUI 控件的菜单栏工具。二进制符号审计未发现任何私有 API。

重构应当是**外科手术式**的，聚焦三类问题：

1. **官方 API 现代化缺口**（最重要）：macOS 27 新增的 `NSStatusItem.expandedInterfaceDelegate` 是 Apple 明确推荐替代"手动 target/action + 弹窗"的官方机制；当前代码仍用旧模式并手动 `button.highlight(true)`。同时 DetailsView 的自定义背景与 Apple《Adopting Liquid Glass》"移除自定义背景、让系统材质生效"的指引相冲突。
2. **健壮性/可维护性债务**：硬编码像素高度（状态栏 23pt、详情各模块高度表、设置各页高度）在本地化/辅助功能/不同菜单栏厚度下脆弱；本机实测 `NSStatusBar.thickness = 22.0`，与硬编码 23 不一致。
3. **诚实但可改进的 UX 与待验证项**：内存压力"等待系统通知"在系统稳定时可能长期不更新（公开 API 固有限制，已探针证实）；首次运行 138 MB 尖峰未复现/未归因；空闲唤醒 ~3/s 未归因；文档性能数字仍停留在 1.0。

**明确不做**（避免过度工程化/违反约束）：不重写为 SwiftUI `MenuBarExtra`/`Settings` scene；不把引擎改成 actor/Combine；不引入任何第三方库；不加 Helper/Daemon/XPC；不做 SMC/IOKit 芯片温度；不用 `memorystatus` 私有 sysctl；不采用实测返回 `KERN_NO_ACCESS` 的新 `HOST_CPU_COUNTERS_INFO`；不做逐进程监控；不支持 Intel/macOS<26（遵循 AGENTS.md）。

---

## 1. 架构、依赖与技术选型

### 1.1 已验证事实 ✅

| 维度 | 结论 | 依据 |
| --- | --- | --- |
| 进程模型 | 单进程，无子进程/Helper/Daemon/XPC | `project.pbxproj` 仅 2 个 target（app + unit-test bundle）；源码无 `Process()`/`NSTask`/`posix_spawn`（grep 为空）；`measurements/*.children` 全部 0 字节 |
| 第三方依赖 | 零 | `otool -L` 仅系统框架 + `/usr/lib/swift/*` 系统运行时；无 SPM/Package.swift/CocoaPods/Carthage；`THIRD_PARTY_NOTICES.md` 声明仅研究 Lemon 未导入代码 |
| 框架选型 | AppKit（生命周期/状态栏/菜单/弹窗/设置窗/图表 NSView）+ SwiftUI（详情与设置内容）+ Foundation/Observation + SystemConfiguration + ServiceManagement + Darwin(Mach/BSD) | 全部源码 import；`MacMonitorApp.swift:1-2`、`SettingsView.swift:1-4`、`NetworkMonitor.swift:1-4` |
| 并发模型 | Swift 6 语言模式、`SWIFT_STRICT_CONCURRENCY=complete`、warnings-as-errors；采样状态封闭在串行 utility 队列，UI 状态在 MainActor | `project.pbxproj:60-61`；`MonitoringEngine.swift:33-35`（`@unchecked Sendable` + 队列封闭注释）；`Preferences`/`StatusPresentation`/`DetailsModel` 均 `@MainActor` |
| 调度 | 单个可取消 `DispatchSourceTimer`，合并到期模块，120 ms leeway，实际单调间隔计算速率；世代编号过滤过期回调 | `MonitoringEngine.swift:117-171`；`Schedule`（`MonitoringEngine.swift:4-31`）保留未变更模块的相位 |
| 偏好 | UserDefaults，仅设置变更时写入（7 处 set/remove），键稳定 | `Preferences.swift:81-130`；grep 计数 |
| 按需采样 | 模块关闭即停采/撤监听/清状态；全关取消定时器；热状态单独开启仅订阅通知 | `MonitoringEngine.swift:56-115`；`MacMonitorApp.swift:112-126`；测试 `testEngineDoesNotSampleDisabledModulesWhileDetailsAreOpen`（`Tests/MonitoringTests.swift:95-114`） |
| 睡眠处理 | willSleep 停采，didWake 重建基准/历史 | `MacMonitorApp.swift:65-73,112-126` |
| 部署目标 | macOS 26.0、arm64 only、Release `-Osize` + wholemodule | `project.pbxproj:59-61` |
| 生命周期入口 | 自定义 `NSApplication.main` + `LSUIElement`（无 Dock 图标），reopen 打开设置 | `MacMonitorApp.swift:25-30,54-57`；`Info.plist:15` |

### 1.2 评价与推测 🔶

- **选型合理**：AppKit 承载状态栏/弹窗/设置工具栏是 macOS 菜单栏工具的原生正道；SwiftUI 仅用于内容区，兼顾开发效率与原生外观。图表用 `NSView`/`NSBezierPath` 而非 SwiftUI Canvas，仓库记录显示详情峰值内存从 133.60 MB 降到 40.60 MB（`PERFORMANCE.md:22`，其测量；我未复测 ⏳）。这是正确的"按需渲染 + 低开销"取舍。
- **`@unchecked Sendable` 仅出现在引擎一处**，且有明确队列封闭注释与 `dispatchPrecondition`（`MonitoringEngine.swift:118`）。这是 GCD 定时器场景的惯用且可接受写法，**不建议**为消除它而引入 actor 重写（会增加复杂度与跳数，违背"避免过度工程化"）。
- **MenuBarExtra（SwiftUI）已评估并建议不采用**：SDK swiftinterface 确认其存在（`SwiftUI.swiftmodule/arm64e-apple-macos.swiftinterface:2378+`，`WindowMenuBarExtraStyle:6179+`），但它对"双行等宽网速 + 稳定单元宽度 + 模板图像"的精细控制不如 `NSStatusItem`，且引入额外 SwiftUI scene 开销。`NSStatusItem` 是更底层、更省、更可控的官方 API。🔶（判断）
- **部署目标取舍**：macOS 26.0 是 Liquid Glass 的最低版本（`NSGlassEffectView.h` `API_AVAILABLE(macos(26.0))`、SwiftUICore `glassEffect` `@available(macOS 26.0)` ✅）。但第 2 节推荐的 `expandedInterfaceDelegate` 需 macOS 27.0。建议**保持 26.0 目标 + `@available` 分支**，而非抬高到 27.0 排除更多用户。🔶

### 1.3 可维护性债务（已验证存在，风险为推测）✅存在 / 🔶风险

- **硬编码像素高度**：
  - 状态栏图像高度 23pt 与绘制 centerY 16.75/6.25（`StatusPresentation.swift:88,93`）。
  - 详情高度表 `[.network:262,.cpu:200,.memory:364,.thermal:105] + 67`（`MacMonitorApp.swift:185-186`）。
  - 设置各页高度 214/286/244/166（`SettingsView.swift:11-18`）。
  - 这些魔法数字对中文更长文案、辅助功能字号、不同菜单栏厚度脆弱。本机探针 `NSStatusBar.system.thickness = 22.0`（✅），与硬编码 23 不一致 → 存在 0.5pt 裁切/居中偏差风险（🔶，⏳实机截图核对）。
- **英文字符串表为空文件**（`MacMonitor/en.lproj/Localizable.strings` 0 字节 ✅），英文靠 `localizedString(forKey:value:key)` 的 key 回退（`Preferences.swift:38-40`）。功能正确但隐式，不利于 Xcode 本地化导出与键一致性校验。🔶
- **Release 内含开发/测量入口** `-monitorModules`/`-monitorShow`（`Preferences.swift:74-76`、`MacMonitorApp.swift:46-51`）。这是 `measure.sh` 复现性能所必需、不持久化、仅本地参数域，**非安全漏洞**。建议保留（见 §8 P3 决策项）。✅

---

## 2. 系统 API 公开性合规（100% 官方公开 API）

### 2.1 逐项核验 ✅（SDK 头文件 + 二进制符号 + 本机探针）

| 用途 | API | 公开性依据（SDK MacOSX27.2） | 运行核验 |
| --- | --- | --- | --- |
| 网络接口计数 | `sysctl(CTL_NET,PF_ROUTE,…,NET_RT_IFLIST2)`、`RTM_IFINFO2`、`if_msghdr2`/`if_data64` | `usr/include/sys/socket.h:543`（`NET_RT_IFLIST2=6`，标准 Darwin C 守卫，非 PRIVATE）；`net/route.h:214`；`net/if.h:204,215` | 探针 route dump ok，11200 字节；应用截图/测试显示真实读数 |
| CPU | `host_statistics(HOST_CPU_LOAD_INFO)` | `mach/mach_host.h:243`（无 deprecated 标注）；`mach/host_info.h:179,249-256`；`CPU_STATE_*` 顺序 `mach/machine.h:76-79` | 探针 result=0，300ms busy≈21.4% |
| 内存 | `host_statistics64(HOST_VM_INFO64)` | `mach/mach_host.h:284`；`mach/vm_statistics.h:144-173`（internal/external/wire/compressor/purgeable/active/inactive 字段公开） | 探针 result=0，used 估算 16614 MB |
| Swap | `sysctlbyname("vm.swapusage")`/`xsw_usage` | `sys/sysctl.h:527`（`VM_SWAPUSAGE=5`）、`:539`（`struct xsw_usage`） | 探针 result=0 |
| 物理接口分类 | `SCNetworkInterfaceCopyAll/GetBSDName/GetInterfaceType/GetInterface` | SystemConfiguration 公开框架 | 探针：en0=IEEE80211，en1–en6=Ethernet，bridge0=Bridge |
| 详情地址 | `getifaddrs`/`getnameinfo(NI_NUMERICHOST)` | 公开 BSD；`NI_NUMERICHOST` 不做 DNS | 源码 `NetworkMonitor.swift:182-205` |
| 热状态 | `ProcessInfo.thermalState` + `thermalStateDidChangeNotification` | `Foundation/NSProcessInfo.h:167,452-475` | 探针 thermal=0(nominal) |
| 内存压力 | `DispatchSource.makeMemoryPressureSource` | 公开 Dispatch | 探针见 §4.3 |
| 登录项 | `SMAppService.mainApp` | 公开 ServiceManagement（macOS 13+） | `SettingsView.swift:38,166-177` |
| 状态栏/弹窗/设置 | `NSStatusItem`/`NSPopover`/`NSHostingController`/`NSToolbar(.preference)` | 公开 AppKit | 源码 |

**二进制私有 API 审计 ✅**：`nm -u` 未定义符号仅含公开符号（`_host_statistics`、`_host_statistics64`、`_sysctl`、`_sysctlbyname`、`_getifaddrs`、`_getnameinfo`、`_SCNetworkInterface*`、`_OBJC_CLASS_$_SMAppService`、`_NSProcessInfoThermalStateDidChangeNotification` 等）；`strings` 扫描无 `AppleSMC`/`IOHIDEvent`/`IOReport`/`memorystatus`/`/dev/`/`sudo`/`launchd`。源码无网络客户端调用（grep `URLSession|NWConnection|socket(|connect(|CFSocket|NSURL` 为空）。

**权限/签名 ✅**：`codesign -d --entitlements` 仅 `com.apple.security.app-sandbox=true`；`flags=0x10000(runtime)`（Hardened Runtime）；`CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` 避免调试附加权限（`project.pbxproj:63-64`）；无网络/TCC/私有 entitlement；未使用需 neighbor-cache entitlement 的 `NET_RT_FLAGS_PRIV`（`socket.h:548`）。

### 2.2 已验证"不可用/不合规"的替代方案（重要负面结论）✅

1. **`HOST_CPU_COUNTERS_INFO`（flavor 8，SDK 27.2 新增）**：`mach/host_info.h:185,258-270` 公开声明，提供 64 位 mach 绝对时间/cycles/instructions/energy。**但本机探针对普通进程返回 `result=8 = KERN_NO_ACCESS`（`mach/kern_return.h:108`），`mach_error_string` 输出 "(os/kern) no access"。** 即运行时访问受限（很可能需要特权/entitlement）。→ **不采用**，继续用 `HOST_CPU_LOAD_INFO`。这正是"公开声明 ≠ 沙盒无特权可用"的实例，必须实测。
2. **`kern.memorystatus_level` / `memorystatus_get_level`**：运行时存在（探针 `sysctl -a` 见 `kern.memorystatus_level: 70`；`sys/syscall.h:493` 有 `SYS_memorystatus_get_level`），**但未在公开 `sys/sysctl.h` 声明 MIB**，属 jetsam 内部、Apple 开发者文档未公开 → 违反"100% 官方公开 API"，**拒绝**。
3. **SoC 芯片摄氏温度**：扫描 IOKit 公开头文件，仅 NVMe SMART（`storage/nvme/NVMeSMARTLibExternal.h`）、电池（`ps/IOPSKeys.h`）、HID usage 表、视频/图形温度，**无沙盒可用的 SoC die 温度公开接口**。与 `SECURITY.md:13`、`ARCHITECTURE.md:31` 一致。→ 维持 `thermalState` 四态，**不伪造温度**。

### 2.3 结论

**当前实现 100% 使用官方公开 API，且沙盒内可运行（已验证）。** 唯一需要"现代化"的不是合规性问题，而是 §6 的 macOS 27 官方交互机制与 Liquid Glass 材质指引。

---

## 3. CPU / 内存 / 能源 / UI 渲染性能

### 3.1 仓库内已签名 Release 实测数据（其测量，我核对了原始 CSV）✅数据存在 / ⏳复测

来源 `PERFORMANCE.md` + `build.nosync/measurements/*.csv`（外部采样器 `scripts/measure.c` 用 `proc_pid_rusage`/`proc_pidinfo`，开发专用、不随 app 捆绑 ✅）：

| 配置 | 平均 CPU | 峰值 Footprint | 峰值 RSS | 唤醒(interrupt/idle) | 磁盘读/写差 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 全部关闭 | 0.003% | 15.06 MB | 79.05 MB | 45/4（15s） | 0/0 |
| 仅网络 | 0.007% | 17.35 MB | 82.72 MB | 89/3 | 0/0 |
| 仅 CPU | 0.006% | 17.45 MB | 82.67 MB | 63/3 | 0/0 |
| 仅内存 | 0.000% | 16.58 MB | 81.44 MB | 9/0 | 0/0 |
| 仅热状态 | 0.002% | 17.09 MB | 81.85 MB | 18/0 | 0/0 |
| 全部开启(闭窗) | 0.010% | 20.25 MB | 89.70 MB | 304/7（60s） | 0/0 |
| 详情打开(全部) | 0.017% | 40.60 MB | 109.31 MB | 101/1（20s） | 0/0 |
| 设置打开(仅网络) | 0.008% | 36.34 MB | 115.57 MB | 80/1 | 0/0 |

- 我核对 `all.csv`：首末 `read_bytes=12288` 恒定 → 差 0，与报告一致 ✅。`all-first-run.csv` 峰值 footprint **138.069 MB** ✅（与 `PERFORMANCE.md:24` 一致），复测闭窗 61 次峰值 20.25 MB，**尖峰未复现、未归因** ⏳。
- 六种闭窗配置均单进程、`lsof -i` 无互联网套接字、退出后 PID 消失（`*.connections`/`*.children` 全 0 字节 ✅）。
- **包体大小文档过期**：`PERFORMANCE.md:26` 记 924,819 B（1.0），当前 1.0.1 产物实测 **960,117 B**（`find … stat` 求和 ✅）。需更新文档并以 1.0.1 重测 ⏳。
- 虚拟地址 ~500 GB 是 Swift/ObjC 保留映射，非物理占用（CSV `virtual_bytes` ✅，解释为标准事实）。RSS 含共享框架，Footprint 才是私有物理压力指标。

### 3.2 代码层性能分析（已验证逻辑 / 推测收益）

**做得好的（✅逻辑，收益🔶）**：
- 单定时器合并所有周期模块，utility QoS + 120ms leeway（`MonitoringEngine.swift:35,170`）→ 减少唤醒、利于系统合并。符合 Apple《Reducing your app's battery use》方向。
- `publish()` 用 `Snapshot` 相等性门控（`MonitoringEngine.swift:153`），闭窗时读数不变则不跳主线程。
- `StatusPresentation.update` 仅在渲染文本/紧凑模式变化时重绘图像（`StatusPresentation.swift:81`），并用 `widthSamples` 稳定单元宽度避免菜单栏抖动（`:51,58,63,136`）。
- 详情关闭即清空历史/撤详情采样（`MacMonitorApp.swift:175-182`）；`TrendDrawing.update` 输入相等则不重绘（`DetailsView.swift:209-213`）。
- 无动画：`popover.animates=false`（`MacMonitorApp.swift:159`）、`.transaction { $0.animation = nil }`（`DetailsView.swift:78`）→ 省能源。
- 历史固定 64 槽环形缓冲（`Readings.swift:80-100`），无界增长风险已消除。
- 网络缓冲预分配、模块停止即释放、ENOMEM 重试一次、上限 1 MiB（`NetworkMonitor.swift:147-167`）。

**可改进（🔶收益，⏳实测）**：
- **leeway 可随间隔放大**：当前固定 120ms。对 ≥2s 间隔可放宽到 `min(500ms, interval/4)`（下限 120ms），提升系统定时器合并、降低 package-idle 唤醒。速率用实际经过时间计算（`NetworkBaseline.rate` 用 `time-old.time`，`NetworkMonitor.swift:22-23`），**放宽 leeway 不损害速率准确性**。需 Instruments 验证唤醒下降。
- **空闲唤醒 ~3/s 未归因**：全关 45 次/15s（✅CSV）。全关无周期任务，唤醒可能来自 AppKit/WindowServer 状态栏通信或系统通知，**需 Instruments System Trace 归因** ⏳。这是"极致轻量"最值得查的一项。
- **StatusPresentation 宽度样本每次重绘都重新排版**（`layout()` 对 `widthSamples` 调 `styled`+`size()`，`:136`）。可按 `(compact,language)` 缓存布局，属微优化（每秒 1–2 次、TextKit 开销小），优先级低 🔶。
- **详情打开时每网络 tick 做 `getifaddrs`+`getnameinfo`**（`MonitoringEngine.swift:126`→`NetworkMonitor.detailedReading`）。仅在弹窗打开时发生、有界，符合"按需"设计，可接受 ✅。
- **首次运行 138 MB 尖峰**：未复现/未归因 ⏳。建议 Instruments Allocations 在首次启动路径抓栈（可能与 SwiftUI 首次宿主/字体/材质初始化有关 🔶），在归因前不宣称达标。

### 3.3 UI 渲染

- 状态栏：模板 `NSImage`（`isTemplate=true`，`StatusPresentation.swift:108`），文本用 `NSColor.black` 仅取 alpha 通道交系统着色（`:126`）→ 正确继承菜单栏浅/深与 vibrancy ✅。每次读数变化重绘一张小图（~width×23@2x），开销极低 🔶。
- 详情图表：`NSView`/`NSBezierPath` 折线 + 单点圆点，语义色（`controlAccentColor`/`labelColor`），increasedContrast 加粗/提亮（`DetailsView.swift:226-241`）✅。
- 设置/详情内容：SwiftUI `Form`/`.grouped`、`Picker`/`Toggle`/`LabeledContent`，原生控件 ✅。

---

## 4. 数据采集：准确性、效率、安全性

### 4.1 网络（✅逻辑严谨，⏳受控吞吐实测）

- **64 位逐接口计数**（`if_data64.ifi_ibytes/ifi_obytes`，`NetworkMonitor.swift:76`），避免 32 位高速回绕歧义（`ARCHITECTURE.md:17` 解释正确 ✅）。
- **实际经过时间**算速率（`:22-23`），非名义间隔 → 抖动/丢帧不引入系统误差 ✅。
- **物理分类用 SystemConfiguration 而非仅名字**：`en` 前缀只是预过滤，最终由 `SCNetworkInterfaceCopyAll` 的 Ethernet/IEEE80211/WWAN 类型 + 顶层硬件（`GetInterface==nil`）决定（`:112-131,169-180`）。探针证实 en0=Wi‑Fi、en1–6=Ethernet、bridge0=Bridge 被类型过滤排除 ✅。VPN(utun)/Docker/loopback/软件桥排除，VPN 流量由物理承载链路计一次（`ARCHITECTURE.md:15`，🔶合理）。
- **逐链路基准/重置/回绕处理**：计数下降的链路本间隔跳过（少计一次）、下 tick 重建基准，其它链路保留（`:29-35`；测试 `testNetworkTracksLinksIndependentlyAcrossDiscontinuities` ✅）。接口首现/拓扑变化重建（`:117-127`）。
- **防御式解析**：`RouteLink.read` 对长度、版本、`RTA_IFP`、sockaddr 长度、name/hardware 边界逐项检查（`:46-81`）；ASan/TSan 通过覆盖路径（`TEST_REPORT.md:11` ✅）。我复核边界算术：`dataOffset=offsetof(sockaddr_dl,sdl_data)=8`，`address+5/+6` 在 8 字节内、`length>=headerSize+dataOffset` 守卫成立，切片上界 ≤ `bytes.count` ✅。
- **诚实区分**：路由读取失败→不可用(nil)；已知无活动物理链路→0（`:104-138`）✅。
- **局限（已文档化，🔶/⏳）**：两次采样间未改变可见计数器的瞬时链路切换不可观测；重置间隔少计；总量含本地网流量与协议开销；Thunderbolt 桥(bridge0)流量若走软件桥不计入物理成员（边缘场景）。受控高速 LAN（iperf3）±2% 验收 ⏳（`TEST_REPORT.md:28` 已列 Pending）。

### 4.2 CPU（✅口径正确，⏳稳定负载精度）

- 整机聚合 tick 比率 `(User+System+Nice)/总`（`CPUMonitor.swift:19-22,47`），是**基于时间的利用率**，与 Activity Monitor "CPU Load" 口径一致；按系统提供的 CPU 时间聚合 P/E 核，与各核理论性能无关（`ARCHITECTURE.md:21` ✅）。
- tick 顺序映射正确：`.0=user,.1=system,.2=idle,.3=nice`（`CPUMonitor.swift:54-55` vs `machine.h:76-79` ✅）。
- **32 位回绕保守处理**：仅接受接近边界的跨越（`old>max-1e6 && current<1e6`），否则等待下次有效差分，**不伪造尖峰**（`:11-15`；测试覆盖 ✅）。
- `mach_host_self()` 后 `mach_port_deallocate` 释放，避免端口泄漏（`:39-41` ✅）。
- 与 AM 交叉检查仅量级一致（`TEST_REPORT.md:20`，动态负载/采样边界不同）→ 稳定负载 ±1pp 精度 ⏳。
- 定义注：`used` 含 nice；AM 的 User% 通常单列 nice，属口径微差，已在详情分列 User/System/Nice/Idle（`DetailsView.swift:107-111`）✅。

### 4.3 内存（✅公式合理且诚实标注，⏳与 AM 稳定负载对齐 + 压力 UX）

- 已用估算 `(internal−purgeable)+wired+compressor`，上限总量（`MemoryMonitor.swift:19-21`）；Cached≈external+purgeable（`:23`，详情标注"估算" `DetailsView.swift:124`）；Swap 独立来自 `vm.swapusage`（`:82-85`）；available=total−used 为派生量 ✅。
- `getpagesize()` 本机 16384（探针 ✅），页计数×页大小转字节正确；`pageSize<=UInt64.max/(3*UInt32.max)` 溢出守卫（`:16` ✅）。
- **潜在重叠（🔶，⏳）**：wired 匿名页可能同时计入 internal，Apple 未公布 AM 完整聚合算法（`ARCHITECTURE.md:25` 已声明近似）。需稳定负载下与 AM 同步复测 ±3% ⏳（`TEST_REPORT.md:21`）。**不建议**为贴合 AM 而引入未公开公式。
- **内存压力初始态问题（✅探针证实）**：`DispatchSource.makeMemoryPressureSource` 在系统稳定 normal 下**激活后 1.5s 与 3s 均无事件、`data=0`**（两次探针）。因此 `pressure=nil` → UI 长期显示"等待系统通知"（`MemoryMonitor.swift:44-54`、`DetailsView.swift:129`）。这是公开 API 固有限制（内核仅在压力级变化时通知），**非 bug**。
  - 合规替代查询：无（`memorystatus` 已拒绝 §2.2）。
  - 建议（🔶，需你拍板）：保留诚实"未知/未报告"态，但改进文案/tooltip 说明"macOS 仅在压力变化时通知"；**不**伪造"Normal"。或显示"系统未报告压力事件"而非无限"等待"。属 UX 决策，不改变数据真实性。

### 4.4 热状态（✅完全合规、事件驱动、不伪造）

- `ProcessInfo.thermalState` 四态 + 变更通知（`ThermalMonitor.swift:7-29`），先读后注册再读避免竞态（`:9-12` 注释 ✅）。无温度伪造。详情注明"系统报告的热压力，随 macOS 通知更新"（`DetailsView.swift:137`）✅。

### 4.5 安全性（✅）

- 唯一不安全表面是路由消息解析，已防御式边界检查 + ASan/TSan 覆盖路径通过。其余为 Swift 值类型 + 系统 API。
- 无网络客户端、无文件写入（UserDefaults 之外）、无外部命令、无遥测（grep + lsof + 符号审计 ✅）。
- `String(validatingCString:)`、`getnameinfo(NI_NUMERICHOST)` 避免 DNS/越界（`NetworkMonitor.swift:192-199` ✅）。

---

## 5. 冗余代码 / 功能 / 权限 / 后台任务

### 5.1 无冗余权限/后台任务（✅）

- 仅沙盒 entitlement，无 TCC/网络/文件/相机/麦克风等权限申请。
- 模块关闭即停采撤监听；全关无定时器；热状态单独开启仅通知；内存压力源仅在内存模块开启时创建（`MonitoringEngine.swift:77-115`）。测试验证详情打开时已关模块不采样 ✅。
- 无 LaunchAgents/LaunchDaemons/登录项 plist；登录项仅 `SMAppService.mainApp` 用户主动注册（`SettingsView.swift:166-177`），恢复默认会先注销（`:87`）✅。
- 无 FileManager/Process/外部命令（grep 为空 ✅）。

### 5.2 冗余/债务清单（✅存在，🔶影响）

| 项 | 位置 | 处置建议 |
| --- | --- | --- |
| 空英文 strings 表 | `en.lproj/Localizable.strings`（0 字节） | 补显式英文表 + 键一致性测试（P2） |
| 魔法高度数字 | `StatusPresentation.swift:88,93`；`MacMonitorApp.swift:185`；`SettingsView.swift:11-18` | 改 intrinsic sizing / 由 thickness 派生（P1/P2） |
| Release 测量入口 | `Preferences.swift:74-76`；`MacMonitorApp.swift:46-51` | 保留（measure.sh 依赖、零持久化、本地参数域）；或改 MEASUREMENT 构建旗标（P3 决策） |
| `NetworkReading.interfaces` 周期路径恒为 `[]` | `NetworkMonitor.swift:138` | 无害；详情路径才填充。可保留 |
| 手动 `button.highlight(true)` 旧交互 | `MacMonitorApp.swift:166` | 由 expandedInterfaceDelegate 取代（P1，§6） |
| 自定义详情背景覆盖原生材质 | `DetailsView.swift:72-76` | 移除，遵循 Liquid Glass 指引（P1，§6） |
| 性能文档数字过期（1.0 vs 1.0.1） | `PERFORMANCE.md:26` | 以 1.0.1 重测并更新（P0） |

无死代码/未用 import 的显著堆积；`PeriodicMonitor` 协议、`ReadingFormat`、`Language` 等均被使用 ✅。

---

## 6. UI / 交互 / Apple 最新设计规范（HIG + Liquid Glass）

### 6.1 符合项（✅）

- 原生 `NSStatusBarButton` + 模板图像继承系统前景/选中/缩放；SF Symbols（`arrow.up/arrow.down/cpu/memorychip/thermometer.medium/gauge.with.dots.needle.50percent` 等）；系统字体（`monospacedDigitSystemFont` 属 Apple 系统字体）；语义色；原生 `.preference` 工具栏设置窗（`SettingsView.swift:198`）；原生 `NSMenu` 命令（全关时）。
- 无障碍基础：状态项 `accessibilityLabel/Help`（`StatusPresentation.swift:71-79`）；详情指标 `accessibilityLabel/Value`（`DetailsView.swift:148-150`）；趋势摘要 value（`:174-176`）；排序按钮 label/help（`SettingsView.swift:116-124`）；increasedContrast 处理（`DetailsView.swift:226-241`）；动画关闭。
- 设置窗 `.titled,.closable`、禁 tabbing、`isReleasedWhenClosed=false` + 控制器释放，符合 HIG 设置窗惯例（`SettingsView.swift:190-197`）✅。

### 6.2 需现代化/偏离项（核心重构点）

**(a) 状态栏展开交互应改用 macOS 27 官方机制（最重要）✅依据 / 🔶收益**
- 现状：手动 `button.target/action = toggleDetails` + `button.highlight(true)` + `NSPopover`（`MacMonitorApp.swift:36-37,142-169`）。
- 官方：`NSStatusItem.h` 新增 `expandedInterfaceDelegate`/`expandedInterfaceSession`（`API_AVAILABLE(macos(27.0))`），头文件明确："**应使用此方法而非手动 target/action 切换界面**……使状态项参与键盘导航与菜单跟踪行为"。Apple 文档 JSON 确认 macOS 27.0 引入（[expandedInterfaceDelegate](https://developer.apple.com/documentation/appkit/nsstatusitem/expandedinterfacedelegate)）。
- 建议：`@available(macOS 27.0, *)` 分支实现 `NSStatusItemExpandedInterfaceDelegate`，在 `didBegin` 显示弹窗、`didEnd` 关闭，其它关闭路径调 `session.cancel()`；macOS 26 回退现有 target/action。移除手动 highlight hack。
- 收益：系统级键盘导航/菜单跟踪/ dismissal 一致性（HIG）。⏳实机 VoiceOver/键盘验收。

**(b) 移除自定义详情背景，让原生 Liquid Glass 材质生效 ✅官方指引**
- 现状：强制浅/深色时 `Rectangle().fill(.background)` 覆盖弹窗背景（`DetailsView.swift:72-76`）。
- 官方《Adopting Liquid Glass》原文（已抓取）："标准组件如 bars、sheets、**popovers**、controls 自动采用此材质"；"**减少自定义背景**……自定义背景与外观可能覆盖或干扰 Liquid Glass……**优先移除自定义效果，让系统决定背景外观**"。([adopting-liquid-glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass))
- 建议：删除该 `background` 覆盖，仅保留 `popover.appearance = preferences.appearance.appKit`（`MacMonitorApp.swift:152`）由系统材质呈现浅/深。`NSGlassEffectView`（macOS 26，[文档](https://developer.apple.com/documentation/appkit/nsglasseffectview)）**不需要**手动加入——弹窗已是系统玻璃容器，再加属重复玻璃。
- ⏳视觉验收：浅/深/系统 × Reduce Transparency/Increase Contrast 下可读性与原生观感（DESIGN.md 当初加覆盖是为对比度，需实机确认移除后仍可读）。

**(c) 状态栏高度由系统派生，勿硬编码 ✅探针 / 🔶风险**
- `NSStatusBar.system.thickness` 本机实测 **22.0**（探针），代码硬编码 23（`StatusPresentation.swift:88`）。建议用 `thickness`（或 button.bounds 高度）派生图像高度与 centerY，保留双行相对布局。⏳内置刘海屏/外接屏/缩放核对无裁切。

**(d) 固定 9.5pt 双行网速字号（🔶判断，建议保留但派生度量）**
- `StatusPresentation.swift:27` 用 9.5pt 满足菜单栏竖直空间（DESIGN.md:7 说明）。这是有文档依据的刻意取舍，属"系统字体的固定字号"，非自模拟视觉。建议保留双行设计，但把竖直度量改为由 thickness 派生以适配不同菜单栏高度。

**(e) 固定页/内容高度 → intrinsic sizing（🔶风险）**
- 详情高度表与设置页高度（§1.3）建议改 `NSHostingController.sizingOptions`/`.preferredContentSize` 或 SwiftUI 理想高度自适应，消除魔法数字、适配中文/辅助字号。需回归测试当初修复的"首次显示 SwiftUI 改宿主尺寸致弹窗越顶"问题（DESIGN.md:38）。⏳

**(f) 本地化（✅机制合规 / 🔶改进）**
- 应用内语言切换用手动 lproj bundle（`Preferences.swift:28-40`，公开 API）✅。Apple 亦提供系统设置级 per-app 语言；保留应用内选择器（用户便利）。建议补显式英文表 + zh/en 键一致性测试（zh 表 80 键 ✅）。

**(g) 可接受的小偏离（🔶判断）**
- 详情弹窗自带标题/关闭/底部按钮 chrome：工具类惯例（iStat 类），关闭按钮利于无障碍，可接受。
- 应用菜单仅 About/Settings/Quit + Window（`MacMonitorApp.swift:191-204`），无 Edit/Hide/Services：对 `LSUIElement` 无文本输入工具合理，非缺陷。
- `statusItem.behavior=[.terminationOnRemoval]`（`MacMonitorApp.swift:35`）：头文件证实该行为**隐含 RemovalAllowed**，用户 Cmd 拖出图标即终止 app。对"状态项即唯一 UI"的工具合理，建议在 README 注明。✅

### 6.3 无障碍/辅助显示 ⏳

VoiceOver 完整朗读、键盘导航（含新 expandedInterface）、Escape/窗外点击关闭、Reduce Motion/Contrast/Transparency 实机切换均列 `TEST_REPORT.md:31` Pending，需实机验收。代码层基础已具备 ✅。

---

## 7. 安装 / 运行 / 退出 / 卸载残留

### 7.1 已验证 ✅

- **安装**：拖拽式 app bundle，无 installer/pkg/脚本注入；无 Helper/Daemon/LaunchAgents（源码 + pbxproj）。
- **运行写入**：仅 UserDefaults（沙盒容器内）；状态项 `autosaveName="MacMonitorStatus"` 位置/可见性也存容器（`MacMonitorApp.swift:34`）。无容器外文件/缓存/日志（grep FileManager/write 为空）。
- **退出**：Cmd-Q/Quit → `applicationWillTerminate` 移除观察者、停引擎、移除状态项（`MacMonitorApp.swift:59-63`）；测量 PID 退出后消失（其报告 ✅）。设置窗 `isReleasedWhenClosed=false` + `windowWillClose` 置 nil 控制器，避免窗体泄漏（`SettingsView.swift:197`、`MacMonitorApp.swift:221-225`）✅。
- **无网络/遥测/追踪**：lsof 套接字抽查空 + 源码无网络调用 + 符号审计 ✅。
- **签名产物完整性（我实测）**：
  - ZIP 解包到普通本地目录 → `codesign --verify --strict` **通过**，`satisfies its Designated Requirement`，flags 0x10000(runtime) ✅。
  - **工作区 `build.nosync/MacMonitor.app` 严格校验失败**：`Disallowed xattr com.apple.FinderInfo`（iCloud 管理 Desktop 自动附加）。README:22 已说明此现象并建议 ZIP 解包到普通目录。`build.sh:13-15` 构建时剥离一次，但 iCloud 会重新附加。→ **建议用户从 ZIP 解包的本地副本启动/分发**；这是环境产物问题，非代码缺陷 ✅。

### 7.2 卸载残留与推测 🔶/⏳

- 卸载 = 移废纸篓 app + 可选删 `~/Library/Containers/com.macmonitor.MacMonitor`（README:9）。容器内含全部偏好/状态项 autosave，删除即干净 ✅。
- **登录项残留风险（🔶）**：若用户未在设置先关"登录时启动"就删 app，`SMAppService.mainApp` 的 BTM 注册可能留下孤儿条目（系统不保证即时清理）。README 已要求先关再删。建议保留该指引；可选在应用内加一句卸载提示。**不**建议退出时自动注销（会破坏跨退出登录启动语义）。⏳实机登出/登录验证（`TEST_REPORT.md:30` Pending）。
- 无 launchd job、无容器外残留（源码保证 ✅）。项目目录/构建缓存可独立清理（build.nosync 已 gitignore ✅）。

---

## 8. 最佳重构架构、技术选型、实施优先级与可量化验收

### 8.1 目标架构（保持现状骨架，外科手术式改进）

```
NSApplication(LSUIElement, 单进程)
├─ MainActor
│  ├─ Preferences(@Observable, UserDefaults, 仅变更写入)
│  ├─ StatusPresentation(NSStatusBarButton + 模板NSImage, 高度由thickness派生)
│  ├─ NSStatusItem.expandedInterfaceDelegate(macOS27 @available) ──► NSPopover(原生Liquid Glass材质)
│  │     └─ NSHostingController(DetailsView, intrinsic sizing, 无自定义背景)
│  │           └─ TrendPlot(NSView/NSBezierPath, 语义色, increasedContrast)
│  └─ SettingsWindowController(.preference工具栏, intrinsic页高)
│        └─ SettingsView(SwiftUI Form, SMAppService.mainApp)
└─ 串行 utility 队列 (MonitoringEngine, @unchecked Sendable 队列封闭)
   ├─ 单 DispatchSourceTimer(合并到期, leeway随间隔)
   ├─ NetworkMonitor(sysctl NET_RT_IFLIST2 + SC分类 + getifaddrs详情)
   ├─ CPUMonitor(host_statistics HOST_CPU_LOAD_INFO, 保守回绕)
   ├─ MemoryMonitor(host_statistics64 HOST_VM_INFO64 + vm.swapusage + 压力事件源)
   └─ ThermalMonitor(ProcessInfo.thermalState 通知)
   └─ 世代编号过滤 + Snapshot相等门控 ──► main.async 交付
```

**技术选型不变**：Swift 6 + AppKit + SwiftUI + Foundation/Observation + SystemConfiguration + ServiceManagement + Darwin(Mach/BSD)。零第三方、单进程、沙盒。**不引入** actor 重写/Combine/MenuBarExtra/Helper/SMC/私有 sysctl。

### 8.2 实施优先级（每项独立、可回滚、测试+签名Release测量门控）

**P0 — 先测量归因，不改行为（建立基线）**
1. 以 1.0.1 签名 Release 重测六配置 + 详情/设置，更新 `PERFORMANCE.md` 数字与包体大小（960,117 B）。
2. Instruments System Trace 归因空闲 ~3/s 唤醒与各模块周期回调实际执行次数（`TEST_REPORT.md:34` Pending）。
3. Instruments Allocations 抓首次运行 138 MB 尖峰栈，归因或解释；10 次连续启动闭窗峰值核对。
4. 稳定负载下与 Activity Monitor 同步交叉核对 CPU/内存；受控 LAN iperf3 吞吐核对网络速率。
   → 产出基线报告，作为后续改动验收对照。

**P1 — 官方 API 现代化（低风险、高合规价值）**
5. 采用 `NSStatusItem.expandedInterfaceDelegate`/`expandedInterfaceSession`（macOS 27 `@available` 分支，26 回退），移除手动 `button.highlight`。
6. 状态栏图像高度/centerY 由 `NSStatusBar.system.thickness` 派生，去除 23/16.75/6.25 魔法数字。
7. 移除 `DetailsView` 自定义 `.background` 覆盖，依赖原生弹窗 Liquid Glass 材质 + `popover.appearance`。
8. 文档同步（版本/包体/测量/卸载与登录项指引、状态项 removal 行为说明）。

**P2 — 健壮性/能源/UX（中等）**
9. 详情弹窗与设置页改 intrinsic content sizing，替换高度表；回归"弹窗越顶"修复。
10. 定时器 leeway 随间隔放大（`min(500ms, interval/4)`，下限 120ms），保持实际经过时间速率算法。
11. 内存压力 UX 文案/tooltip 改进（诚实"未报告"态，不伪造 Normal）——**需你确认措辞**。
12. 补显式英文 strings 表 + zh/en 键一致性单元测试。
13. （可选微优化）StatusPresentation 宽度样本布局按 (compact,language) 缓存。

**P3 — 测试/卫生（可选）**
14. 扩展测试：合成多地址/截断 IFINFO2 报文、ENOMEM 路径、Schedule 相位保留、可注入时钟的睡醒基准重建、本地化键一致性。
15. 决策：Release 测量入口保留（推荐）vs MEASUREMENT 构建旗标分离。
16. Info.plist 元数据卫生（`LSApplicationCategoryType`、`NSHumanReadableCopyright`，可选）。

### 8.3 可量化性能/质量验收标准（签名 Release，参考机 M5 Pro，`scripts/measure.sh` + Instruments）

| 维度 | 验收阈值 | 方法 |
| --- | --- | --- |
| 空闲(全关) | 平均 CPU ≤0.01%；Footprint ≤20 MB；interrupt 唤醒 ≤2/s（归因后，stretch） | measure.sh + System Trace |
| 仅网络(2s) | 平均 CPU ≤0.05%；Footprint ≤25 MB | measure.sh |
| 全开(闭窗) | 平均 CPU ≤0.1%；Footprint ≤35 MB；唤醒 ≤6/s | measure.sh |
| 详情打开 | Footprint ≤50 MB；24h 漂移 ≤5 MB | measure.sh 长采 |
| 首次尖峰 | 归因/解释；10 次连续启动闭窗峰值均 ≤50 MB | Allocations |
| 长期稳定 | 72h 无崩溃/泄漏，mach 端口计数稳定 | Instruments + 长采 |
| 磁盘 | 包体 ≤1.5 MB；运行写差 0（设置变更除外） | stat + measure.sh |
| 网络 | 0 套接字、0 外部请求 | lsof + 源码/符号审计 |
| 网络精度 | 受控 LAN ≥100 MB/s 下与 iperf3 ±2%；计数差分精确 | 受控吞吐 |
| CPU 精度 | 稳定负载与 AM ±1pp | 同步交叉 |
| 内存精度 | 稳定负载与 AM ±3%（近似口径已标注） | 同步交叉 |
| 睡醒 | 首样本重建基准（先 — 后有效），无伪造尖峰，图表不跨睡眠 | 实机合盖 |
| 启动 | 冷启动状态项可见 ≤500 ms（基线待测） | 计时 |
| UI | 2 屏 × 刘海/非刘海 × 浅/深 × zh/en × 紧凑/常规 无裁切/越顶 | 实机截图 |
| 无障碍 | VoiceOver 朗读全部模块/值/图例；完整键盘导航(含 expandedInterface)；Escape/窗外点击关闭 | 实机 |
| 卸载 | 先关登录项→删 app+容器后无 BTM 条目/launchd job/容器外文件 | 实机登出登录 |
| 安全 | ZIP 解包严格 codesign 通过；仅沙盒 entitlement；nm 私有符号扫描干净；ASan/TSan 绿 | codesign/nm/test.sh |

### 8.4 风险与回滚

- 每个 P1/P2 改动独立提交、 behind 测试；保留世代编号架构与队列封闭；macOS 27 API 用 `@available` 回退，不抬高部署目标。
- 任何改动以"签名 Release 测量不劣化 + 数据准确性不下降 + 安全审计干净"为合并门控。
- 视觉/无障碍/睡醒/登录项/受控吞吐等 ⏳ 项必须实机通过后才宣称达标；未通过项保持 Pending，不以推测充数。

---

## 9. 证据索引

### 9.1 源码（本仓库）
- `MacMonitor/MacMonitorApp.swift`（生命周期/状态栏/弹窗/睡眠/测量入口）
- `MacMonitor/Preferences.swift`（偏好/语言/格式化/测量入口）
- `MacMonitor/Monitoring/MonitoringEngine.swift`（调度/队列/发布）
- `MacMonitor/Monitoring/NetworkMonitor.swift`（sysctl 路由/SC 分类/地址）
- `MacMonitor/Monitoring/CPUMonitor.swift`、`MemoryMonitor.swift`、`ThermalMonitor.swift`、`Readings.swift`
- `MacMonitor/UI/StatusPresentation.swift`、`DetailsView.swift`、`SettingsView.swift`
- `MacMonitor/Info.plist`、`MacMonitor.entitlements`、`MacMonitor.xcodeproj/project.pbxproj`
- `Tests/MonitoringTests.swift`（9 项）、`scripts/{build,test,measure}.sh`、`scripts/measure.c`
- 文档：`README/ARCHITECTURE/DESIGN/PERFORMANCE/SECURITY/TEST_REPORT/THIRD_PARTY_NOTICES/AGENTS.md`
- 测量原始数据：`build.nosync/measurements/*.csv|connections|children`

### 9.2 SDK 头文件（MacOSX27.2.sdk，本机 Xcode 27.2）
- `usr/include/sys/socket.h:543`（NET_RT_IFLIST2）、`net/route.h:214`（RTM_IFINFO2）、`net/if.h:204,215`（if_msghdr2/if_data64）
- `usr/include/mach/mach_host.h:243,284`；`mach/host_info.h:179,185,249-270`；`mach/machine.h:76-79`；`mach/vm_statistics.h:144-173`；`mach/kern_return.h:108`（KERN_NO_ACCESS=8）
- `usr/include/sys/sysctl.h:527,539`（VM_SWAPUSAGE/xsw_usage）
- `AppKit/Headers/NSStatusItem.h`（behavior、expandedInterfaceDelegate macOS27）、`NSStatusItemExpandedInterfaceSession.h`、`NSGlassEffectView.h`（macOS26）、`NSStatusBar.h:31`（thickness）、`NSPopover.h`
- `Foundation/Headers/NSProcessInfo.h:167,452-475`（thermalState）
- `SwiftUICore.swiftmodule/arm64e-apple-macos.swiftinterface:3083-3085`（glassEffect macOS26）；`SwiftUI.swiftmodule/...:2378+,6179+`（MenuBarExtra）

### 9.3 本机只读探针（/tmp，未触碰项目；非沙盒 CLI）
- pagesize=16384；physicalMemory=25769803776；thermal=0
- HOST_CPU_LOAD_INFO result=0；300ms tick busy≈21.4%
- **HOST_CPU_COUNTERS_INFO result=8 = KERN_NO_ACCESS "(os/kern) no access"**
- HOST_VM_INFO64 result=0；used 估算 16614 MB；vm.swapusage result=0 used=0
- **内存压力源激活后 1.5s/3s 均无事件，data=0**
- SCNetworkInterface：en0=IEEE80211，en1–6=Ethernet，bridge0=Bridge
- route dump ok=0，11200 字节
- **NSStatusBar.system.thickness=22.0**
- `sysctl -a` 见 kern.memorystatus_level=70（但公开 sysctl.h 未声明 → 拒绝）

### 9.4 二进制/签名审计（本机）
- `otool -L`：仅系统框架 + /usr/lib/swift 运行时
- `nm -u`：仅公开符号；`strings`：无 AppleSMC/IOHIDEvent/IOReport/memorystatus//dev/sudo/launchd
- `codesign -d --entitlements`：仅 app-sandbox；flags 0x10000(runtime)
- ZIP 解包严格校验通过；工作区副本因 com.apple.FinderInfo（iCloud）严格校验失败
- 当前 1.0.1 包体 960,117 B（文档 1.0 为 924,819 B）

### 9.5 Apple 官方文档（已抓取/核对）
- [NSStatusItem.expandedInterfaceDelegate](https://developer.apple.com/documentation/appkit/nsstatusitem/expandedinterfacedelegate)（macOS 27.0）
- [NSGlassEffectView](https://developer.apple.com/documentation/appkit/nsglasseffectview)（macOS 26.0）
- [Adopting Liquid Glass](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass)（popovers 自动采用；移除自定义背景）
- [Reducing your app's battery use](https://developer.apple.com/documentation/xcode/reducing-your-app-s-battery-use)
- [ProcessInfo.thermalState](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property)
- [SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice)
- [HIG: The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
- [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem)

---

## 10. 等待批准

本阶段**仅分析与方案**，未改动任何项目代码/配置/依赖。请审阅以上结论与优先级。

**需要你拍板的决策点**：
1. 是否按 P0→P1→P2→P3 顺序实施？是否同意"保持 macOS 26.0 目标 + macOS 27 API `@available` 分支"？
2. P1(b) 移除详情自定义背景、改用原生 Liquid Glass 材质——是否同意（需实机视觉验收对比度）？
3. P2(11) 内存压力"未报告"态的文案措辞偏好（保持诚实未知，不伪造 Normal）。
4. P3(15) Release 测量入口：保留（推荐）还是构建旗标分离？
5. 验收阈值（§8.3）是否认可，或需调整目标值？

批准后我将按优先级逐项实施，每项附测试与签名 Release 测量证据，未通过的 ⏳ 项保持 Pending。
