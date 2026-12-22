# M7 LocalRecallVault 设计说明（默认关闭 & 编译期可剥离）

## 1. 目标与边界
- **独立模块**：`Sources/LocalRecallVault/`（仅依赖 `LuminaCore`，无 UIKit、无网络、无音频 API、无私有 Apple API、无全局 swizzle）。
- **默认关闭**：`LuminaConfig.recallVaultEnabled` 默认为 `false`。
- **编译期彻底剥离**：`Package.swift` 中 `let enableRecallVault = false`（默认）。在此配置下：
  - `LuminaKit.dylib` **不链接 `LocalRecallVault`**；
  - `ENABLE_RECALL_VAULT` 宏未定义；
  - 设置页不渲染防撤回控件；
  - UI 层统一使用 `DisabledRecallBadgeProvider`。
- **保留可测试性**：`LocalRecallVault` target 始终参与 `LuminaCoreTests`，确保策略、清理、容量淘汰、保留期限和落盘契约持续受单元测试保护。

## 2. 隐私与安全约束
- 仅本地沙箱文件 `Application Support/LuminaKit/recall_vault.json`，设置 `isExcludedFromBackup = true`（不备份至 iCloud）。
- iOS 写入启用 `.completeFileProtectionUntilFirstUserAuthentication`。
- 严格纯文本长度上限（2,000 字符）与保留期限（默认 7 天，范围 `1...90` 天）、最大条数 FIFO 淘汰（默认 500 条，范围 `50...2000` 条）。
- 提供 `clearAll()` 一键清空内存与磁盘数据。

## 3. 宿主接入前置条件
遵循 clean-room 铁律，本里程碑**不盲目 swizzle 未知宿主 IM 消息类**。后续在真机收集到 `im=[...]` 诊断与聊天页验证结果后，再通过独立适配器将宿主消息快照/撤回事件显式传入：
1. `LKLocalRecallVault.shared.recordSnapshot(...)`
2. `LKLocalRecallVault.shared.markRecalled(messageID:at:)`
3. 气泡层只读消费 `RecallBadgeProviding.badgeInfo(forMessageID:)`
