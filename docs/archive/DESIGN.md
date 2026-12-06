# 界面设计

## 设计语言

克制、信息优先、完全由系统材质与系统字体承载：不绘制自定义面板背景，不使用渐变、阴影或玻璃叠层，不做动画。颜色只来自语义色（`labelColor`、`secondaryLabelColor`、`controlAccentColor` 及其透明度变体、`quaternaryLabelColor`），因此自动适配浅色/深色、增强对比度与降低透明度。层级由字重、字号和间距表达，而不是由卡片和边框表达。参考 Apple Control Center 的“标题 + 当前值 + 细线条指示”结构，以及 iStat Menus 的紧凑行式指标，但全部以公开 AppKit/SwiftUI 控件实现。

## 菜单栏

状态栏用原生 NSStatusBarButton 和模板图像继承系统前景色、选中态和菜单栏缩放。单个可移动状态项节省系统横向间距；CPU、内存和热状态用 SF Symbols 加百分比或状态词。网速为上下两行左对齐，箭头贴近等宽数字（`monospacedDigitSystemFont` 9.5 pt medium），单位用更小的系统字号（8.5 pt）跟随数值；CPU 与内存数值为 11 pt medium，符号与数值间距 3 pt，网速 2 pt。所有竖直位置由 `NSStatusBar.thickness` 派生。各模块宽度随实际读数变化，状态项外侧使用 AppKit 的系统边距。紧凑模式缩减模块间距并使用 B、K、M、G 标签。

## 详情面板

开启模块时，点击状态项由系统展开界面会话（macOS 27 `NSStatusItem.expandedInterfaceDelegate`）打开瞬时 NSPopover；面板背景即系统 Liquid Glass 材质，手动指定浅色/深色仅切换 `appearance`。面板结构：

1. 标题行：应用名（headline）与关闭按钮。
2. 每个模块一个区块，区块标题行左侧为 SF Symbol + 模块名（headline），右侧是该模块最值得一眼看到的当前值（body semibold，等宽数字）：网速为“↓ 下载 ↑ 上传”，CPU 和内存为百分比，热状态为状态词。
3. 区块正文：一条 6 pt 的比例条（CPU 为 User/System/Nice/Idle 四段，内存为 Wired/Compressed/其它已用/可用四段，热状态为四段等级指示），均以强调色的透明度变体和系统四级标签色着色；随后是标签为次要色、数值为等宽数字的指标行；CPU 另有 User/System/Nice/Idle 四行，内存列出 Used/Available/Wired/Compressed/Cached/Purgeable/Active/Inactive/Swap/Pressure，网络列出最近 60 秒的下载与上传峰值并可展开接口与本地 IP。
4. 趋势图：AppKit NSView + NSBezierPath 绘制的 44 pt 折线，下载为强调色实线、上传为标签色虚线，仅在增强对比度时加粗；图例为次要色说明文字。
5. 底部：Settings…、About 与 Quit 三个原生按钮。

面板高度在显示前按固定宽度测量 SwiftUI 理想尺寸，以屏幕高度为上限，超出时内部滚动。关闭按钮、Escape、窗口外点击均经弹出面板生命周期关闭，并通知系统结束展开界面会话。

## 设置窗口

全部关停时状态项改为原生 NSMenu 承载 About、Settings… 与 Quit。设置窗口使用 AppKit 原生偏好设置工具栏（四个图标 + 文字按钮），内容为 SwiftUI 分组 Form；窗口高度按当前页的理想尺寸测量并随页面和语言调整，上下箭头按钮提供可键盘访问的排序。About 页显示应用名与版本。

## 可访问性与外观

监控按钮和详情指标有可访问名称与值；趋势图向辅助技术提供最小值/峰值摘要；比例条与热状态指示对辅助技术隐藏，信息由相邻指标行提供。开启更多模块时，系统决定菜单栏可见区域，应用提供紧凑选项。实机截图（浅色、深色、中英文、重构前后对比）见 `screenshots-after/` 与 `screenshots-compare/`。

