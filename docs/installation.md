# Installation

本仓库是源码仓库，不直接提供安装包。

## 获取安装包

- Windows 与 macOS 安装包统一通过 GitHub Releases 分发。
- 仓库内不提交 `exe`、`msi`、`dmg` 等发布二进制。

## 当前源码构建入口

### Windows — Java 客户端

- 目录：`ahakeyconfig-win-java/`
- 技术栈：Java · JavaFX（Maven），入口 `com.example.ahakey.Main`
- 构建：`mvn -q package`
- 打包入口（PowerShell）：`build-exe.ps1` / `build-installer.ps1`

### Windows — Python 客户端（Capswriter 基线）

- 目录：`ahakeyconfig-win-python/`
- 开发启动：
  - `pip install -r requirements.txt`
  - `python main.py`
- 打包入口（PyInstaller）：`KeyboardConfig.spec` / `KeyboardConfig_onedir.spec` / `KeyboardConfig-onefile.spec`
- IDE hook 安装相关在 `hook/`（`hook_install*.spec`）

### Linux — Java 客户端

- 目录：`ahakeyconfig-ubuntu-java/`
- 技术栈：Java · JavaFX（Maven），入口 `com.example.ahakey.Main`
- 构建：`mvn -q package`

### BLE ↔ TCP 桥接

- 目录：`BLE_tcp_bridge/`
- 技术栈：C#（.NET），供非原生客户端通过本地 TCP 与设备交互

### macOS client

- 目录：`ahakeyconfig-mac/`
- 当前可判断的环境要求：
  - macOS 12.0+
  - Xcode 15+ 或等效 Swift toolchain
  - Swift 5.9+
  - Apple Silicon（arm64）
- 当前开发 / 构建入口：
  - 从仓库根目录：`swift build -c release --arch arm64 --product AhaKeyConfig`
  - 或进入 macOS 工程目录：`cd ahakeyconfig-mac && swift build -c release --arch arm64 --product AhaKeyConfig`
  - 完整 `.app` bundle：`cd ahakeyconfig-mac && zsh scripts/build.sh`
- 当前正式打包入口：
  - `cd ahakeyconfig-mac && zsh scripts/package_dmg.sh`
  - `cd ahakeyconfig-mac && zsh scripts/pack-release.sh`
- 说明：
  - `.dmg` 等产物不进入仓库
  - `AhaKeyKeyboardCanvasView` 等模拟键盘/建模 UI 位于 `ahakeyconfig-mac/Sources/Views/AhaKeyStudioView.swift`
  - 根目录 `Package.swift` 已指向同一套 macOS 源码，避免从仓库根目录构建时遗漏 Studio UI

### macOS 新手引导权限顺序

新手引导固定为 **辅助功能 → 输入监控 → 听写**：

1. **辅助功能优先**：听写设置页的自动滚动定位依赖辅助功能。若先开输入监控、再开辅助功能，输入监控会重新变为“待检测”，导致用户重复确认，因此不能按该顺序引导。
2. **输入监控其次**：在辅助功能已就绪后完成输入监控授权与状态确认，避免前一步造成的状态回退。
3. **听写最后**：此时可以使用辅助功能自动滚动到系统设置的听写区域。用户提前点击听写时也只打开听写设置面板，不联动引导辅助功能。

左右两侧权限列表及引导文案必须保持相同顺序。对应实现位于 `ahakeyconfig-mac/Sources/Views/UnifiedAhaKeyOnboardingView.swift` 与 `ahakeyconfig-mac/Sources/Views/PermissionSetupGuide.swift`。

## 当前未随仓库导入的内容

- `Capswriter` 的预编译 DLL
- 安装器装配目录
- 发布后的 `exe` / `msi`
- 云端后端服务
- 发布后的 `.app` / `.dmg`
- 本地签名证书、私钥、描述文件和其他敏感材料

## Windows 打包脚本

- Windows 安装包脚本在 `ahakeyconfig-win-java/`：`build-exe.ps1`、`build-exe.bat`、`build-installer.ps1`。
- 构建产物不入库，正式安装包统一通过 GitHub Releases 分发。
