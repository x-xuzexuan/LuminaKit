# LuminaKit 签名与安装指南（M0 / M1 未签名 CI 产物）

GitHub Actions 云端编译产出的 `LuminaMotionDemo-unsigned.ipa`、`LuminaKit.dylib` 与 `LuminaKitResources.bundle` 均为 **未签名 `arm64` 产物**，不包含任何证书或私钥。请在个人设备侧自行使用你的 Apple ID 或个人证书签名安装。

---

## 1. M0 / M1 阶段：安装独立动画验证 App（`LuminaMotionDemo-unsigned.ipa`）

> 此阶段**完全不接触抖音 IPA**，仅安装独立验证 App 测试打包链路与真机动效手感。

### 方式 A：SideStore / AltStore（推荐个人自签，免费 Apple ID 7 天自动续签）
1. 从 GitHub Actions 对应构建页面的 **Artifacts** 下载 `LuminaKit-M0-ios-arm64.zip` 并解压，获得 `LuminaMotionDemo-unsigned.ipa`。
2. 将 `LuminaMotionDemo-unsigned.ipa` 传至 iPhone「文件」App（AirDrop / iCloud Drive / 局域网传输均可）。
3. 打开 **SideStore**（或 AltStore）→ 点击左上角 **`+`** → 选择 `LuminaMotionDemo-unsigned.ipa`。
4. 等待重签与安装完成；首次启动前在「设置 → 通用 → VPN 与设备管理」信任你的开发者证书，并确保已开启「开发者模式」。

### 方式 B：Feather / ESign / LCSign（使用个人开发证书或自备 P12 + Provisioning Profile）
1. 导入 `LuminaMotionDemo-unsigned.ipa`。
2. 保持 Bundle ID（`com.luminakit.motiondemo`，或改为与你描述文件匹配的自定义 ID），选择对应证书签名并安装。

### 方式 C：macOS + Xcode / `ios-deploy`（若有本地 Mac）
1. 在 `Demo/LuminaMotionDemo` 执行 `xcodegen generate` 并用 Xcode 打开 `LuminaMotionDemo.xcodeproj`。
2. 在 **Signing & Capabilities** 选择你的 Personal Team 并连接真机 `Cmd + R` 运行。

---

## 2. M2+ 阶段预告：`.dylib` 与 `.bundle` 注入说明（M1 确认前暂不执行）

> **注意**：M0 与 M1 仅验证 `.dylib` 和 `.bundle` 产物格式正确（`arm64` Mach-O、`@rpath/LuminaKit.dylib`、独立资源包），**在 M1 动画验收确认前请勿注入宿主 App**。

届时（M2 之后）标准自签注入结构为：
1. 将 `LuminaKit.dylib` 放入目标未加密 `.app/Frameworks/LuminaKit.dylib`（或 `.app/` 根目录，匹配 `install_name` `@rpath/LuminaKit.dylib`）；
2. 将 `LuminaKitResources.bundle` 放入目标 `.app/LuminaKitResources.bundle`；
3. 使用注入工具（如 `insert_dylib` / `optool` / Feather / ESign 内置注入）向主可执行文件添加 `LC_LOAD_DYLIB` 指向 `@rpath/LuminaKit.dylib`；
4. 使用你的签名工具对 `.app` 及其 `Frameworks/LuminaKit.dylib` 统一签名打包安装。

---

## 3. 产物自检清单（下载 CI 产物后可核对）
- `dist/sdk-probe-report.txt`：核对实际构建使用的 `xcodebuild -version`、`xcrun --sdk iphoneos --show-sdk-version` 及真实 SDK 头文件探测输出；
- `dist/LuminaMotionDemo-unsigned.ipa`：解压后包含 `Payload/LuminaMotionDemo.app/LuminaMotionDemo`（`arm64`）与内嵌 `LuminaKitResources.bundle`；
- `dist/LuminaKit.dylib`：`Mach-O 64-bit dynamically linked shared library arm64`，`install_name` 为 `@rpath/LuminaKit.dylib`；
- `dist/LuminaKitResources.bundle`：仅含 `Info.plist` 与原创资源，绝无音频文件或第三方素材。
