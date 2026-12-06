# 安全审计

历史 Release 验证使用 Apple Development 签名，应用标识为 `com.macmonitor.MacMonitor`。交付路径的可执行文件为 ARM64，Mach-O 标记 `0x10000(runtime)`。严格签名校验通过，签名内容仅包含 `com.apple.security.app-sandbox = true`。项目设定关闭 Xcode 基础 Entitlement 注入，避免开发证书为 Release 自动加入调试附加权限。签名包与 ZIP 解包均在普通本地目录严格验证通过。

```sh
codesign --verify --strict --verbose=2 build.nosync/MacMonitor.app
codesign -dv --verbose=4 build.nosync/MacMonitor.app
codesign -d --entitlements - --xml build.nosync/MacMonitor.app
otool -L build.nosync/MacMonitor.app/Contents/MacOS/MacMonitor
nm -u build.nosync/MacMonitor.app/Contents/MacOS/MacMonitor
```

## 公开 API 与权限

逐一复查应用 Swift 源码、Info.plist、entitlements、Xcode 设置及链接结果（SDK MacOSX27.2）。链接均指向 macOS 系统库或 Swift 系统运行时，无第三方代码。二进制未定义符号仅含公开接口：`host_statistics`/`host_statistics64`（`mach/mach_host.h`）、`sysctl`/`sysctlbyname`（`NET_RT_IFLIST2`、`vm.swapusage`）、`getifaddrs`/`getnameinfo`、SystemConfiguration 的 `SCNetworkInterface*`、Foundation 的 `ProcessInfo.thermalState`、Dispatch 内存压力源、ServiceManagement 的 `SMAppService`，以及 AppKit/SwiftUI 控件。macOS 27 的 `NSStatusItem.expandedInterfaceDelegate` 为公开 AppKit API（`NSStatusItem.h`，`API_AVAILABLE(macos(27.0))`）。字符串扫描不含 AppleSMC、IOHIDEvent、IOReport、memorystatus、`/dev/` 或 launchd 相关内容。

明确不使用：AppleSMC/IOKit 非公开温度通道、jetsam 的 `memorystatus` 内核接口（未在公开头文件声明）、`HOST_CPU_COUNTERS_INFO`（公开声明但对本应用返回 `KERN_NO_ACCESS`）、任何需要 Root、特权 Helper、Daemon 或额外 entitlement 的实现。应用不申请网络客户端/服务端、文件、相机、麦克风或自动化权限。

## 数据与网络

应用不发起网络连接，也不监听端口；网络路径只读取接口计数与数字地址（`NI_NUMERICHOST`，不做 DNS 查询）。无遥测、无用户追踪、无分析 SDK。存储仅为本应用设置，位于沙盒容器的 UserDefaults；`NSStatusItem` 的位置记忆同样落在容器内。内存中的趋势与地址在对应模块关闭后释放。登录项仅在用户操作时通过 `SMAppService.mainApp` 注册现有主应用。

## 开发入口

应用从启动参数域读取 `-monitorModules`、`-monitorShow`、`-monitorAppearance`、`-monitorLanguage`、`-monitorCompact`，仅用于可复现的性能测量与截图，不写入偏好，也不改变签名或权限边界。`scripts/measure.c` 是独立的开发工具。

## 待办

官方 `leaks` 尝试只能访问此签名进程的只读内存，无法凭此作完整堆泄漏结论；运行时核对见 [性能记录](PERFORMANCE.md)。设备端裸温度读数以已确认的公开、稳定、只读的 Sandbox 接口为前提，macOS 27.2 SDK 和 Apple 文档中未确认 M5 Pro 存在这样的芯片温度接口，交付版使用热状态通知。 [Apple Thermal State](https://developer.apple.com/documentation/foundation/processinfo/thermalstate-swift.property) · [Apple SMAppService](https://developer.apple.com/documentation/servicemanagement/smappservice) · [NSStatusItem](https://developer.apple.com/documentation/appkit/nsstatusitem)
