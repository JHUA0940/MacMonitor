# 验证报告

实机 Mac17,9，Apple M5 Pro，24 GiB，macOS 27.2.1（26B131）。Xcode 27.2（27B52），SDK 27.2，Swift 6.4.2，ARM64。测试版本为重构后的 1.0.1（2），Apple Development 签名 Release。

## 已通过（自动化）

| 检查 | 证据 |
| --- | --- |
| Release 构建、Swift 6 严格并发 | `scripts/build.sh`（签名 Release）与 `scripts/test.sh`（Debug）构建成功，无 Swift 编译警告；`SWIFT_TREAT_WARNINGS_AS_ERRORS=YES`。 |
| XCTest | 12 项通过：CPU tick 差分及回绕、网络逐接口高速差分及重置、报文截断、内存计算、历史窗、16 种模块组合的调度、定时器 leeway 随间隔缩放、打开详情时已关闭模块停采、设置持久化/恢复、启动参数覆盖不写入偏好、本地化表中英文键完全一致、实机系统读取。 |
| ASan、TSan | 各运行完整的 12 项 XCTest，均通过。通过结果仅适用于覆盖的测试路径。 |
| 签名、架构、依赖 | ZIP 解包后的 ARM64 App 通过严格签名验证；Hardened Runtime 存在；`otool -L` 仅系统框架与 Swift 运行时；`nm -u` 仅公开符号。 |

## 已通过（运行时与结构）

| 检查 | 证据 |
| --- | --- |
| 沙盒 Release 运行 | 签名 Release 在 App Sandbox 下正常启动、采样并显示状态栏读数；entitlements 仅 `com.apple.security.app-sandbox`。 |
| macOS 27 展开界面会话 | 以 `-monitorShow details` 打开面板时，系统自动开始 `NSStatusItemExpandedInterfaceSession`（跟踪日志显示 didBegin → 面板保持显示），关闭后 `popoverDidClose` 与 `didEnd` 各触发一次，无重复开关。 |
| 面板与窗口尺寸 | 详情面板 330 pt 宽、上限 600 pt，内容区按 SwiftUI 理想尺寸测量；设置窗口各页高度由测量得出。截图结构分析确认底部按钮可见、无裁切。 |
| 进程回收 | 六种配置的 Release 进程退出后复查 PID，`ps` 末次检查无子进程，`lsof -i` 无网络套接字（`build.nosync/measurements-after/*.children|connections` 全部为空）。 |
| 性能 | 见 [PERFORMANCE.md](PERFORMANCE.md) 的重构前后对比。 |

## 数据交叉检查

- Activity Monitor 对照（1.0 记录）：整机 User 5.16%、System 5.41%、Idle 89.43%，MacMonitor 示例 User 7.5%、System 5.3%、Idle 87.1%。动态桌面负载与采样周期不同，只能确认量级和口径。
- 内存读数在 24 GB 物理内存机器上与 Activity Monitor 的 17.98–18.56 GB 处于同一区间（18.31 GB）。采集口径未在重构中改动。
- 受控吞吐实测仍待完成。

## Pending

| 项目 | 可复现方法 |
| --- | --- |
| 视觉验收（人工） | 验证模块标题与读数的对齐、比例条与热状态指示的观感，以及明亮桌面上 Liquid Glass 材质的可读性。 |
| 首次运行内存尖峰归因 | 在高系统负载下（如同时运行 `scripts/test.sh`）反复启动全开配置，约三成运行会出现 1–2 秒的 ~130 MB 瞬时 Footprint，随后稳定在 ~30 MB。`sample` 与 `lsof` 显示此时进程内初始化了系统 RenderBox/Metal/MetalPerformanceShaders/CoreMaterial 渲染栈（Liquid Glass 管线），并非采集代码分配；仅用 AppKit 状态项的最小程序在 13 轮中未复现，但样本量不足以排除。精确触发点需要 Instruments Allocations/Time Profiler 在允许调试的构建上现场捕获（Hardened Runtime 阻止了自动附加）。 |
| 睡眠和唤醒 | 记录 Release 唤醒和 I/O 计数，手动合盖并唤醒。确认首个 CPU/网络点重建基准，图表不连过睡眠间隔。 |
| 登录启动 | 在本机主动开启设置、按需批准后登出再登录，确认只启动主 App。关闭并再次登录，确认不再自动启动。验收过程中登录启动保持关闭。 |
| 无障碍实机切换 | 通过 VoiceOver 读取各模块、数值和图例。手动切换 Reduce Motion、Increase Contrast 与 Reduce Transparency 后对照截图，检查完整键盘导航（含 macOS 27 展开界面会话的键盘进入/退出）、焦点顺序、Escape 关闭和窗口外点击关闭。 |
| macOS 26 回退路径 | 在 macOS 26 上确认按钮 target/action 回退可打开/关闭面板。 |
| 外接屏重新排列及其它缩放 | 在已连接屏幕上移动活动窗口，分别从两块屏幕点击状态项，并切换缩放复核弹出位置及裁切。 |
| 长期稳定性及诊断 | 用 Release 在代表负载下分别运行 24 小时和 72 小时，用外部采样器按阶段比较 Footprint，用 Instruments Allocations 和 File Activity 复核。 |
| 网络链路场景 | Wi‑Fi 切换、Ethernet 插拔、VPN、Docker，以及两条可控链路的断开/切换；对允许的 LAN 主机做定时文件传输，按收发字节和实测间隔核对高速吞吐。 |
