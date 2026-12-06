# MacMonitor 项目约定

- 应用由 AppKit、SwiftUI 和系统框架组成，使用 Swift 6、ARM64、App Sandbox 与 Hardened Runtime。新增系统接口须能在沙盒内运行。
- 将采样状态留在 `MacMonitor/Monitoring` 的项目串行队列。UI 状态留在 Main Actor。禁用模块即停止采样和监听，并丢弃其运行状态。
- 用户偏好存于本地 UserDefaults。保留现有设置键的兼容性。界面文案同步维护英文回退值和简体中文字符串表。
- 用 `scripts/build.sh` 和 `scripts/test.sh` 验证。性能数据只能来自正常签名的 Release。报告区分实际观察、自动化通过及 Pending。
- Lemon 仅作设计研究。来源与技术取舍记录于 `docs/DESIGN.md`。实现采用本仓库的独立 Swift 代码。
- `docs/` 维护现行文档，`docs/archive/` 记录历史版本。构建和测量产物保存在本地 `build.nosync/`。