## Apple 资料

- [HIG](https://developer.apple.com/design/human-interface-guidelines/) · [Designing for macOS](https://developer.apple.com/design/human-interface-guidelines/designing-for-macos) · [The menu bar](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar) · [Menus](https://developer.apple.com/design/human-interface-guidelines/menus) · [Settings](https://developer.apple.com/design/human-interface-guidelines/settings) · [原生偏好设置工具栏](https://developer.apple.com/documentation/appkit/nswindow/toolbarstyle-swift.enum/preference)
- [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) · [Typography](https://developer.apple.com/design/human-interface-guidelines/typography) · [Color](https://developer.apple.com/design/human-interface-guidelines/color) · [Materials](https://developer.apple.com/design/human-interface-guidelines/materials)
- [SF Symbols](https://developer.apple.com/sf-symbols/) · [Apple Design Resources](https://developer.apple.com/design/resources/) · [macOS 27.2 SDK](https://developer.apple.com/documentation/macos-release-notes/macos-27_2-release-notes) · [Modernize your AppKit app](https://developer.apple.com/videos/play/wwdc2026/289/)

## Lemon 源码研究

核对 Tencent/lemon-cleaner 的 `2ed3d0444719c974ed9599dc78de095322cb60a8`。下列路径相对于该提交。 [固定版本源码](https://github.com/Tencent/lemon-cleaner/tree/2ed3d0444719c974ed9599dc78de095322cb60a8)

| 路径 | 观察与采用的设计 |
| --- | --- |
| `Tools/LemonMonitor/LemonMonitor/Monitor/Status/QMStatusMonitorView.{h,m}` | CPU、内存和温度为紧凑模块。CPU 数值与标签原用 11/7 pt 两层，网络使用 9 pt 双行、固定约 40 pt 和分开的箭头资产。MacMonitor 参考空隙很小的箭头与读数、字号略小的单位，使用自适应宽度的双行布局、SF Symbols 和完整的默认速率单位。 |
| `Tools/LemonMonitor/LemonMonitor/Monitor/LMMonitorController.m` | 研究菜单栏挂接、开关和弹出窗口。参考版本含旧的优先级选择器、动画 timer 与其它扫描入口。MacMonitor 使用公开状态项、标准拖动和按需采样。 |
| `localPod/QMCoreFunction/QMCoreFunction/Classes/LMMonitor/McStatMonitor.m`、`McMonitorFuction.m` | Lemon 有递归异步回调、界面开启时额外采样的分支，以及进程采样路径。MacMonitor 在模块级取消采样，弹窗仅增加已开模块的 IP 枚举和图表绘制。 |
| `localPod/LemonStat/LemonStat/Classes/src/McNetInfo.m`、`McCpuInfo.m`、`McMemoryInfo.m` | 参考资料使用绝对时间差及计数差，并在 CPU 路径分配和释放 tick 缓冲。MacMonitor 用聚合 Mach tick、带边界检查的 64 位逐接口基准及直接的 Mach 页统计。 |
| `Tools/LemonMonitor/LemonMonitor/Monitor/QMNetworkPlotView.m`、`LMSystemFeatureViewController.m` | 参考资料计算图形上限、维护历史，并绘制带渐变的网速图。MacMonitor 绘制固定时间窗的折线，使用系统语义色和图例。 |
| `Tools/LemonDaemon/LemonDaemon/Monitor/SMC/McTemperatureInfo.m`、`CmcTemperature.m`、`CmcAppleSmc2.m` | 参考资料依赖 daemon 中的机型相关 SMC 键和访问通道。MacMonitor 采用 Foundation 热状态。 |

## 历史视觉验证

早期版本记录了浅色、深色、中英文、单模块和多模块等验证配置。自动化检查覆盖面板尺寸、滚动和底部按钮。VoiceOver、辅助显示选项与完整键盘导航仍列于[测试报告](TEST_REPORT.md)。
