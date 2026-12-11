# Codex 旧固件兼容测试交接 — 2026-12-09

## 目标

基于 `connect&talk` 当前源码，验证旧固件/旧硬件在新客户端中的兼容性，重点确认近期权限引导、Hook 状态展示和灵动岛改动没有破坏既有 BLE、语音、LCD 与后台 Agent 链路。

本轮不要求 Codex 继续扩展功能。先复现并记录真实结果，再决定是否修改协议代码。不要把 UI 状态变化直接解释为固件能力变化。

## 当前源码与验证基线

- 分支：`connect&talk`
- 主工程：`swift test`，**1,250 项通过，0 失败**
- `vibebar`：`swift test`，**8 项通过，0 失败**
- 当前打包目标：**0.2.4 (780)**。779 不包含本轮 LCD 与 Hook 入口自动升级，旧固件测试应以 780 源码/安装包为准。
- arm64 / x86_64 双架构，企业 Developer ID 签名；DMG 公证状态以最终交付记录为准。

## 本轮改动边界

### 权限与新手引导

- 固定为 **辅助功能 → 输入监控 → 听写**。原因：先开输入监控再开辅助功能会回到“待检测”。详见 `docs/installation.md`。
- 默认 1180×680 窗口下各步骤一屏展示。
- Siri 不参与原生语音就绪判断；就绪只检查麦克风、语音转写和听写。
- 听写提前点击只打开听写设置，不联动辅助功能。
- 已移除私有 `com.apple.private.hid.client.event-dispatch` 注入路径。不要恢复该路径；真实硬件 Consumer Voice 与软件模拟是不同链路。

### Hook 与 Agent Harness

- `LatestHookActivity` 只记录 Agent 类型、宿主与时间，不记录提示词、命令或对话内容。
- Codex 专用路由已实测可写入最新活动；DeepSeek Harness 专用入口也已实测。
- Cursor 展示为 **Grok Build**，配置文件与内部枚举仍保留 `cursor`。
- 新增 DeepSeek Harness、Orca、T3 Code、LobeHub 的展示、图标与窗口激活。
- DeepSeek 使用官方 `dsh-hooks-claude-code` 桥接；Orca/T3 Code/LobeHub 复用底层 Agent Hook，不重复写宿主配置。
- 启动时通过 `AgentManager.prepareHookEntry()` 更新旧 Hook 二进制。不要要求用户为获得新展示而重装全部 Harness。
- 各 Harness 的展示名、最新活动图标和窗口激活目标必须一致，不允许只改显示而不改激活目标。

### 灵动岛

- 主 App 与 Agent 的 BLE 连接、有效电量合并展示；无有效电量显示 `—`，不得伪造为 0%。
- 收起态展示最新 Hook Agent 图标；无 Hook 活动时显示默认“会话”窗口图标。
- 展开态第四项命名为“会话”，点击激活最近 Agent/宿主窗口；设备、语音、拨杆分别进入 Studio 对应编辑页。
- 展开态左侧 LCD 按当前硬件 Mode 与自定义图片同步，默认 Claude 比心 GIF。
- 拨杆图标：推上为左向手柄，拉下为右手柄，不再使用锁形图标。
- 点击区域仍需真机复验，不能只依据 SwiftUI 单元测试认定全部点击有效。

## 旧固件重点测试矩阵

请逐项记录：硬件型号、固件标识、客户端 build、BLE 所有者（Studio/Agent）、操作步骤、实际结果、日志与截图。

### A. 连接与状态

1. 主 App 直连旧固件：连接、断开、重连，确认设备名、电量、Mode 与拨杆状态。
2. Agent 占用 BLE：主 App 不直接连接时，灵动岛仍显示已连接；有效 Agent 电量正确显示。
3. 主 App 尚无完整状态读回时不得显示 0% 冒充真实电量。
4. 主 App ↔ Agent 所有权切换后，连接状态和编辑页不出现假断开。

### B. 语音与固件路由

1. 出厂 Consumer Voice：硬件直接触发 macOS 听写，不能误报“未配置语音软件”。
2. macOS 原生转写 / AhaType：短按、长按、结束写入，确认识别与粘贴链路。
3. Typeless / Fn/Globe 路由：保持原有 F19 与旧版 F18 兼容，不能重新触发被占用的 Fn 输入法。
4. 各 Mode 切换后，语音路由不能沿用上一 Mode 的动作。

### C. LCD 与灯效

1. 默认 Mode 显示 Claude 比心 GIF；其他出厂 Mode 使用各自素材。
2. 用户为某 Mode 设置自定义图片后，虚拟键盘与灵动岛同步更新，不能显示上一 Mode 图片。
3. 读取旧固件已有素材与默认素材，确认没有因展示功能被覆盖。
4. SINGLE / MULTI 任务灯效、Siri/听写权限变化和最新 Hook 图标不得互相冒充；图标是来源提示，不是新的固件写命令。

### D. Hook 与窗口激活

1. 分别触发 Codex、Kimi、Claude、Grok Build（Cursor）事件，核对最新图标和窗口目标。
2. DeepSeek Harness 通过官方桥接触发 PostToolUse，确认显示 DeepSeek 图标。
3. Orca、T3 Code、LobeHub 内运行底层 Agent，确认显示宿主图标并切到宿主窗口。
4. 无 Hook 活动时显示默认会话图标；第一次活动后切换到实际 Harness。
5. 启动升级 Hook 入口后，不需要重装配置即可记录后续活动。

### E. 展开态点击

1. 设备：打开 Studio 设备信息。
2. 语音：进入语音键编辑页。
3. 拨杆：进入拨杆编辑页。
4. 会话：激活最新 Agent/宿主窗口；无活动时回退 Studio 主窗口。
5. 多次切换屏幕、主窗口最小化/关闭后，再验证窗口恢复和按钮点击。

## 不得破坏的约束

- 不将 UI 读数变化当作旧固件授权或能力证明。
- 不修改 DataFlash、外置 Flash、既有素材或出厂路由来“修复”展示问题。
- 不恢复 Fn 注入或 Apple 私有 HID dispatch 权限。
- 不把 0% 当作未知电量，不把 Agent 未连接当作 Studio 未连接。
- 不把 Hook 图标变化当成固件写命令或写回证明。
- 不覆盖用户现有 Hook 配置、profile patch、语音路由或 LCD 自定义素材。
- 不将测试生成活动记录、测试图片、临时权限状态留给用户。

## 建议执行顺序

```bash
cd ahakeyconfig-mac
swift test

cd ../vibebar
swift test

cd ../ahakeyconfig-mac
zsh scripts/build.sh
zsh scripts/package_dmg.sh --reuse-built-app
```

先完成 A/B/C 的只读与连接验证，再做 D/E 的真实事件与点击验证。若发现旧固件特定失败，先记录固件标识和最小复现，不要大范围改协议。

## 交付给 Codex 的结果格式

- 通过项：硬件、固件、build、操作与证据。
- 失败项：最小复现、期望/实际、首次出现 build、日志路径。
- 未验证项：明确说明缺少的硬件、权限或环境，禁止把未测写成通过。
- 清理项：临时 Hook 活动、测试素材、权限改动、测试窗口和模拟设备状态均已恢复。
