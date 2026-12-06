# 架构与计算口径

应用通过一个 `NSStatusItem` 映射用户选择的模块顺序。AppKit 负责生命周期、状态栏、原生菜单和弹出面板。SwiftUI 构建设置与详情内容。偏好由 `UserDefaults` 维护，应用仅在设置变更时写入。图表用 AppKit NSView 和 NSBezierPath 绘制。

## 生命周期

串行 utility 队列持有采样状态、一个可取消的单次 DispatchSourceTimer 和各模块截止时间。到期时合并处理，跳过已过期的调度槽。定时器 leeway 随下一个到期任务的间隔缩放（1 s 间隔 250 ms，更长间隔 500 ms）；速率始终用实际经过时间计算，因此放宽 leeway 不会改变数值。Swift 6 严格并发检查下，状态经可发送值传输给 Main Actor。世代编号过滤旧的配置与详情回调。

模块关闭时立即撤下展示，队列按序取消相应采样或监听、清除基准与历史。所有周期模块关闭后取消定时器。热状态单独开启时仅订阅系统通知。收到睡眠通知时停采，唤醒后重新建立基准和历史。隐藏详情时继续保留固定的 64 槽环形缓冲，每条趋势只取最近 60 秒。隐藏时不执行图表构建或 IP 枚举。

## 状态栏与详情面板

macOS 27 起，状态项设置 `NSStatusItem.expandedInterfaceDelegate`：系统负责开始/结束“展开界面”会话，应用在 `statusItem(_:didBegin:)` 显示 `NSPopover`，在 `statusItemDidEndExpandedInterfaceSession(_:animated:)` 关闭；Escape、点击面板外部或关闭按钮关闭面板后调用 `expandedInterfaceSession?.cancel()`，让系统同步菜单栏状态。这使状态项参与系统键盘导航和菜单跟踪，不再手动切换按钮高亮。macOS 26 回退为按钮 target/action。

状态栏图像高度、图标与双行文字的竖直位置全部由 `NSStatusBar.thickness` 派生（本机刘海屏为 22 pt），不写死像素。各模块按当前文字和图标计算宽度，双行网速以较宽的一行为准。`NSStatusItem.variableLength` 随图像宽度调整状态项，并由 AppKit 提供外侧边距。

详情面板不绘制自定义背景，直接呈现系统弹出面板的 Liquid Glass 材质；手动指定浅色/深色时仅设置 `popover.appearance`。面板高度在显示前用 SwiftUI 理想尺寸（固定宽度）测量，并以屏幕高度为上限，超出时内部滚动，不再维护按模块的像素高度表。设置窗口各页高度同样按理想尺寸测量，并按页面和语言缓存。

## 测量入口

应用从 `UserDefaults.argumentDomain` 读取仅用于开发测量的启动参数，不写入偏好：`-monitorModules <network,cpu,memory,thermal>` 指定模块，`-monitorShow details|settings` 在启动后打开窗口，`-monitorAppearance System|Light|Dark`、`-monitorLanguage System|en|zh-Hans`、`-monitorCompact 0|1` 覆盖外观。`scripts/measure.sh` 依赖这些入口。

## Network

`sysctl(CTL_NET, PF_ROUTE, …, NET_RT_IFLIST2)` 读取 `RTM_IFINFO2` 的 64 位收发计数。路由消息长度、记录版本和 sockaddr 长度逐项检查。预分配缓冲区在网络模块停止时释放。若接口拓扑增大导致 ENOMEM，重试一次。

以 `SCNetworkInterfaceCopyAll` 分类物理 Wi‑Fi、以太网和 WWAN 硬件，选取活动物理 `en*` 接口。统计所有合格物理链路各自的差分后求和。VPN、Docker 虚拟网桥、Loopback 和其它软件接口排除，VPN 封装的流量由物理承载链路计数一次。总量会包括链路栈统计的本地网流量与协议开销。详情用 `getifaddrs` 和 `getnameinfo(NI_NUMERICHOST)` 读取数字 IPv4/IPv6 地址。按 DHCP/IP 切换观察到的流量仍由接口计数器决定。没有路由消息时显示不可用，已知无活动物理链路时显示零。接口首次出现、64 位计数回绕或重置时重新建立基准，同时保留其它有效链路。无法观测发生在两次采样之间且未改变任何可见计数器的瞬时链路切换。默认 2 秒，可选 1、2、3、5 秒。速度以 SI 1000 进制显示。

`getifaddrs` 的地址枚举适合详情，其 AF_LINK 底层统计在 SDK 中不是所需的 64 位数据结构。选择带 `if_data64` 的路由视图，避免 32 位字节计数在高速链路上回绕造成歧义。应用没有网络 socket 调用。

## CPU

`host_statistics(HOST_CPU_LOAD_INFO)` 提供整机 User、System、Nice 和 Idle tick。相邻计数作差后，使用率为 (User + System + Nice) / 总 tick。数据归一化到 0–100%，按系统提供的 CPU 时间聚合 P/E 核，与各核心理论性能无关。基准缺失、零增量及异常重置时等待下一次有效差分。32 位 tick 在接近最大值时允许回绕。评估过 `host_processor_info`，后者会分配每核数据，本需求使用整机聚合即可。默认 2 秒，可选 1、2、3、5 秒。

## Memory

`host_statistics64(HOST_VM_INFO64)` 读取 Mach 页统计，使用 `getpagesize()` 转为字节，`ProcessInfo.physicalMemory` 提供总物理内存。已使用估计为 `max(anonymous − purgeable, 0) + wired + compressor`，上限为总量。可用量是物理总量减去该估计。Active、Inactive 表示页面队列，分别单列，可能与其它分类重叠。Wired 为不可分页物理内存。Compressed 使用压缩器占用的物理页面。Cached Files 近似为 file-backed + purgeable。Purgeable 单列表示可清除统计量。Swap Used 来自只读 `vm.swapusage`，单列且独立于物理内存。上述口径近似 Activity Monitor，Apple 未公布完整聚合算法。

Memory Pressure 来自 `DispatchSourceMemoryPressure` 的 normal、warning、critical 事件。系统只在压力等级变化时发出通知，因此在收到首个事件前面板显示“系统尚未报告”，不推断或伪造 Normal 等级；事件等级与 Activity Monitor 连续图的取样方式不同。默认 5 秒，可选 2、5、10、30 秒。

SDK 27.2 声明的 `HOST_CPU_COUNTERS_INFO`（64 位 CPU 时间/能量计数）对本应用的普通沙盒进程返回 `KERN_NO_ACCESS`，`kern.memorystatus_level` 等 jetsam 内核接口未在公开头文件声明，均不使用。

## Thermal State

`ProcessInfo.thermalState` 及 `thermalStateDidChangeNotification` 提供 Nominal、Fair、Serious 和 Critical。面板注明这是 macOS 热状态。M5 Pro 和本机 SDK 的公开接口中，未确认符合沙盒与稳定性要求的只读芯片摄氏温度接口，因此设置显示“随系统状态变化”。

[XNU host 统计接口](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/host_info.h) · [XNU VM 页字段](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/vm_statistics.h) · [Apple Thermal State](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property)
