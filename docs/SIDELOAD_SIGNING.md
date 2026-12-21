# LuminaKit 签名与安装指南（M2 未签名 CI 产物）

GitHub Actions 云端编译产出的 `LuminaKit.dylib`、`LuminaKitResources.bundle` 与 `LuminaMotionDemo-unsigned.ipa` 均为 **未签名 `arm64` 产物**，不包含任何证书或私钥。请在个人设备侧使用你的 Apple ID 或个人证书签名安装。

---

## 1. M2 阶段：自签注入抖音 IPA（`LuminaKit.dylib` + `LuminaKitResources.bundle`）

> M2 包含：**安全 6-Scope 宿主路由（HostBridge）+ 液态玻璃悬浮底栏 + 5 页自定义相册壁纸 + 统一设置面板（含全局透明度与可上下滑动个人主页预览）+ 一键无重启回滚 + 宿主诊断报告**。
> 全程原创 Clean-Room、零音频、不修改抖音账号/支付/校验逻辑；若未识别到底栏会自动安全透传保留原底栏。

### 推荐方式：使用 ESign / Feather / 轻松签 / Sideloadly 注入并签名
1. 从 GitHub Actions 对应构建页面的 **Artifacts** 下载 `LuminaKit-M0-ios-arm64.zip`（或本地 `dist/LuminaKit-M0-ios-arm64/`），取出：
   - **`LuminaKit.dylib`**（核心动态库，`install_name` = `@rpath/LuminaKit.dylib`）
   - **`LuminaKitResources.bundle`**（原创资源包，零音频）
2. 准备你自己的未加密抖音 `.ipa`（仅限个人自用）。
3. 在签名工具的「注入动态库 / 添加资源」界面：
   - 添加动态库：`LuminaKit.dylib`（工具会自动放入 `Payload/*.app/Frameworks/LuminaKit.dylib` 并写入 `LC_LOAD_DYLIB` `@rpath/LuminaKit.dylib`）；
   - 添加资源目录：`LuminaKitResources.bundle` 到 `Payload/*.app/LuminaKitResources.bundle`。
4. 使用你的个人开发者证书（或自备 P12 + Provisioning Profile）对整包及 `Frameworks/LuminaKit.dylib` 统一签名并安装。
5. 打开抖音后：
   - 点击右下角悬浮的 **「功能」** 液态玻璃胶囊即可打开统一设置面板；
   - 可在设置内选择相册壁纸、调节 5 页开关、模糊/暗化、全局液态玻璃透明度（带 420pt 可上下滑动个人主页预览）；
   - **安全回滚**：若遇到任何界面适配问题，打开「功能」→ 关闭 **「启用 LuminaKit 总开关」** 即可零重启瞬间还原抖音原生底栏与背景；
   - **宿主排障**：在设置底部「宿主诊断与恢复默认」卡片点击 **「复制诊断报告」**（仅含公开 UIKit 类名与底栏适配状态，无任何个人隐私），即可用于精确微调下一版适配规则。

---

## 2. 独立沙箱体验：`LuminaMotionDemo-unsigned.ipa`

除了直接注入抖音，本次产物仍同步提供独立的 `LuminaMotionDemo-unsigned.ipa`（内置 M1 通知弹窗/按压/悬浮聊天窗验证 + M2 悬浮底栏与统一设置沙箱预览，且宿主生命周期 Hook 在 Demo 中自动隔离关闭），可直接通过 SideStore / AltStore / Feather 签名安装体验。

---

## 3. 产物自检清单（下载 CI 产物后可核对）
- `dist/sdk-probe-report.txt`：核对实际构建使用的 `xcodebuild -version`、`xcrun --sdk iphoneos --show-sdk-version` 及真实 SDK 头文件探测输出；
- `dist/LuminaKit.dylib`：`Mach-O 64-bit dynamically linked shared library arm64`，`install_name` 为 `@rpath/LuminaKit.dylib`；
- `dist/LuminaKitResources.bundle`：仅含 `Info.plist` 与原创资源，绝无音频文件或第三方素材；
- `dist/LuminaMotionDemo-unsigned.ipa`：解压后包含 `Payload/LuminaMotionDemo.app/LuminaMotionDemo`（`arm64`）与内嵌 `LuminaKitResources.bundle`。
