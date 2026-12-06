# Windows Stabilization Plan — Java client

> 唯一权威事实源：`desktop/docs/windows-stabilization-plan.md`。适用范围是
> `desktop/ahakeyconfig-win-java` 及其 Windows 发布脚本；固件仓库只读，不在本轮修改。
>
> 最后更新：2026-11-03。状态必须区分代码完成、自动测试完成、软件手工验证和真机验证。
>
> 解释顺序：第 0～6 节记录当前工程事实和仍需修复的边界；第 7 节之后是按时间追加的
> 交付与决策历史。历史章节保留用于追溯，但如果与第 0～6 节或更晚的明确 supersedes
> 记录冲突，不得把历史描述当作当前已实现事实。

## 0. 当前基线与解释边界（2026-09-18）

当前 Windows 工作树为 `desktop`，检出分支 `voice-k1-local-input-restore`。本轮 AhaType
修复代码已提交为 `10171efaffe02863939cdff17873a7ac3dc78659`；本文档随后作为独立文档
提交，最终树的 HEAD 仍以 Git history 为准。GitHub 默认分支仍是 `main`，其 HEAD
`931ebefd4b6fec4ee6578dfd7ebc0fcc93951c73`、应用版本 `1.0.0`，与 Windows 开发线明显
分叉；Windows 稳定化、验收和修复不得误用 `main` 作为比较基线。当前 Windows 应用版本为
`1.5.4`。

受 Git 管理的生产源码、资源、测试和脚本的修改均通过独立提交保留历史；工作树中的未跟踪
review、patch、report 和 artifacts 是审计/交付材料，不等于生产代码差异，本轮仍不纳入
提交。既有 `4225f13` 烧录/BLE 稳定性提交和 `6a04439` AhaType 恢复提交均未 squash。

当前跨端版本合同为：bundled firmware `1.4.8`、最低 GIF `1.4.3`、稳定化最低版本
`1.4.7`、桌面 raw F18 最低版本 `1.4.8`、protocol `3.2`、model `1`、capability mask
`0x000007FF`。应用运行时、发布脚本和文件名必须统一使用
`AhaKey-X1-firmware-1.4.8-ch582.hex`；不得回退到 1.4.3/1.4.7，也不得通过重命名旧 HEX
伪造 1.4.8。产品运行时不引入 SHA-256 门禁；WCHISP runtime metadata 中已有的内部发布
完整性哈希可以保留，但不能成为设备功能或普通用户运行时依赖。

本轮开始前已确认的软件缺口及本轮收口结果如下；当前代码/测试状态以第 6 节为准：

1. 生产维护页使用同一个 `PreparedFlashSession` 完成“准备—ISP 检测—显式点击—烧录”：
   `prepareFlash()` 在进入 ISP 前异步完成一次 HEX/runtime/CONFIG 准备，不启动 WCHISP、
   不申请 UAC、也不依赖设备；第 3 步用同一会话做一次快速 ISP 检测并置为 `ARMED`，
   第 4 步只调用 `startPrepared()` / `flashPrepared()`，不重新走 `start(request)`、
   preflight、runtime/config、HEX 或设备检测。
2. WCHISP 启动在显式烧录点击时按 Studio 权限一次选择 `DIRECT_WORKER` 或
   `RUNAS_WORKER`；管理员直接启动，非管理员通过 RunAs 弹出一次 UAC，不采用 direct-first
   或 740 后重试。完整终态 `Finished + Code=0 + Message=Succeed`（包括进程 exit code
   100）仍是正确且必须保留的业务成功判定。
3. `FirmwarePostVerifier`、transport session/receiver freshness 与 `0x9F` 回读能力继续保留，
   但不再由 WCHISP 烧录成功路径自动调用，也不再阻塞或推翻已经确认的烧录成功；用户在
   烧录完成后自行退出 ISP、正常重连并检查设备版本。
4. BLE bridge reader 的意外 EOF/IOException 已进入既有恢复调度器的内部 transport-loss
   路径，不再冒充用户 `disconnect()`；旧 reader 事件会被 receiver/thread 身份门禁丢弃。
5. USB HID 已改为“打开句柄后先查询同一 session 的设备状态，只有有界 ready 证明成功后
   才更新 connected/UI”，失败会关闭未就绪 session 并保留 BLE fallback。
6. `FirmwarePostVerifier` 相关 fixture 已同步当前 1.4.8 / protocol 3.2 / model 1 /
   capabilities 0x7FF 合同，并补充跨 session、顺序和烧录完成时间边界测试。
7. AhaType Java 客户端已完成最小收口：手机号始终 trim/保存，记住密码只控制密码；登录
   的 user/quota/token_valid_until 原子持久化、process quota 增量同步、UTF-8 Content-Type
   和配置失败状态反馈均已覆盖，最终链路仍是
   `SpeechService -> VoiceInputManager -> AhaType worker -> KeyboardInjector`。
8. 正式发布只使用当前 `mvn clean package` 生成的完整 Maven JAR；旧安装基线仅提供 runtime、
   模型、图标、WCHISP 和其他非 Java 资产。preview overlay 保留为历史排查脚本，不是发布路径。
9. WCHISP 进入真实 `FLASHING` 后不可取消；UI、状态机和操作所有权均等待厂商进程退出，超时
   不会提前释放 single-flight。
10. 真实 WCHISP 3.9 运行证据确认命令行下载接口的 `-c` 权威输入是 UTF-8 文本
    `flash-config.ini`。prepared 与兼容单次入口均使用
    `WchIspConfig.forCh582(normalizedHex)` 生成该文件；66841 字节二进制
    `CONFIG_CH57X59X.WCH` 只属于 runtime/GUI 配置，不能替代 CLI `-c` 输入。该修正不改变
    RunAs、ISP 检测、prepared session 或严格终态语义。烧录完成边界以第 40 节为准。

上述修改必须复用既有事务门禁、session/generation、recovery 和状态事实源，避免增加平行
状态机。已经正确的 ApprovalService `fresh + connected + AUTO`、WRITING/WAITING
freshness、immutable USB Session、GifUploadRules 时间轴采样、OLED transaction gate、
多任务协议/灯珠映射、Voice worker queue、ApplicationLifecycle、StudioStore 原子写、
WCHISP 严格终态解析均不得借机重构。

Firmware 当前只读工作树为 `C:\aha\ahakey-windows\voice-f18-raw-hid`，分支
`fix/1.4.8-shutdown-led`，HEAD 为
`cf4b7d20d2d68014161375a6dd9a9d5aa83a06d8`。当前 1.4.8 provenance 的真实字段为
`firmwareVersion=1.4.8`、`deviceModel=AhaKey-X1`、`protocolVersion=3.2`、
`capabilityMask=0x7FF`、`sourceCommit=cf4b7d20d2d68014161375a6dd9a9d5aa83a06d8`，
且 `sourceTreeClean=true`。对应 HEX
`artifacts/AhaKey-X1-firmware-1.4.8-ch582.hex` 和同名 provenance JSON 均存在，但
两者均未被 Git track；固件工作树还存在未跟踪的构建/审计材料。因此源码 HEAD 与
provenance `sourceCommit` 一致，只证明 provenance 记录与该源码快照一致，不等于 HEX/
provenance 已提交、正式发布或已完成真机验证。Windows 软件修复任务不得修改固件源码、
HEX 或 provenance。

## 1. 生产路径与安全不变式

2026-09-19 installer correction: rebuilding local MSI/EXE version 1.5.3 reused
the installed ProductCode and Windows Installer returned 1638 before showing UI.
`build-local-windows.ps1 -PackageVersion 1.5.4` separates package/app-display
version from the source JAR version. A read-only MSI upgrade check verifies the
version increase, changed ProductCode and stable upgrade family. The new EXE
successfully upgraded the installed 1.5.3 to 1.5.4 with exit 0; user draft and
language preference hashes remained unchanged and installed JAR/bridge hashes
matched the tested inputs. No firmware or Java behavior changes in this correction.

2026-09-19 Windows editor follow-up: [shortcut/save regression report](windows-shortcut-save-fix.md).
Shortcut drafts now permit empty/modifier-only editing states without restoring
Win+H. Executable shortcuts and save validation remain strict. K1-only edits save
locally; device configuration capability probes now run inside the background
save transaction. Firmware requirements and physical-status freshness are unchanged.
BLE UI is opaque and the Studio toolbar wraps secondary groups without horizontal
scrolling. Combined validation: 314 Java tests, JavaFX editor/save smoke test,
MSBuild Release, both bridge regressions and EXE packaging passed. Physical shortcut
execution on legacy firmware is not claimed; no firmware was flashed.

生产客户端是 `ahakeyconfig-win-java`：

```text
StudioController -> BleManager -> USB HID / BLE TCP bridge -> AhaKeyProtocol -> device
Claude/Cursor/Codex/Kimi hook -> HookDispatchServer -> ApprovalService -> BleManager
```

审批唯一自动允许条件是 `fresh && connected && AUTO`。缓存 AUTO、旧帧、查询前已
进入接收路径的帧、查询超时/中断、断开、恢复中、协议异常和未知拨杆状态全部
fail closed。`DEVICE_INFO_RESP` 和 `BLE_STATUS_RESP` 只能更新连接/UI 诊断，不能
配对物理审批查询。

普通轮询、Hook 审批和 Kimi 9000 兼容桥共享 `BleManager` 的公平物理事务协调器；
审批在轮询之后发送自己的查询，不能复用轮询结果。Java Kimi bridge 只在 USB 且
没有 BLE TCP bridge 占用 9000 时启动。

## 2. 固件/协议合同

`src/main/resources/firmware-capabilities.properties` 是 Java 与发布脚本共享的
合同事实源：bundled firmware `1.4.8`、最低 GIF `1.4.3`、稳定化最低 `1.4.7`、
protocol `3.2`、model `AhaKey-X1 (1)`、capability mask `0x7FF`、最大绝对固件地址
`0x0006FFFF`。

协议命令已明确拆分：

- `0x9D`：有界持久化配置查询，request 为 `[9D resource index offset]`，响应含
  `resource/index/total/offset/count/data`，单块最多 8 字节。资源长度与设备合同
  严格匹配（resource 0: 16×100，resource 1: 4×9，resource 2: 1×2）。
- `0x9F`：设备信息/能力查询；Java 能力校验只接受固定 `0x9F` 响应，不再把 `0x9D`
  当作 capability query。

交叉端 golden fixture 位于
`src/test/resources/protocol-fixtures/ahakey-protocol-3.2.json`，覆盖两条请求、
嵌入 `CC DD` 数据、最大块和末块响应。

`0x9D` 的解析器和 fixture 已就绪，但当前生产 UI 尚没有配置资源逐块读回的调用者；
它不被用来替代普通状态查询或审批配对。后续若接入配置恢复，必须复用同一事务门禁和
session 规则。

正式固件输入还必须有真实 Intel HEX 和同名 provenance JSON。Windows 校验器要求
canonical `capabilityMask="0x7FF"`、`builtAtUtc=yyyy-MM-ddTHH:mm:ssZ`（不接受小数秒）、
版本/model/protocol/sourceCommit/buildCommand 字段；不计算或要求 SHA-256。HEX 校验
包括记录校验和、EOF 后无数据、type 02/type 04 扩展地址、type 03/type 05 起始地址、
绝对范围和重叠数据拒绝。
当前软件合同要求 firmware 1.4.8 的真实 HEX 和同名 provenance。执行时读取到的固件
源码 HEAD 为 `cf4b7d20d2d68014161375a6dd9a9d5aa83a06d8`，provenance `sourceCommit` 与
之相同；但 HEX 和 provenance 文件仍未被 Git track。因此自动验证可以确认版本、协议、
capabilityMask、HEX/provenance 字段和源码提交引用的内部一致性，不能据此声明已提交发布
资产、正式发布或真机通过。WCHISP、真机和正式发布验证仍为 pending。

## 3. 物理接收与 freshness

BLE TCP 在 `BleManager.handlePacket`/receiver callback 进入生产接收路径的第一步捕获
`System.nanoTime()`；USB HID 在 `ReadFile` 成功返回后、帧提取/协议校验/日志/锁之前
捕获到达时间。该值显式传入 `onBleNotify` 和
`PhysicalStatusFreshness.recordPhysicalStatus`，freshness 层不重新生成接收时间。

`PhysicalStatusFreshness` 状态为 `IDLE -> WRITING -> WAITING -> COMPLETED`。成功的
USB `WriteFile` 或 BLE write+flush 返回后才提交 `writeCompletedAtNanos`；写入前或写入
进行中到达的候选帧不会缓存，写失败直接丢弃。只有当前 query/session/receiver 一致、
connected 为真、有效 `CMD_QUERY_STATUS` 物理状态帧且
`receivedAtNanos > writeCompletedAtNanos` 才能完成查询；相等也拒绝。

协议没有 request-id。超时进入 `TIMED_OUT_UNRESOLVED` 后不能在同一 session 发送新查询
或复用晚帧。`BleManager` 以 single-flight、2 秒退避的后台恢复器使旧 receiver/session
失效，清空审批/状态时间/模式 pending，待同一公平事务门禁允许后关闭并重建 USB/BLE
会话；旧 reader、callback、响应和断开通知不能进入新 session。恢复中所有审批均为
non-fresh；手动断开和 shutdown 不触发恢复，所有等待有界。

USB 每次 open 创建不可变 generation session。reader 只捕获自己的句柄、consumer、
disconnect callback 和 stop 状态；close 先摘除 active session，再锁外调用
`CancelIoEx`/关闭捕获句柄并有界等待，旧 reader finally 只能关闭自己的句柄。`FrameExtractor`
按报告累积，支持 split/padded/multiple reports；`0x9D` 依 count 定长，因此 payload
中的 `CC DD` 不会被误当 trailer。

## 4. 模式、灯效和 OLED/GIF

`WorkModeSynchronizer` 将离线 UI 选择与真实设备事务分开。只有命令发送成功才建立
pending 确认窗口；发送失败、断开、session 切换立即取消 pending，重连后的设备模式
是权威值。状态恢复调用 `invalidateSession()`。

灯效/亮度/AI 配置底层 API 抛出失败；`LightOperationCoordinator` 在后台线程按命名
步骤执行，首个失败立即停止，并只向 JavaFX 队列发布一次带步骤和原因的最终状态。
只有全部步骤成功才显示“已发送”。`TaskActivityService` 的任务灯效写入失败继续
通过 UI error callback 上报。

GIF 规则唯一来源为 `GifUploadRules`：源帧数小于等于分区上限时保留
`[0,1,...,n-1]` 原序列，只计算统一 interval；只有尺寸/文件/帧数超限才标记
`optimized=true` 并请求确认。超限才按源时间轴降采样，索引严格递增、总时长误差受
设备 interval 舍入限制。窗口打开时 selected file 为空、dirty 为 false，批量写入只
处理 dirty 项；选择器记忆最近 GIF；保存后回读 start/frameCount/frameInterval。旧
FPS 控件已隐藏且不再读取/写入，legacy `oledFps` 仅以 JsonIgnore 接收旧配置。

屏幕动画设置入口位于灯光/AI 状态区域，打开时定位当前 Mode。`uploadStaticImage` 的
语义是“持久化单帧 Flash 写入并回读”，不是预览；内置动画恢复是独立显式操作。

## 5. Hook、生命周期、更新和固件发布

Hook 安装/卸载只操作 AhaKey-owned 脚本块，保留第三方配置；审批对话框 single-active，
超时/中断关闭对话框并返回 deny。退出、托盘、语言重启、更新重启共用 shutdown 服务，
只终止当前实例拥有的 BLE bridge。JavaFX 回调不等待硬件 I/O。

稳定版 manifest 要求 HTTPS、绝对 URL、无 userinfo、固定 `ahakey.com` host；资产仍需
HTTPS。EXE 下载先做 MZ 校验，再由 `WindowsUpdateInstaller` 的可测试 verifier 调用
PowerShell `Get-AuthenticodeSignature`，必须是 Valid 且 signer subject 满足配置的
`ahakey.update.expectedPublisher`；缺少 publisher policy 时 fail closed，不依赖 SHA。
当前 publisher policy 只从 JVM system property 注入，正式 jpackage/release 尚未固定该
配置；签名主体仍是 contains/substring 判定而非 canonical exact identity，因此 WIN-025
只能记为部分满足。

`build-installer.ps1 -PrepareOnly` 允许缺少 `-FirmwareHex`，但输出
`RELEASE_INPUT_VALIDATION=PREPARED_WITHOUT_FIRMWARE`，不能生成发布安装包。正式入口先验证
当前完整 Maven JAR，再将同一 JAR 复制到 release staging 和 jpackage input；artifact gate
覆盖 AhaType、CloudAccountDialog、VoiceInputManager 及既有生产类。旧
`preview-part3-release-overlay.ps1` 明确标记为 legacy/non-release/unsupported，不得作为
当前构建成功条件；`build-exe.ps1/.bat` 只显示 legacy 提示并指向正式入口。

Windows 安装器继续使用稳定 UpgradeCode `8842DBEF-62F7-49AC-AF0F-9447198265F3`，WiX
同时受控检测并移除旧 1.0.0 UpgradeCode `03E5A934-FFCA-3815-B455-7D49BF1CA1DC`；安装
目录仍为安全的 `AhaKeyStudio` 子目录，用户配置目录不属于卸载清理范围。

## 6. 当前状态登记

| 范围 | 代码状态 | 自动测试状态 | 软件手工/真机状态 |
|---|---|---|---|
| WIN-001/WIN-003 freshness、session 恢复 | **代码完成**：普通等待与 post-flash 绑定 transport session/receiver、状态序列和到达时间；BLE 意外断开复用既有恢复；USB ready 由同一 session 的有界状态查询证明 | `FirmwarePostVerifierTest`、BLE manager 回归、USB session 回归及完整 Maven 回归通过 | 仍需 USB/BLE/烧录和 post-verify 真机验证 |
| WIN-004 模式同步 | 代码完成 | 已覆盖离线选择、发送失败、快切、延迟和 session 失效 | 真机待验证 |
| WIN-007 自动 GIF 优化 | 代码完成 | GifUploadRules 规则与降采样测试通过 | GIF 真机待验证 |
| WIN-008 最近 GIF 记忆 | 代码完成 | 持久化/选择器测试通过 | UI 手工待验证 |
| WIN-009 GIF 规则唯一来源 | 代码完成 | 规则边界测试通过 | GIF 真机待验证 |
| WIN-010 源时间轴/总时长 | 代码完成 | interval 与降采样测试通过 | GIF 真机待验证 |
| WIN-011 dirty 批量写入 | 代码完成 | dirty/revision 测试通过 | OLED 真机待验证 |
| WIN-012 有界等待与取消 | 代码完成 | 超时恢复测试通过 | Windows UI 手工待验证 |
| WIN-013 保存后回读 | 代码完成 | 回读边界测试通过 | OLED 真机待验证 |
| WIN-014 默认 GIF | 代码完成；视觉素材和尺寸仍需产品确认 | 资源/规则自动测试通过 | 默认动画视觉/设备验收待验证 |
| WIN-015 OLED | 代码完成 | OLED 上传、回读、失败路径测试通过 | OLED 真机待验证 |
| WIN-016 Task UI/灯效状态 | 代码完成 | 成功/失败状态协调测试通过 | Windows UI、灯效真机待验证 |
| WIN-017~020 语音 | 代码完成 | Hook/pressed-state/tensor 释放测试已有 | 键盘/麦克风/模型实机待验证 |
| WIN-021~024 生命周期/持久化/Hook | 代码完成 | 原子保存、实例唤醒、bridge owner 测试已有 | Windows 安装/托盘/已安装 Hook 手工待验证 |
| WIN-025 updater | **部分满足**：HTTPS manifest/asset、MZ、Authenticode Valid 和 publisher policy fail-closed 已实现；仍缺正式配置注入、canonical signer identity 和完整签名流水线 | manifest、下载和签名替身测试通过 | 正式签名/jpackage/release 基线待验证 |
| WIN-026 firmware flasher | **代码完成**：生产 UI 复用同一 prepared session；准备、单次 ISP 检测和显式点击分阶段，点击只走 `startPrepared()` / `flashPrepared()`；WCHISP 按 Studio 权限一次选择 direct 或 RunAs；CLI `-c` 使用 UTF-8 文本 `flash-config.ini`；只有完整 `Finished + Code=0 + Message=Succeed` 才在 owned process 退出后直接结束为 `SUCCESS`，不自动等待重连或 `0x9F` 回读 | prepared session/adapter/service、文本 INI 内容/编码、permission、严格终态、无自动 post-verify、provenance、PS5/PS7、HEX 测试及完整 Maven 回归通过 | 修复后的真实 WCHISP 重新烧录、普通用户/UAC、真实 HEX 烧录，以及用户自行重连和版本检查待验证 |
| WIN-026 cancellation boundary | **代码完成**：WCHISP 进入 `FLASHING` 后取消被拒绝且 UI 明确不可取消；超时/终止后的 owned process 退出确认后才释放操作所有权 | `FirmwareUpdateServiceTest`、WCHISP runner/adapter 定向回归通过 | 真实厂商进程、UAC、损坏风险和真机待验证 |
| WIN-027 灯效运行时写入错误 | 代码完成 | 亮度/灯效失败不覆盖成功状态的测试通过 | 灯效硬件故障注入待验证 |
| WIN-028 普通请求/save/GIF 事务、session/dirty 隔离 | **代码完成**：普通写入与 session/dirty 安全边界保持；USB ready、close/reopen 和跨 transport 失效路径复用既有门禁；0x9D 配置读回仍无生产调用者 | USB close/reopen、事务门禁、跨 session 及完整 Maven 回归通过 | USB↔BLE 压力、Flash 真机待验证 |
| WIN-029 Intel HEX/固件合同 | **部分满足**：软件端 1.4.8 文件名、版本和 HEX 校验已统一；当前固件 HEAD 与 provenance `sourceCommit` 均为 `cf4b7d20`，但 HEX/provenance 均未被 Git track | 软件端 provenance/HEX/边界测试通过 | 提交发布资产、WCHISP、签名资产和真机待验证 |
| WIN-030 legacy cleanup | **部分满足**：生产路径已明确，仍保留 HookClient、SocketServer、KimiConfigLeverSync 和 AgentManager.installHooks 占位/兼容入口，尚未完成最终删除或兼容边界收口 | 相关单测已有 | 生态兼容性与旧脚本手工确认待验证 |
| AhaType account/quota | **代码完成**：凭据、user/quota/token_valid_until、UTF-8 请求头、配置失败反馈、原文回退、processIfEnabled 和账号刷新迟到响应 token 归属校验已收口；不记录 token、密码或完整语音文本 | AhaType/账号/Studio 状态定向测试及完整 Maven 回归通过；覆盖退出、换账号、部分额度和单次交付 | 真实账号、API、麦克风和最终键盘注入待验证 |
| Windows release JAR/installer | **代码完成**：完整 Maven JAR 是唯一 Java 生产来源；artifact gate 覆盖 AhaType 类；overlay 仅 legacy；WiX 保留当前 UpgradeCode 并检测旧 1.0.0 线 | 发布配置、JAR 缺类门禁、PowerShell 语法检查通过；内部安装包/VM 尚未完成 | 干净 VM 升级、用户数据保留、签名和卸载待验证 |

“代码完成”不等于“真机完成”。当前不要求也不执行 `OVERLAY_VALIDATION=OK`；overlay
仅作为历史排查材料。正式发布以完整 Maven JAR、release artifact gate 和安装器结构
检查为准。

## 6.1 当前待办（不在本轮交付中冒险扩大范围）

1. 当前生产 WCHISP 入口已按第 0 节边界复用 prepared session；权限选择、FLASHING 取消
   边界、owned-process 等待、post-flash session 绑定、BLE reader 恢复和 USB ready 验证
   均复用既有门禁与 recovery，不增加驻留 worker 或平行状态机。
2. 本轮运行了 WCHISP/prepared-session 定向测试、`mvn clean test`、`mvn clean package`、
   PowerShell 5.1/7 全部嵌入式脚本语法检查、`Test-WindowsReleaseConfiguration.ps1`
   和 `git diff --check`；自动测试不能替代普通用户 UAC、USB/BLE、post-verify 和真实
   烧录验证。
3. AhaType 的真实账号网络、配置目录权限、麦克风/键盘端到端，以及完整 Maven JAR
   进入签名安装包后的启动验证仍需 Windows 环境执行；本地 mock/自动测试不等于真机通过。
4. 当前固件只读仓库为 `voice-f18-raw-hid` 的 `fix/1.4.8-shutdown-led` 分支，
   HEAD/sourceCommit 为 `cf4b7d20`；1.4.8 HEX 与 provenance 存在但均未 track，不能把
   源码/provenance 一致写成真机或正式发布完成。
5. WIN-025：把 expected publisher 绑定到正式 release/jpackage 配置，并将 signer
   subject 升级为 canonical exact identity；补齐完整签名流水线。
6. BLE bridge 生命周期的精确路径 owner 已在本轮收口；仍需 Windows 手工验证启动、置前、
   Studio 退出和手动断开不重连边界。
7. 固件 EEPROM journal 的连续保存风险属于固件端跨项目待办，本轮不修改固件。
8. GIF 优化原因 UI 仍可能泛化显示尺寸/分辨率/帧数，而不是实际触发项；需补 P1 UX
   细化。默认 GIF 的视觉和体积也需产品验收。
9. 若任务文本要求离线持久化，需另行确认当前实现是内存态还是持久化态，避免误报。

## 7. 本轮交付登记（2026-09-04）

本轮基于只读 Firmware `firmware-stable-rebase-79` 稳定基线（runtime commit
`79ecabad3c8fd013aba7a6e12a13b5836fbc8924`，文档 commit
`26c03afe9dd2cbfe95fbcac9f6f1b79458dfbd20`）收口 Windows 代码。固件仓库未修改。
交叉审计结论保留为：`79 = confirmed GOOD`、`a103 = confirmed first BAD`、
`4d465af = historical BAD stabilization line / HV-003 evidence`；后两者不是本轮
生产固件输入，也不应被 cherry-pick 到软件工作区。

* HV-005 GATT discovery race 已在 `5801b0d` 固化修复：发现线程同步分类并形成最终
  snapshot，UI `BeginInvoke` 只负责显示；此前真机诊断曾观察到 0x7340/7341/7343/7344
  均由 Windows 返回，当前状态仍标为“Fixed in Code / Pending Hardware Regression”。
* BLE bridge 生命周期已在 `b478ebd` 收口：稳定窗口标题、single-instance/adopt、
  精确 executable-path owner；Studio 退出不再按进程名全局终止。Windows 手工验证待执行。
* HV-002 WCHISP 已在 `a05914b` 使用仓库内固定哈希的 3.6.1 五槽脱敏 baseline，按已知
  layout 只 patch CH582 槽；发布阶段拒绝 `.excluded` 和开发者绝对路径。代码/自动测试完成，
  WCHISP ISP 检测和真实烧录待真机验证。
* 首页 OLED 入口已在 `d9bea69` 改为“配置屏幕动画”，只导航到现有设置对话框，不再从首页
  直接上传。
* 当前资源预览已在 `e8af234` 增加受控 managed cache 与 profile×state 元数据；只有设备
  上传回调成功后才复制并保存 metadata，重启从 `StudioStore` 恢复，预览不读取设备 GIF 数据。
  自动测试完成，GIF/OLED 真机和 UI 手工验证待执行。

本轮新增 11 个定向测试（BLE driver locator 3、BLE readiness 2、WCHISP runtime/error mapping/log retention 6）；完整 Maven
结果以下一节以实际命令输出为准。当前工作区外层 `C:\aha\ahakey-windows\windows-stabilization-plan.md`
不存在，无法伪造同步；本文件仍是 `desktop` 工程唯一可用事实源。

提交边界：`5801b0d` HV-005 discovery、`b478ebd` BLE bridge 生命周期、`a05914b`
HV-002 WCHISP、`d9bea69` 首页导航、`e8af234` 当前资源预览、`29f5bd4` 文档，另有
`2900806` 发布清单 fixture 和 `91c264a` WCHISP 隐私哈希门禁测试。

## 8. 验证记录维护

每次交付追加实际命令和精确结果：

```text
mvn clean test
mvn clean package
git diff --check
PowerShell syntax checks (Windows PowerShell 5.1 and pwsh 7 when installed)
Test-ReleaseArtifactContents.ps1
preview-part3-release-overlay.ps1 (only with a real release baseline)
```

本轮最终测试数量、失败/错误/跳过数、package、发布 artifact、overlay 和真机状态
必须以命令实际输出更新；Authenticode 签名、WiX、正式发布基线、WCHISP、
USB/BLE/GIF/OLED/语音设备均属于外部依赖；firmware 1.4.7 HEX/provenance 开发基线已在本机。

本轮实际结果（2026-08-29）：使用仓库工具目录中的 Maven 3.9.16/JDK 17 执行
`mvn clean test` 通过（159/0/0/0），`mvn clean package` 通过（同样 159/0/0/0，内置
`RELEASE_ARTIFACT_CONTENTS=OK`）；Windows PowerShell 5.1 和 pwsh 7 均解析 9 个脚本
成功；独立 `Test-ReleaseArtifactContents.ps1` 与本地 JAR 清单检查成功。
`preview-part3-release-overlay.ps1` 未运行到编译阶段：缺少
`C:\Program Files\AhaKeyStudio\app` 发布基线；`build-installer.ps1 -PrepareOnly`
已确认允许省略 FirmwareHex，但因同一基线缺少 `AhaKeyStudio.ico` 退出。
以上不替代正式 overlay、签名安装包或真机验证。

本轮复核结果（2026-09-04）：`mvn clean test` 通过（171/0/0/0），`mvn clean package`
通过（171/0/0/0），并由 package 内置及独立 `Test-ReleaseArtifactContents.ps1` 验证
本地 JAR 含 BLE/审批/状态/模式类、`ScreenAnimationAssetStore`、WCHISP 脱敏资源和
`firmware-capabilities.properties`。五个 PowerShell 脚本解析通过；WCHISP privacy fixture
返回 `WCHISP_RELEASE_PRIVACY=OK`。使用本地构造的基线 JAR 做 overlay smoke test 返回
`OVERLAY_VALIDATION=OK`；正式 `C:\Program Files\AhaKeyStudio` 基线仍缺失，因此正式
overlay 和签名安装包未宣称完成。MSBuild 未在当前环境 PATH/常见 VS 路径发现；bridge
Release EXE 已存在于 `BLE_tcp_bridge\\bin\\Release\\BLE_tcp_driver.exe`，其此前重建结果
为 0 warning/0 error。USB/BLE、WCHISP、GIF/OLED、语音、Hook 和 Windows UI 真机仍待验证。

## 9. 历史记录

早期 132/148 tests、旧 `0x9D` capability 说法和 1.4.3 bundled 结论均为历史记录，
不再代表当前合同。历史 patch 可追溯，但不得覆盖本文件上述当前事实。

## 10. SW-001/SW-002/SW-004 交付记录（2026-09-06）

本轮仍基于只读 Firmware `firmware-stable-rebase-79`（runtime origin
`79ecabad3c8fd013aba7a6e12a13b5836fbc8924`）。固件、协议、GATT schema、GIF Flash
layout 均未修改。

* SW-001：Java 运行时优先解析 `<app-root>\ble-driver\BLE_tcp_driver.exe`，再尝试
  兼容旧 app 布局，最后才从应用/仓库祖先目录解析开发期
  `BLE_tcp_bridge\bin\Release\BLE_tcp_driver.exe`；找不到时列出全部尝试路径。发布
  输入强制将 Driver 放入 `app/ble-driver`，并输出 `BLE_DRIVER_BUILD`、
  `BLE_DRIVER_PACKAGED` 和 canonical path 门禁。窗口启动/置前/精确进程 ownership
  仍由 `BleBridgeProcessOwner` 管理；启动后在后台对 TCP 9000 做 5 秒有界就绪探测，
  端口未就绪会精确停止当前 owner 并向 UI 报告失败。
* SW-002：新增 `wchisp-runtime.json` 运行时合同，固定 3.6.1 tool/DLL/config contract、
  CH57x/CH59x、CH582 和配置 layout fingerprint；缺少组件、混合版本或未知配置均
  fail closed。`-u get` 的 exit 100 现在区分“Windows 已枚举 WCH ISP 但 UID 读取失败”
  与“未枚举设备”，并将 command/stdout/stderr/console/result/runtime-version/
  config-fingerprint 持久到 `%USERPROFILE%\.ahakey\logs\wchisp-last-failure`。
* SW-003：本轮只做回归确认，首页“配置屏幕动画”入口和无直接上传行为保持不变。
* SW-004：当前资源仍定义为 Studio managed cache 的 profile×state 本地记录；只有
  设备 ACK 成功后才更新 metadata，重启可恢复，不读取设备完整 GIF。

当前状态：SW-001 为“Fixed in Code / Pending Hardware & Release Regression”；SW-002
为“Fixed in Code / Pending Real WCHISP Runtime Hardware Validation”；HV-002 为
“Fixed in Code / End-to-End Blocked by SW-002”；SW-003 为“Fixed / Regression
Verified”；SW-004 为“Fixed in Code / Pending UI/Device Workflow Regression”。
这些状态均不等同于真机通过。

本轮提交边界：`3fc1dcb` SW-001 Driver 定位/打包、`8732e0d` BLE TCP 就绪门禁、
`c24ff2f` SW-002 runtime 合同与诊断、`b49af98`/`eeb80b3`/`6092de7` 文档记录；
SW-001 窗口 ownership 的既有实现仍来自 `b478ebd`，SW-004 既有实现来自 `e8af234`。

本轮最终验证（2026-09-06）：`mvn clean test` 与 `mvn clean package` 均为
`182/0/0/0`（failures/errors/skipped 均为 0），package 内置和独立
`Test-ReleaseArtifactContents.ps1` 均返回 `RELEASE_ARTIFACT_CONTENTS=OK`；合成发布基线的
`preview-part3-release-overlay.ps1` 返回 `OVERLAY_VALIDATION=OK`，正式
`C:\Program Files\AhaKeyStudio\app` 基线不存在而未能执行正式 overlay。6 个 PowerShell
脚本语法检查通过，BLE packaging fixture 和 WCHISP privacy fixture 分别返回
`BLE_DRIVER_PACKAGED=PASS`、`WCHISP_RELEASE_PRIVACY_GATE=PASS`。本机没有 MSBuild，
`dotnet build BLE_tcp_bridge` 因 .NET 9 x86 `GenerateResource` task-host 不可用失败；已有
`BLE_tcp_bridge\bin\Release\BLE_tcp_driver.exe` 仅作为待人工复核的现存产物。外层
`C:\aha\ahakey-windows\windows-stabilization-plan.md` 仍不存在，未创建伪权威副本。

## 11. Firmware flash rewrite delivery (2026-09-07)

`windows-flash-rewrite` 在 `f578ba0cd1c02747327f7603f37daf14ba4bc472`（保留的
`windows-stabilization` 基线和 `windows-sw001-sw002-sw004-code-complete` 标签）之上，
将生产烧录入口收口到 `FirmwareUpdateService`。服务拥有单操作锁和 operation id，所有
工作在后台单线程执行，状态严格经过 `IDLE → PREFLIGHT → WAITING_ISP → DETECTING →
READY → FLASHING → WAITING_RECONNECT → VERIFYING → SUCCESS/FAILED/CANCELLED`；取消和
应用 shutdown 会终止当前任务并释放锁，UI 只消费结构化状态事件。`DeviceMaintenancePane`
不再实例化 `WindowsWchIspFlasher`，仅调用该服务；旧类保留为 legacy/test compatibility，
`LEGACY_NOT_USED_BY_PRODUCTION=YES`。

运行时边界由 `WchIspRuntimeProvider`、`RuntimeBundle/RuntimeIdentity` 和
`WchIspRuntimeContract` 负责：解析 jpackage `tools/wchisp` 或显式开发路径，校验
CH57x/CH59x、CH582、3.6.1 版本合同、组件 SHA-256 和脱敏配置 layout fingerprint。
每次操作建立独立 `WchIspWorkspace`，只 patch CH582 槽，不擦除 DataFlash；
`WchIspRunner`/`WchIspResultParser` 统一执行和区分 UID/flash exit 状态，诊断日志由
`FirmwareUpdateDiagnostics` 保存，烧录后由 `FirmwarePostVerifier` 回读并校验
Firmware 1.4.7、Protocol 3.2、model 1、capabilities `0x000007FF` 合同。overlay
sources/allowlist 和 release artifact test 已覆盖新增生产类及
`firmware-capabilities.properties`。

`WchIspRunner` 在直接启动收到 Windows error 740 时通过可替换的 RunAs worker 进入
同一 `WchIspProcessResult` 边界；elevated child PID 不可确认时标记
`PROCESS_OWNERSHIP_INCOMPLETE`，不会把 UAC 取消或超时误报为成功。每个 UID/flash
阶段及操作级 `command.txt`、stdout/stderr、终态和配置 hash 均写入独立诊断目录。

本轮自动验证：`mvn clean test` 为 `197/0/0/0`，`mvn clean package` 为
`197/0/0/0`；两者均通过 release artifact 内容检查，独立
`Test-ReleaseArtifactContents.ps1` 返回 `RELEASE_ARTIFACT_CONTENTS=OK`；全部仓库
PowerShell 脚本语法解析返回 `POWERSHELL_SYNTAX=OK`，`git diff --check` 无输出。
当前没有 `C:\Program Files\AhaKeyStudio\app` 正式安装基线，因此正式 overlay 未运行；
本地 JAR 清单已验证新类和资源存在。没有执行 WCHISP、UID、真实 flash 或设备回读；
USB ISP、设备重连、固件版本/能力校验、签名安装包和 WiX 仍是外部/真机待验证项目。

此状态应记录为“代码完成 + 自动测试完成，软件手工/真机验证待执行”，不得表述为
真实烧录完成。回滚只需在工作树无冲突时执行 `git switch windows-stabilization`；
该分支仍指向上述基线，未 merge、未 push。

## 12. Firmware rewrite targeted correction (2026-09-07)

本轮继续在 `windows-flash-rewrite` 上针对固件烧录边界收口，未修改 Firmware、BLE
协议、BleManager、USB/BLE bridge、审批、GIF/OLED、语音或 Hook。RunAs 路径现在为每个
操作记录 wrapper、elevated worker 和 WCHISP 子进程 PID；取消/超时只终止这些已确认的
operation-owned PID，归属不完整时返回 `PROCESS_OWNERSHIP_INCOMPLETE`，且 runner 完成
前不会发布终态。

ISP 等待阶段使用一次可替换的低延迟 watcher，运行时校验、detect/flash workspace 和
命令均在 `WAITING_ISP` 之前准备；UID detect 只使用独立 `unused.hex`，flash 才引用真实
固件。烧录后严格停留在 `WAITING_RECONNECT`，等待正常连接后才进入 `VERIFYING`；回读
过程支持取消，取消不会被后续能力读取覆盖为 SUCCESS。RuntimeIdentity 同时比较元数据
版本和实际 FileVersion，明确区分 KNOWN/UNKNOWN/MISMATCH；UID/flash parser 先判断取消、
超时和启动失败，再解析业务输出。诊断 UI 分别报告 `RUNTIME_READY`、`ISP_PRESENT`、
`CHIP_MATCH_STATUS` 和 `UID_CONFIRMED`；当前版本只有 runtime、ISP 和 chip gate 满足才
允许烧录，UID 失败只保留为诊断警告。

本轮新增/扩展 10 个固件定向测试，覆盖 RunAs owned PID、短 ISP 等待、重连取消、UID/flash
输入隔离、运行时版本 mismatch/unknown/match、生命周期优先级和诊断 UID 门禁。实际自动
测试为 `mvn clean test` 208/0/0/0，`mvn clean package` 208/0/0/0；独立
`Test-ReleaseArtifactContents.ps1` 与本地 JAR 清单均成功，PowerShell 语法检查成功，
`git diff --check` 无输出。未执行真实 WCHISP、UID、烧录、设备重连或签名安装包验证；正式
overlay 和 `build-installer.ps1 -PrepareOnly` 均因缺少
`C:\Program Files\AhaKeyStudio` 发布基线（JAR/icon）而未运行到构建阶段。

状态为“代码完成 + 自动测试完成，软件手工/真机和正式发布环境待验证”，不得宣称真实烧录
完成。外层 `C:\aha\ahakey-windows\windows-stabilization-plan.md` 仍不存在，本文件继续
作为 desktop 工程唯一事实源。

## 13. Firmware flash readiness gate redesign (2026-09-08)

基于 `windows-flash-rewrite` HEAD `409f97f9fe734557b772595b50038844b6819265` 的后续
收口：`WCHISP -c <ini> -u get` 的 UID 输出已确认不可靠，UID 不再作为进入
`FLASHING` 的硬门禁。`FirmwareUpdateService` 现在要求 `RuntimeValid + ISP_PRESENT +
CHIP_MATCHED`；UID 查询仍执行并保存为可选诊断信息，空输出、失败、超时或 parser 失败
只写入 `uid-warning.txt`，不阻止已匹配芯片继续烧录。原有 `-c <config> -o download -f
<hex>`、HEX/DataFlash、flash parser、重连和 `FirmwarePostVerifier` 均未改动。

新增 `ChipMatched` 接口和 `MATCHED/MISMATCH/UNKNOWN` 结果。当前 Windows PnP 入口只能
证明 `VID_4348&PID_55E0`，不能证明真实 CH582 型号，因此默认 `CHIP_MATCH_STATUS=UNKNOWN`
并 fail closed；开发期可显式使用
`-Dahakey.dev.allow-isp-flash-with-unknown-chip=true` 进行一次硬件闭环测试，jpackage
release 不接受该开关。未知状态在日志中保持 UNKNOWN，不伪装成 MATCHED。MISMATCH 始终
阻止 UID/flash。

新增自动测试覆盖 UID 空/失败仍可到达 READY/FLASH、runtime 失败阻止、chip mismatch
阻止、unknown fail closed 和 flash command 结构不变。测试与真实硬件准备清单分别见
`flash-readiness-redesign-review.md`、`hardware-flash-test-checklist.md`。

状态：代码完成；自动测试和 package 结果必须以本轮实际命令输出为准；真实 USB ISP、
WCHISP、设备重连、post verify、签名安装包仍待硬件/发布环境验证。不得将开发期 UNKNOWN
override 视为生产芯片匹配，也不得将此次代码变更表述为真实烧录已完成。

## 14. Official WCHISP adapter migration (2026-09-08)

`windows-flash-rewrite` 的生产固件调用链已收口为
`FirmwareUpdateService -> OfficialWchIspAdapter -> WCHISPTool_CH57x-59x.exe`。
`DefaultOfficialWchIspAdapter` 仅负责解析已验证的官方 runtime、执行一次用户触发的
ISP presence detection，以及以 `-c <flash-config.ini> -o download -f <hex>` 调用官方下载工具；Studio 继续
负责状态机、HEX preflight、诊断、日志和 `FirmwarePostVerifier` 回读。检测阶段不再启动
`-u get`，UID 是可选的 vendor-control evidence，绝不阻止进入 `READY/FLASHING`。

生产路径不再创建 `WchIspWorkspace`、不 patch `WchIspConfig`、不解析 `-u get` 输出。
这些旧类保留用于历史兼容和单元测试，现有 package-private 测试构造器才会进入旧路径；
`StudioController` 的公开构造器只建立官方 adapter。官方 runtime 的 release contract 仍由
`WchIspRuntimeProvider`/`WchIspRuntimeContract` 严格校验，显式开发路径规则不影响正式包。

Adapter 的 flash 结果保存 PID、exit code、duration、elevation、termination reason 及
stdout/stderr/console 到操作诊断目录；下载命令由 adapter 直接构造，post verify 仍是
设备实际回读成功的最终依据。新增 adapter seam 测试验证检测不调用 `-u get`、下载参数
不包含 `-c/-u`，以及 FirmwareUpdateService 通过 adapter 完成完整状态链。

本轮实际自动验证为 `mvn clean test` 221/0/0/0、`mvn clean package` 221/0/0/0，
并通过本地 `Test-ReleaseArtifactContents.ps1`。本节状态为“代码完成 + 自动测试完成，
软件手工、官方 WCHISP 真机烧录/重连、正式 overlay 和签名发布环境仍待验证”。外层
`C:\aha\ahakey-windows\windows-stabilization-plan.md` 在当前工作区不存在，故本文件仍为
desktop 工程唯一可更新的稳定化事实源。

## 15. Installed WCHISP runtime locator (2026-09-08)

`InstalledRuntimeLocator` 将正式运行时解析到
`<application-root>/wchisp`，其中 application root 优先由 jpackage launcher 或
`app/ahakey-studio.jar` 的代码源推导。解析优先级为安装目录、
`-Dahakey.wchisp.path`、`AHAKEY_WCHISP_PATH`，最后才是既有开发目录候选；没有写死
`C:\app` 或 `C:\aha`，也没有新增 silent fallback。安装目录沿用
`WchIspRuntimeContract` 严格校验；显式 JVM/环境路径沿用开发准入并保留真实
`RuntimeIdentity`（包括 metadata 缺失时的 UNKNOWN）。

`OfficialWchIspAdapter` 现在只依赖 `RuntimeLocator`，因此正式 Studio 生产调用链会
自动使用安装目录下的官方 WCHISP，而测试仍可注入 locator。新增 locator 测试覆盖安装
目录、JVM 参数、环境变量和缺失运行时；overlay allowlist 与 release artifact test
已包含 `RuntimeLocator`、`InstalledRuntimeLocator`。

本轮状态为“代码完成 + 自动测试完成，正式安装包复制布局、真实 WCHISP/ISP、设备回读和
签名发布环境待验证”。外层稳定化计划文件仍不存在。

## 16. Prepared official flash session (2026-09-08)

> 历史记录：本节描述的长驻 worker/READY/GO 生产路径已被第 18 节取代；这些类和测试
> 仍保留用于兼容，但不再是当前 production adapter 的启动实现。

为适配 CH582 ISP 窗口较短的真实设备时序，生产 UI 在用户选择 HEX 后立即由
`FirmwareUpdateService.prepareFlash()` 完成 HEX/version 校验、RuntimeLocator 解析、
`flash-config.ini` 写入、完整 `-c <flash-config.ini> -o download -f <hex>` 命令构造和
操作诊断目录创建。`PreparedFlashSession` 绑定 operationId、runtime、配置、HEX、命令、
创建时间和真实的 `PreparedLaunchContext`。Windows 下 context 会在 ISP 等待前启动
operation-owned elevated worker，worker 写入 nonce 绑定的 READY marker 后只等待
GO/CANCEL/TTL；它不会在准备或检测阶段启动 WCHISP，也不会执行写入。UAC 因而提前完成，
取消或 ownership 无法确认会使准备失败。

检测成功后会话才进入 ARMED。用户明确点击“开始烧录”时，`startPrepared()` 仅向已运行的
worker 发送一次 GO；worker 再启动已经保存的 WCHISP 命令，不重复 UAC、runtime/config/
preflight/workspace 工作。下载完成后仍沿用 `WAITING_RECONNECT -> VERIFYING ->
FirmwarePostVerifier -> SUCCESS`。取消、关闭、TTL 到期或未完成检测的会话不能启动
download。`flash-timing.json` 保存 FLASH_CLICK_TIME、GO_SIGNAL_TIME、
ACTUAL_WCHISP_PROCESS_START_TIME、CLICK_TO_GO_MS、GO_TO_WCHISP_START_MS、
CLICK_TO_WCHISP_START_MS 和 DOWNLOAD_PROCESS_DURATION_MS。

准备回调使用 `PreparationGeneration` 单调代际；重新选择 HEX 或改变风险选项后，旧代结果
不能覆盖新会话，并会取消旧会话的 operation-owned worker。维护页隐藏和 Studio shutdown
也只取消这些 operation-owned PID，不执行全局进程清理。

新增定向测试覆盖：配置参数已在 ISP 前准备、检测不执行 download、检测后未点击不写入、
单次 prepared flash、预启动 worker READY/GO 一次性语义、UAC 取消 fail closed、取消会话
拒绝启动、真实 child-start timestamp、准备代际保护、worker ownership 和 post-verify 链路。
自动测试与真实 WCHISP/USB ISP 烧录仍需以本轮命令及硬件结果为准；本轮不执行真实烧录。

## 17. Prepared worker PowerShell newline and readiness evidence (2026-09-08)

Prepared launch 生成的 `worker.ps1`、`runas-wrapper.ps1` 以及兼容路径脚本现在通过统一
的 `System.lineSeparator()` 写入真实换行，不再把 `` `n `` 作为脚本文本中的换行符。写盘前
会拒绝空脚本或再次出现该字面量；定向测试把两份生成脚本写入临时目录并调用 PowerShell
语言解析器，要求 `PARSE_ERRORS=0`，因此可捕获同类回归而不启动 WCHISP。

Prepared launch 只有同时观察到 nonce 绑定的 `ready.marker`、有效且仍存活的
`worker-pid.txt` 对应进程才报告 READY。准备阶段失败按已有证据区分为
`UAC_CANCELLED`、`ELEVATED_WORKER_START_FAILED`、`ELEVATED_WORKER_NOT_READY`；脚本文本
自身无效时报告 `ELEVATED_WORKER_SCRIPT_INVALID`，不会将脚本错误误报为 UAC 取消。GO 之前
worker 只等待信号，检测阶段不执行 download；没有 GO 时不会启动 WCHISP。自动测试覆盖
真实换行与 PowerShell 解析、脚本无效分类、UAC/启动/READY 失败分类及 READY/GO 一次性语义。

本轮仅完成代码与自动测试；未执行真实 UAC、WCHISP、USB ISP 或烧录验证。

## 18. Restore proven WCHISP launch path (2026-09-09)

> 2026-09-18 当前状态更正：本节记录的“恢复目标”没有在整条生产调用链完全落地。
> `DeviceMaintenancePane` 仍调用 `prepareFlash()` / `startPrepared()`，默认 adapter 的
> `flashFirmware()` 仍内部构造 PreparedFlashSession；因此不得据此宣称 Prepared 只剩测试
> 兼容。修复应恢复单次正式入口，但保留终态捕获、诊断和 post verify，不做无关重写。

针对短 ISP 窗口，本轮将生产 flash launch 从 PreparedLaunchContext 的长驻 worker
路径收回到历史已验证的单次启动路径。`DefaultOfficialWchIspAdapter` 的默认构造不再调用
`WchIspRunner.prepareElevatedLaunch()`；用户点击烧录后，已准备好的命令交给
`WindowsWchIspFlasher.run()`，只有直接创建 WCHISP 返回 Windows error 740 时才进入
`runElevated()` 的一次性 `Start-Process powershell.exe -Verb RunAs` 流程。成功/失败结果
仍写入现有操作诊断，并继续由 `FirmwarePostVerifier` 完成重连后的最终确认。

生产命令保持完整：`-c <flash-config.ini> -o download -f <selected hex>`。检测仍只做
runtime/ISP presence，UID 是可选诊断；`PreparedFlashSession`、`PreparedLaunchContext`、
READY marker 和 GO signal 仅保留为兼容源码与测试数据载体，默认生产 adapter 不创建或启动
长驻 worker，也不执行 prestart UAC。测试构造器保留 fake `WchIspRunner` seam，以便在不
启动真实 WCHISP 的情况下验证命令和状态机。

本轮自动验证以实际命令结果为准；不得把历史 launcher 恢复表述为真实 USB/WCHISP 烧录
完成。真实 UAC、短 ISP、设备重连、PostVerify 及正式发布环境仍需单独验证。

## 19. One-shot WCHISP console terminal capture (2026-09-09)

> 2026-09-18 当前状态更正：当前 `captureLaunchMode(false)` 会直接选择 RUNAS_WORKER，
> 所以普通非管理员 Studio 仍是预先提权，而不是第 18 节所述的“普通启动遇到结构化 740
> 后只重试一次 RunAs”。本节的终态捕获和成功优先级仍正确，应与提权策略分开处理。

真实管理员 Studio 测试确认 WCHISP 已完成 0%–100%，Windows 控制台显示
`Status=Finished / Code=0 / Message=Succeed`，但 direct `ProcessBuilder` 的 stdout/stderr
均为空，导致 App 等待 300 秒并错误超时。设备随后正常重连并通过真实 0x9F 回读：
Firmware 1.4.7、Protocol 3.2、Model 1、Capabilities 0x7FF；因此本轮只修终态捕获与既有
PostVerify 闭环，不改变协议、固件或 OfficialWchIspAdapter 架构。

正式 flash 现在统一使用同一份 operation-scoped PowerShell capture worker。管理员 Studio
直接启动 worker，不再次 RunAs；非管理员 Studio 仍由普通 wrapper 使用一次
`Start-Process powershell.exe -Verb RunAs` 启动同一 worker。worker 同时检查 stdout、
stderr 和从本 operation 起点截取的 console buffer，只在 `Finished + Code 0 + Succeed`
齐备时写 SUCCESS 并立即返回；`Status=Fail` 返回厂商错误码，无终态直到时限则返回
`FLASH_TERMINAL_RESULT_TIMEOUT`，不得归类为 `ISP_NOT_PRESENT`。exit code 0 本身不是业务
成功。成功后继续现有 `WAITING_RECONNECT -> VERIFYING -> FirmwarePostVerifier`。

每次操作诊断保留 command/stdout/stderr/console/result/timing，记录 WCHISP child PID、起止
时间、时长、提升状态、各通道字节数、终态与终止原因。HEX SHA-256 仅作为支持诊断信息，
不作门禁；操作同时记录选择路径、来源与最终 `-f` 路径。安装布局支持
`<AhaKeyStudio root>\firmware\AhaKey-X1-firmware.hex`，本地合法 Intel HEX 仍按既有格式、
地址范围、版本与降级规则处理。`stable-baseline-79.hex` 中的 79 是实现基线，不解析为对外
版本；设备预期仍上报 1.4.7。

本轮只执行自动测试、打包和 PowerShell 语法检查；未执行真实 WCHISP、USB ISP、烧录或
设备回读。管理员/非管理员 one-shot 路径以及完整真机重连闭环仍需受控硬件验证。

## 20. Desktop F18 voice router (2026-09-09)

本轮以 `1932229ae3cabc96a09a51520bd6431649343242` 为软件基线，在
`voice-f18-software-router` 分支把语音键职责收口到桌面端。硬件固定上报 USB HID
F18（usage `0x6D`，Windows `VK_F18=0x81`）；Windows 低级钩子只消费该 DOWN/UP，
不再从当前工作模式的 KEY1 推导语音路由，也不把 F17 作为生产语音键。

`VoiceButtonStateMachine` 使用 `System.nanoTime()` 和默认 350ms 阈值，重复 DOWN、
孤立 UP 和 shutdown 后残留状态均被丢弃，产生 `SHORT_PRESS`、`LONG_PRESS_START`、
`LONG_PRESS_END`。当时提交的默认短按/长按均为 Windows 系统语音；该历史默认已由
第 21 节的最终产品语义取代为短按系统语音、长按 AhaKey 本地按住说话。现有 SenseVoice
集成保持已确认的 C 型按住录音模型（长按开始、松开停止），不会注入 Typeless/微信 Fn；
macOS 仅由平台无关动作模型预留，不宣称 Windows 实现。

StudioState/StudioStore 复用现有配置存储保存 threshold/action。历史
`voiceKeyShort`/`voiceKeyLong`、每模式 KEY1 `VoicePreset`、协议 `0x97` parser/readback
仍保留用于读兼容和显式 legacy migration，但生产 `DeviceSyncService` 不再发送全局语音
配置，桌面运行时也不以这些字段为语音事实源。模式切换不会改变 F18 路由。

本轮新增纯单元测试覆盖 349ms/350ms 边界、重复与孤立事件、reset、统一动作路由，并将
生产同步计划断言为不写 `CMD_VOICE_KEY_CONFIG`；显式 legacy 计划仍有兼容测试。自动测试、
打包和静态检查完成后再记录实际结果；真实 F18 HID、麦克风、Win+H、AhaKey 模型及
硬件长按验证仍属于软件手工/真机待验证，不得标为完成。

## 21. Final desktop F18 semantics and firmware gate (2026-09-10)

在 `voice-f18-software-router` 的后续收口中，`VoiceButtonStateMachine` 的最终事实源是
真实单调时钟的 press duration，而不是 scheduler 是否准时运行。UP 到达时若仍处于
`PRESSED` 且 duration `>=350ms`，状态机会补发一次 `LONG_PRESS_START`，紧接着一次
`LONG_PRESS_END`；若 scheduler 已先进入 `LONG_ACTIVE`，UP 只发 `LONG_PRESS_END`。重复
DOWN 不重置起始时间，孤立 UP、reset 和 shutdown 后事件均丢弃。

默认桌面动作已固定为：短按 `<350ms` 使用 `SYSTEM_VOICE`（Win+H 一次），长按
`>=350ms` 使用 `AHAKEY_VOICE`（`LONG_PRESS_START -> startRecording()`、
`LONG_PRESS_END -> stopRecording()`）。`AHAKEY_VOICE + SHORT_PRESS` 会被路由器归一化为
系统语音，避免出现看似可选但没有业务语义的短按本地录音。`CUSTOM_SHORTCUT` 不在正式
Inspector 选项中；历史配置若仍包含该值，会显示/记录不可用并安全回退系统语音，不伪造
Typeless/微信 Fn。

本地 VoiceInputManager 仅在模型成功初始化且用户在 TopBar 显式激活后标记可用。默认模型
关闭、初始化失败或服务未激活时，长按本地动作不会静默丢失，而是更新状态并回退到 Win+H。

raw F18 桌面路由使用既有 `0x9F` 设备信息查询的 Firmware 版本，不增加 capability bit：
`Firmware >=1.4.8` 才启用 `RAW_F18_DESKTOP_ROUTING_ENABLED`；未知版本和 `1.4.7`
及以下版本不安装 F18 消费路由，交还固件旧语义。断开会清除已知版本并再次 fail closed；
`1.4.7` stable 79 的其他设备能力、审批、OLED/GIF、mode 和灯效功能不受影响。桌面短长
动作仍只保存在本地 Studio 配置，生产 `DeviceSyncService` 不写 `0x97`，显式 legacy
迁移接口及 parser/readback 保留。

新增测试覆盖 scheduler 迟到的 `370ms`/精确 `350ms` UP 补偿、默认动作、短按 AhaKey
归一化、AhaKey 长按 PTT 的一次性 start/stop、重复 DOWN、防抖后的 delayed threshold、
CUSTOM_SHORTCUT/AHAKEY_SHORT 的 UI 选项合同、`1.4.7` 禁用、`1.4.8` 启用、`1.4.9`
启用，以及不同 mode/legacy KEY1 下 physical F18 路由保持不变。2026-09-10 最终
`mvn clean test` 为 269 tests、0 failures、0 errors、0 skipped；`mvn clean package`
和 `git diff --check` 均成功，发布内容检查为 `RELEASE_ARTIFACT_CONTENTS=OK`。
自动测试是代码级证据；F18 HID 映射、Windows hook swallow、Win+H、麦克风、本地模型和
旧/新固件仍需软件手工与真机验证。

## 22. Configurable desktop Voice F18 actions (2026-09-12)

本节 supersedes the action/default wording in section 21. 本轮没有修改 Firmware、BLE、
协议或审批路径；只收口 Windows 桌面端 F18 动作配置。长按阈值不再是用户可配置项，
运行时唯一事实源为 `VOICE_LONG_PRESS_THRESHOLD_MS=350`：物理按压 `<350ms` 产生
`SHORT_PRESS`，`>=350ms` 产生 `LONG_PRESS_START`，随后在 UP 产生
`LONG_PRESS_END`。UP 先于延迟 scheduler 到达时仍按真实单调时钟补发 START/END，
重复 DOWN 不会重新开始计时。历史 `voiceThresholdMs` 仍可读取以兼容旧草稿，但不会
改变运行时阈值。

正式 Inspector 只提供短按 `CUSTOM_SHORTCUT/NONE` 和长按
`AHAKEY_VOICE/CUSTOM_SHORTCUT/NONE`；`SYSTEM_VOICE` 不再作为 UI 选项。默认短按为
`CUSTOM_SHORTCUT` + `Win+H`，默认长按为 `AHAKEY_VOICE`。自定义快捷键复用现有 HID
映射和 Windows `SendInput`，短按只发一次 down/up，长按自定义动作只在 START 发一次，
END 不重复注入；F18 被保留为物理语音键，所有带 F18 的自定义组合均拒绝。短、长快捷键
分别保存在本地 `voiceShortCustomShortcutHid` / `voiceLongCustomShortcutHid`，不写入
固件 `0x97`、per-mode K1 或 physical F18 binding。

旧配置迁移保持安全：旧 `SYSTEM_VOICE`（以及不支持的短按 `AHAKEY_VOICE`）转换为本地
`CUSTOM_SHORTCUT + Win+H`；旧长按 `AHAKEY_VOICE` 保持本地按住说话。AhaKey 模型未
初始化或未激活时，长按本地语音显示不可用并执行 no-op，不回退成短按 Win+H。Firmware
raw F18 gate 不变：`<=1.4.7` 禁用桌面路由，`>=1.4.8` 启用；1.4.7 的其他设备能力
不受影响。

本轮新增/补充自动测试覆盖：349/350ms 边界、370ms scheduler 迟到补偿、重复 DOWN、
固定阈值忽略旧值 500、AhaKey PTT start/stop 各一次、短/长自定义快捷键一次性注入、
NONE/no-op、模型不可用不回退、快捷键 parser/F18 拒绝、短长字段持久化隔离、旧
`SYSTEM_VOICE`/短按 AHAKEY 迁移、Inspector action choices 与无阈值编辑器、1.4.7/1.4.8/
1.4.9 gate、legacy per-mode K1 独立性及 store round-trip。当前实测
`mvn clean test` 为 **279 tests, 0 failures, 0 errors, 0 skipped**；package、
`git diff --check` 和发布内容检查以本轮命令结果为准。代码与自动测试完成不等于真机完成；
F18 HID hook、Win+H、Ctrl/Alt 组合注入、麦克风模型和旧/新固件仍待软件手工及真机验证。

## 23. External-user Windows install audit (2026-09-14)

本轮把 jpackage 生成的正式安装目录中的 WCHISP canonical path 固定为
`<application-root>/app/tools/wchisp`，`InstalledRuntimeLocator` 同时保留旧版安装目录
兼容解析，并移除了生产 Java 代码中的 `C:\app` WCHISP fallback。发布脚本现在使用同一次
`mvn clean package` 生成的完整 JAR 和 `target\lib`，不再把当前源码叠加到旧基线 JAR；
语音模型仍从经过检查的外部模型基线复制。

本轮 clean firmware build 使用 `voice-f18-raw-hid` HEAD
`55cd73c7cd36765f95b140cf1f735d170bc78f12`，但 fresh HEX 与候选
`AhaKey-X1-firmware-1.4.8-ch582.hex` 不一致（差异来自固件源码中的 `__TIME__`），因此
正式安装器和真实烧录保持阻断；不得用修改固件或替换候选文件绕过该门禁。当前源码自动测试
为 280 tests、0 failures；BLE Release 驱动可在 `127.0.0.1:9000` 监听并可正常停止。

## 24. WCHISP compatibility contract correction (2026-09-15)

历史章节中的“全部组件必须为 3.6.1”是 2026-09-04/06 后加的发布假设，不是对一直
使用的本机 runtime 的实测结论。2026-09-09 真机记录已经证明实际组合为 WCHISP
`3.9.0.0` + ISP DLL `3.8.0.0` + CH343PT `1.40`，且可完成 0%–100% 下载、设备重连和
0x9F post-verify。本节 supersedes 第 7、10、11、14、15 节中把 3.6.1 精确版本当成
运行准入门槛的描述，不改写那些历史记录。

`WchIspRuntimeContract` 现在校验必需 EXE/DLL/配置、metadata 结构、CH57x/CH59x 与
CH582 范围；版本只记录诊断，不再要求全部等于 3.6.1。如 metadata 带有打包时生成的
EXE/DLL/配置 SHA-256，仍校验文件未被替换；这是完整性证据，不是版本允许列表。
发布脚本不再要求供应目录预置 3.6.1 metadata，而是从同一份用户提供且已授权的官方
runtime 读取实际版本和哈希；它保留该 runtime 自己的配置，仅清空五个历史固件路径槽，
避免把 3.6.1 配置与 3.9 二进制混搭。必需文件、隐私扫描、用户明确点击、命令参数、
ISP presence、设备重连与 `FirmwarePostVerifier` 仍保留；不能只依赖 WCHISP exit code 0 判成功。

### WCHISP 4.0 required configuration key (2026-09-19)

WCHISP 4.0 rejects the generated CH57x/CH58x INI with vendor Code 2
(`Fail to get parameters from cfg file`) when `Quick Verification Mode` is
absent. Its configuration reader requires this literal key even when quick
verification is disabled. `WchIspConfig` now emits `Quick Verification Mode=0`
in `[CH57x-58xUICfg]`; a regression assertion covers it. DataFlash preservation,
reset, protection, ordinary verification and terminal-result policies remain.

Read-only comparison: the original INI returned Code 2; adding only this key
reached device discovery (Code 5 when no ISP device was present). A subsequent,
explicitly authorized official AhaKey-X1 v1.1.0 update completed download and
independent verification at 100%, both with vendor `Finished / Code=0 /
Message=Succeed`. This is hardware evidence for the configuration fix, not
proof of compatibility with the development client's capability contract.
The device still reported legacy version bytes 1.0 after the official update;
`0x98` returned an empty ACK and `0x9F` did not respond within three seconds.
No firmware image, proprietary flasher, device identifiers or runtime logs
are included in this change.

Targeted verification (JDK 17, from `ahakeyconfig-win-java`):
`mvn -Dtest=WchIspConfigTest,OfficialWchIspAdapterTest,FirmwareUpdateServiceTest,WchIspResultParserTest package`.
Independent PR checkout: 39 tests passed, no failures/errors/skips,
`BUILD SUCCESS` and `RELEASE_ARTIFACT_CONTENTS=OK`.

## 25. Local Voice/K1 restoration on `eternal-dev` (2026-09-16)

本轮从实际 `origin/eternal-dev` 基线恢复 Windows 桌面端 Voice/K1 的局部行为，未修改
Firmware、BLE、Hook、Approval、WCHISP、Firmware Update、OLED、GIF 或灯效语义。K1
Inspector 现在以“短按动作 + 短按快捷键”和“长按动作 + 长按快捷键”上下分块；两个
自定义快捷键均复用 K2/K3/K4 的 `KeyConfig`、键码映射、modifier、添加/删除和显示
编辑器，F18 继续保留为物理语音键。短按选项仅为 `CUSTOM_SHORTCUT/NONE`，默认
`Win+H`；长按选项为 `AHAKEY_VOICE/CUSTOM_SHORTCUT/NONE`，默认本地 AhaKey PTT。
运行时阈值仍固定 350ms，旧 `voiceThresholdMs` 仅作存储兼容；物理 F18 的版本 gate、
重复按键抑制、迟到 scheduler 的 UP 补偿和“不写 0x97 / 不依赖 per-mode K1”均保持。

Studio 主界面的 AhaType 开关、原始状态文案和“启动语音输入”/状态/结果区域恢复为可
发现的 main 版呈现；本地实现仍沿用 `VoiceInputManager -> SpeechService/SenseVoice
-> KeyboardInjector`，不新增云端后端。当前源码和 Maven JAR 不包含模型文件，Java
运行时仍查找 `models/model_q8.onnx` 与 `models/tokens.txt`，而发布脚本要求经外部
授权基线提供的 Sherpa 文件集合（`encoder.int8.onnx`、`decoder.int8.onnx`、
`silero_vad.onnx`、`tokens.txt`）。因此本轮只能证明 UI、路由和生命周期代码，不能把本地
模型标为已打包或已验证；缺少外部模型资产时按钮会明确显示不可用，长按不会静默改走
其他语音动作。`AhaType` 的后端仍保持原有 TODO/pass-through 语义。

本轮新增 VoiceInputManager 生命周期及 UI/状态回归测试；最终自动测试、打包、发布 JAR
内容检查和 `git diff --check` 的数值以交付报告中的实际命令结果为准。F18 HID hook、
Win+H、麦克风、ONNX 模型、旧/新固件及正式安装包仍未进行软件手工/真机验证；外层
`C:\aha\ahakey-windows\windows-stabilization-plan.md` 在当前工作区不存在，不能伪造同步状态。

## 26. Restore historical Sherpa local voice backend (2026-09-16)

本节 supersedes 第 25 节中关于 `model_q8.onnx`、SenseVoice 和“模型未打包”的当前实现描述；
第 25 节保留为历史记录。

本轮恢复的是历史归档中已在 Windows 11/JDK 17 x64 验证过的 Sherpa-ONNX
Paraformer 链路，不改变 K1/F18、`VoiceButtonStateMachine`、`VoiceActionRouter`、
Shortcut Editor、Firmware/BLE/GATT、Approval、Hook 或 WCHISP。生产调用关系为
`VoiceInputManager -> SpeechService -> OnlineRecognizer/OnlineStream ->
KeyboardInjector`。`startRecording()` 开始 16 kHz/16-bit/mono 麦克风流，
`stopRecording()` 停止采集并完成当前 Sherpa 流；VAD 默认关闭，第一版不做自动切段。

`model_config.properties` 现在明确 `model.enabled=true`、`model.path=models`、
`model.type=STREAMING_PARAFORMER` 和 `tokens.path=tokens.txt`。初始化严格要求
`encoder.int8.onnx`、`decoder.int8.onnx`、`tokens.txt`，缺失或 JNI/ONNX 加载异常会
保留完整根因并让本地语音保持不可用，不伪造 ready。`LibraryLoader` 支持显式
`-Dsherpa_onnx.native.path`/`SHERPA_ONNX_NATIVE_PATH`，也会从安装布局
`app/lib/sherpa-onnx/native/win-x64` 加载 `onnxruntime.dll`、可选 provider DLL 和
`sherpa-onnx-jni.dll`；不会写死开发机路径。

版本固定的 Java API `sherpa-onnx-java-api-1.13.3.jar` 位于 `third-party/`，Maven
package 会复制到 `target/lib`。正式安装输入由 `build-release-installer.ps1` 从经授权
的历史 voice baseline 提取四个模型文件及三份 Windows native DLL sidecar，随后再由
jpackage 带入安装包；脚本会拒绝 `model_q8.onnx`。这使当前小型应用 JAR 与安装包的
`app/models`、`app/lib/sherpa-onnx/native/win-x64` 路径一致。

本轮自动验证：`SpeechServiceTest` 覆盖 Sherpa 配置和完整三文件模型目录准入，历史
模型/native spike 已通过真实 `OnlineRecognizer` 创建；最终 `mvn clean test` 为
**290 tests, 0 failures, 0 errors, 0 skipped**，`mvn clean package` 和发布 JAR 内容
检查均成功。尚未完成的是正式 release-private 资产授权下的 jpackage/安装包构建、
真实麦克风录音、F18 长按及 KeyboardInjector 端到端硬件验证；代码/自动测试完成不等于
软件手工或真机完成。

## 27. Installer Sherpa native path and WCHISP terminal normalization (2026-09-17)

本轮修复两个发布闭环问题。jpackage 的 Java options 现在显式设置
`-Dsherpa_onnx.native.path=$APPDIR\\lib\\sherpa-onnx\\native\\win-x64`，与发布脚本
复制的 Sherpa sidecar 目录一致；没有引入 `C:\\aha`、`C:\\app` 或其他机器固定路径，
也没有修改 `VoiceInputManager`、`SpeechService`、`LibraryLoader` 或 UI 初始化顺序。
通过 `build-release-installer.ps1 -PrepareOnly` 的输入校验和独立 app-image 启动验证，
实际日志确认 `app\\models`、native DLL 均可定位，`OnlineRecognizer` 与
`VoiceInputManager` 初始化成功。正式签名/安装器仍需发布环境验证。

WCHISP 结果判定仍集中在 `WchIspResultParser`：接受官方 JSON 终态、含
`Finished`/`Code 0`/`Message Succeed` 的普通文本，以及已启动、未取消、未超时、
终止原因为正常进程退出且 exit code 为 0 的空输出；明确 `Error`/`Failed`/非零 Code、
UAC 取消、超时和未知生命周期证据继续 fail closed。`WindowsWchIspFlasher` 的直接和
elevated worker 路径会在 WCHISP 正常退出时及时写出终态，避免无输出成功被五分钟终端
超时掩盖；命令、`-c/-o/-f` 参数和 `FirmwarePostVerifier` 未改变。

本轮自动回归为 `mvn clean test` **294 tests, 0 failures, 0 errors, 0 skipped**，
`mvn clean package` 成功且 `RELEASE_ARTIFACT_CONTENTS=OK`；15 个 PowerShell 脚本
在 PowerShell 7 语法解析为 0 errors，`build-release-installer.ps1` 在 Windows
PowerShell 5.1 语法解析也为 0 errors，app-image native
启动验证通过。仍未执行真实 WCHISP、真实烧录、麦克风/F18 硬件测试；代码和自动测试
完成不等于真机或正式安装包验证完成。

## 28. Windows installer packaging validation (2026-09-17)

本轮只修改发布脚本和文档，没有修改 F18/K1、VoiceButtonStateMachine、
VoiceActionRouter、SpeechService、VoiceInputManager、BLE/GATT、Firmware、WCHISP
调用逻辑或 FirmwareUpdateService。`build-release-installer.ps1` 在保留版本化产物
`AhaKey-Studio-1.5.3-Setup.exe` 的同时生成稳定交付名
`AhaKey-Studio-Setup.exe`；两个文件由同一次 jpackage/WiX 构建产生且字节一致。

授权的 Sherpa 与 WCHISP 发布输入通过 staging 校验。`target/release-1.5.3/input`
包含 `ahakey-studio-1.5.3.jar`、随包 Java runtime、
`models/{encoder.int8.onnx,decoder.int8.onnx,tokens.txt,silero_vad.onnx}`、
`lib/sherpa-onnx/native/win-x64/{sherpa-onnx-jni.dll,onnxruntime.dll,onnxruntime_providers_shared.dll}`、
`tools/wchisp` 的 EXE/DLL/`CONFIG_CH57X59X.WCH`/runtime metadata、
`firmware/AhaKey-X1-firmware-1.4.8-ch582.hex` 及 provenance、
`ble-driver/BLE_tcp_driver.exe`。app-image 资源检查、绝对开发机路径扫描、
`Test-ReleaseArtifactContents.ps1` 和 WiX 布局检查均为 OK；app-image 直接启动日志
确认 Sherpa native、模型、OnlineRecognizer 与 VoiceInputManager 初始化成功。

本轮实际命令及结果：

* `mvn clean test`：294 tests, 0 failures, 0 errors, 0 skipped。
* `mvn clean package`：`BUILD SUCCESS`，`RELEASE_ARTIFACT_CONTENTS=OK`。
* `build-release-installer.ps1 ... -IncludeLicensedWchIsp -InternalValidationOnly`：
  `WINDOWS_INSTALLER_LAYOUT_VALIDATION=OK`，Stable installer 已生成。
  `prepare-release-dependencies.ps1` 现在要求显式传入授权的 WCHISP 输入目录，
  不再包含开发机 `C:\app` 默认回退。
* PowerShell 7 与 Windows PowerShell 5.1 对发布脚本语法解析均为 0 errors；
  `git diff --check` 通过。

该构建使用内部安装验证模式，产物当前 `Authenticode=NotSigned`，不能作为已签名的
正式发布包；签名证书和发布机签名步骤仍是外部依赖。当前机器已有历史安装，且没有
干净 Windows VM，因此没有执行安装覆盖或“全新电脑”测试，也没有执行真实 WCHISP、
烧录、USB/BLE、麦克风/F18 端到端验证。状态区分如下：代码/脚本完成、自动测试完成、
app-image 启动验证完成；正式签名、干净安装和真机验证待发布环境完成。

### Russian interface and local Windows packaging (2026-09-19)

LanguageManager supports ru/ru-RU/ru_RU, UTF-8 catalogs, a persisted
Russian/English/Chinese choice and the optional `ahakey.defaultLanguage`
distribution default. Existing saved preferences take precedence. The Russian
catalogs cover 242 resource keys and 368 legacy display literals across the
main UI, settings, OLED/lighting, maintenance/update dialogs and tray.
Protocol identifiers and the keyboard's stored display text are unchanged.
Language changes request a restart. TopBar keeps Configure and the language
menu visible outside the horizontal scroller for longer translated labels.

`build-local-windows.ps1` validates the JAR/BLE driver and packages a supplied
JavaFX runtime into a portable app, ZIP and optional WiX EXE installer. Each
run uses a new timestamped output directory. The local distribution defaults
to Russian and retains installer directory ownership/upgrade safeguards.
Russian WixUI dialogs use code page 1251; JDK 17 auxiliary installer messages
retain English fallback. The formal release pipeline is unchanged: this
unsigned local target does not include speech models/native speech assets,
firmware or WCHISP, and does not bypass the formal release asset gates.

Build from the repository root with JDK 17, Maven, MSBuild and WiX 3 on PATH:

```powershell
mvn -f .\ahakeyconfig-win-java\pom.xml package
MSBuild .\BLE_tcp_bridge\BLE_tcp_driver.csproj /restore /p:Configuration=Release
.\ahakeyconfig-win-java\build-local-windows.ps1 `
  -RuntimeImage 'C:\Program Files\AhaKeyStudio\runtime' `
  -IconPath 'C:\Program Files\AhaKeyStudio\AhaKeyStudio.ico' `
  -JdkHome $env:JAVA_HOME -WixBin 'C:\tools\wix314'
```

RuntimeImage must contain JavaFX; paths above are examples, not downloaded
assets. Omit WixBin to build only the portable app and ZIP. Save the entire
portable folder, including its app/runtime subdirectories.

Tests cover Russian key coverage, format placeholders, locale normalization,
preference persistence and packaged resource inclusion. Existing source-text
assertions normalize Windows CRLF, and the disconnected Hook test double
refuses commands rather than opening real USB hardware. Seven JavaFX UI
snapshots rendered; key, lighting and OLED screens were visually inspected.
Local jpackage builds produced both EXE variants and the packaged launcher
initialized language `ru`. Missing speech models correctly left local speech
unavailable. This validation does not certify firmware compatibility or an
end-to-end installer upgrade/uninstall cycle.

Independent PR validation on the upstream base: Maven package passed all
304 tests with zero failures/errors/skips and `RELEASE_ARTIFACT_CONTENTS=OK`.
MSBuild restore/Release and both jpackage outputs also passed in that checkout,
including invocation from Windows PowerShell 5.1. The packaging script uses
UTF-8 BOM for its translated literals and resolves its default output directory
after parameter binding for compatibility with that shell.

Follow-up: the BLE bridge now embeds en/ru/zh RESX catalogs in its main EXE.
Language selection priority is `--language=CODE`, the shared read-only Studio
preference, then the Windows UI language; unsupported locales fall back to
English. Studio passes its selected language when launching the bridge.
An already running bridge adopts the language on its next restart. The stable
window title used for process adoption and raw GATT diagnostic identifiers stay
unchanged. Flow layout accommodates longer labels. Display messages for
connection/TCP status, device readings, context menus and startup errors are
localized; wire data and vendor exception details are not translated.

Another 65 Java resource keys cover voice-relay status, F18 action summaries,
Hook notices, synchronization progress/errors and milliseconds. These use
stable keys in all three messages catalogs. Existing legacy catalogs remain;
low-level vendor/tool logs and the remaining firmware exception text require
a separate pass rather than changing firmware error handling here.
Tests verify bridge catalog coverage/placeholders and language precedence,
and Java tests verify extracted key coverage and formatted Russian status.
`BLE_tcp_bridge/tests/Test-Localization.ps1` tests the compiled Release EXE;
optional `-PreviewPath` renders the form without BLE/TCP startup side effects.
Follow-up verification: independent Java package passed 306 tests; bridge
Release build and localization tests passed. A local integration with the
separate physical-status and WCHISP fixes passed 308 Java tests, both bridge
test programs, and portable/installer packaging. Integrating the physical
status fix requires retaining the localized cache log while deleting its
early return, so the same physical frame continues to the TCP broadcast.

## 29. WCHISP terminal success precedence (2026-09-17)

修复 Windows 烧录结果判定：`WchIspResultParser.parseFlash()` 现在优先使用官方
WCHISP 输出中的完整终态 `Finished + Code=0 + Message=Succeed`。部分运行时会在输出
已明确成功后返回非零进程码（现场证据为 100）；该进程码不再覆盖设备终态，
`FirmwareUpdateService` 会继续进入 `WAITING_RECONNECT` 和 `VERIFYING`，最终仍必须由
`FirmwarePostVerifier` 通过后才能报告 `SUCCESS`。

安全边界未放宽：取消、UAC 取消、进程启动失败、超时、进程归属不完整以及输出中明确
的 `Error`/`Failed`/非零 vendor `Code` 继续 fail closed；没有完整 WCHISP 终态且只有
普通 0 退出也只在正常进程退出证据成立时接受。命令参数、固件内容、WCHISP 调用方式和
post verify 合同均未改变。

新增回归覆盖非零进程码但明确成功的 JSON 终态，并通过服务路径验证仍能到达重连和
post verify。定向测试为 **28 tests, 0 failures, 0 errors, 0 skipped**；完整测试与
打包结果以本轮交付记录为准。尚未执行真实 WCHISP 或硬件烧录。

## 30. Flash result and post-flash verification separation (2026-09-17)

> 2026-09-18 当前状态更正：烧录结果与验证结果分层已经实现，但 reconnect 只比较
> `statusUpdateSequence`，尚未同时绑定 transport session/receiver，且 session 失效时
> sequence 会归零。因此本节关于“旧状态不能满足新重连”的结论只得到部分实现；严格的新
> session 证明仍是待修项。

本轮把烧录终态与设备重连/`0x9F` 回读明确分层。`WchIspResultParser` 对
`Finished + Code=0 + Message=Succeed` 使用 WCHISP 设备终态作为烧录成功证据，即使
厂商进程随后返回非零 transport exit code；原始 exit code、stdout/stderr/console
仍由诊断保留。取消、超时、启动失败、进程归属不完整，以及明确的失败状态或非零
vendor `Code` 仍然 fail closed。

烧录成功后，`FirmwareUpdateService` 先进入 `WAITING_RECONNECT`，再进入
`VERIFYING`。生产 `FirmwarePostVerifier(BleManager)` 不再把“句柄/套接字已打开”当作
重连完成，而要求当前 transport 有效、缓存状态 connected，并且 session-local 状态帧
序列号严格高于本次重连等待开始时的基线；使用序列号避免同一毫秒内的时间戳碰撞。随后
仍通过真实 `queryDeviceCapabilities()`（`0x9F`）读取并校验
Firmware、Protocol 3.2、Model 1 和能力掩码 `0x7FF`。回读最终失败时结果保持
`FAILED`，但详情包含 `FLASH_SUCCESS_VERIFY_FAILED=YES` 和“固件已烧录，但设备版本
确认失败”，不会再将其混同为 `FLASH_FAILED`；只有 post verify 通过才会标记
`UPDATE_SUCCESS=YES` / `SUCCESS`。

新增测试覆盖：明确成功终态覆盖非零进程码并继续官方适配器重连/回读；旧状态序列号
不能满足新的重连等待；状态序列更新后才允许继续；瞬时 `0x9F` 读取失败会在有界
窗口内重试；烧录成功但能力回读失败会输出分层失败详情。测试使用 fake runner、
可控时钟/睡眠和真实服务调用链，不运行 WCHISP，不执行真实烧录。自动测试与打包的
定向回归为 **37 tests, 0 failures, 0 errors, 0 skipped**；完整回归为 **300 tests,
0 failures, 0 errors, 0 skipped**，并且 `mvn clean package` 报告
`RELEASE_ARTIFACT_CONTENTS=OK`。USB/BLE 枚举、真实设备重连延迟和真机烧录仍待硬件验证。

## 31. Minimal Windows stabilization repair (2026-09-18)

本轮只修改 Windows Java 软件、相关回归测试和本计划当前状态；未修改固件源码、固件
HEX 或 provenance；阶段一已形成独立 commit，具体 hash 以 Git 历史为准，本文不自引用。
生产维护页已收口为 `start(request)`；官方 WCHISP
适配器走普通单次 worker，只有结构化 error 740 才对同一命令执行一次 RunAs 重试；烧录
成功终态与 post-flash reconnect/`0x9F` 版本确认继续分层。普通 transport 等待绑定
session/receiver、状态序列和单调到达时间；BLE 意外 reader 退出复用既有 recovery；USB
打开后先用同一 session 的有界状态查询证明 ready，失败不伪造 connected 并保留 BLE
fallback。兼容 Prepared API 仍保留给既有测试/兼容调用者，但不再是生产 UI 入口。

本轮实际验证（使用工作区 `.tools` 中的 JDK 17 和 Maven 3.9.16）：

* `mvn test`：303 tests, 0 failures, 0 errors, 0 skipped。
* `mvn clean test`：303 tests, 0 failures, 0 errors, 0 skipped。
* `mvn clean package`：`BUILD SUCCESS`，303 tests 通过，`RELEASE_ARTIFACT_CONTENTS=OK`。
* Windows PowerShell 5.1：15 个 `.ps1` 文件语法解析，0 errors。
* PowerShell 7：15 个 `.ps1` 文件语法解析，0 errors。
* `git diff --check`：通过（仅保留既有 CRLF 提示，无 whitespace error）。

以上是代码级和自动化证据；本轮没有执行普通用户 UAC 交互、真实 WCHISP、USB/BLE
枚举与压力、真实烧录、post-verify 真机回读、正式签名安装包或麦克风/F18 硬件验证，
这些项目仍为 pending。

## 32. Restore AhaType Java client (2026-09-18)

阶段一已独立提交为 `4225f131c5c5d943985e9c0ffdea6fc98da88e5b`；阶段二只恢复
AhaType/云端账号和最终语音输出链，不修改烧录、BLE、F18/PTT、Hook 或固件边界。当前
Java 客户端使用 `%USERPROFILE%\.ahakey\typeless_config.json`，按
`VIBE_TYPELESS_API_BASE`、`VIBE_API_BASE`、默认 `https://956798.xyz/prod-api` 的顺序
选择 API base；AhaType 请求严格要求 HTTP 200、成功 code（数值/字符串 0 或 200）、对象
data 以及非空 text/result，任何失败均回退原文。登录、注册、`users/me`、token、snake/camel
profile、额度、记住密码和登出清理均由 Java 侧统一管理。

最终输出链为 `SpeechService -> VoiceInputManager(单线程 AhaType worker) ->
KeyboardInjector`；识别线程不等待云端请求，单段只处理/回调/注入一次，应用关闭后 worker
不会再注入。账号菜单为真实可用动作，AhaType 开关只有在本地语音可用且 token 未过期时才
能开启。自动测试仅使用临时配置和本地 mock server；真实账号、真实 token、真实语音内容
和正式网络请求均未用于测试。普通用户登录、网络异常回退、麦克风输出和 Windows 真机仍
待手工验证。

## 33. Minimal software closeout repair (2026-09-18)

本轮在既有阶段历史之上保持独立提交：AhaType 持久化与 quota 收口为
`0ce5c5cdfcccc26abd155141229ba8ac2003fe44`；完整 Maven JAR 发布、AhaType artifact
门禁、legacy overlay 标记和 WiX legacy upgrade 结构收口为
`6da1f9761301ae15f50e9f50e85fc40ba6546524`；WCHISP 取消边界和进程所有权收口为
`82d486acb87f0e5ba81e5fecea7a1876a12ded96`。既有烧录/BLE 稳定性
`4225f131c5c5d943985e9c0ffdea6fc98da88e5b` 与 AhaType 恢复
`6a04439caee3b0071b012e784c679436f9229589` 保持未 squash。

自动验证包括 AhaType credentials/quota/token-validity/Content-Type/配置写入失败/原文
回退/单次处理，WCHISP pre-flash cancel、flashing 阶段不可虚假取消、single-flight 和
进程所有权回归，完整 Maven/JAR artifact 检查，WiX/发布配置静态检查，以及 PowerShell
脚本语法检查。代码和自动化完成不等于干净 VM 安装升级、签名、USB/BLE、真实 WCHISP、
Firmware 1.4.8、麦克风或真实键盘注入已通过；这些仍标记为手工验证 pending。

## 34. Current AhaType stale-response and firmware fact closeout (2026-09-18)

本轮确认的剩余软件问题是 `AhaTypeService.processIfEnabled()` 在网络请求前读取整份
配置、响应后又整体保存，可能让迟到响应恢复旧 token、账号或其他新状态。本轮代码提交为
`10171efaffe02863939cdff17873a7ac3dc78659`。`processIfEnabled()` 只在请求前记录本次
token；HTTP 请求和等待响应不持有配置写锁。成功响应准备写入额度时重新读取当前配置，
仅当当前 token 与请求 token 完全一致才合并实际返回的 quota/token_valid_until 字段，
并用轻量互斥保护读取、修改和原子保存。token 清空或变化时丢弃额度和状态更新，不覆盖
新的账号、手机号、密码记忆设置、开关或登录/退出状态；已取得的整理文本仍返回给单次
语音交付。请求失败、JSON/业务失败、空文本和配置保存失败继续原文回退或保留已取得文本，
且不记录 token、密码或完整语音文本。相关配置 mutator 也复用同一短锁，未将 HTTP 放入锁内。

新增定向回归覆盖 token A 请求期间退出登录、登录 token B、手机号/密码记忆/开关不被覆盖、
token 未变化时额度更新、部分 quota 只更新实际字段、保存失败仍返回整理文本，以及云端
请求和键盘交付各只执行一次。WCHISP 仅做代码审查，未修改生产代码：现有
`awaitOwnedProcessExit()` 仍在 `finish()` 之前持续等待所有 owned PID 退出，查询异常按仍
存活处理；`active`/single-flight 只在真实退出后的原流程释放，没有新增 watchdog、强杀、
PID 猜测、虚假取消或重入入口。现有普通非管理员启动、740 才 RunAs、FLASHING 不可取消、
post-flash reconnect 和真实终态路径保持不变。

本轮执行时读取到的固件事实为：只读仓库 `C:\aha\ahakey-windows\voice-f18-raw-hid`，
分支 `fix/1.4.8-shutdown-led`，源码 HEAD 与 1.4.8 provenance `sourceCommit` 均为
`cf4b7d20d2d68014161375a6dd9a9d5aa83a06d8`；provenance 版本 `1.4.8`、model
`AhaKey-X1`、protocol `3.2`、capabilityMask `0x7FF`，并记录 `sourceTreeClean=true`。
HEX 和 provenance 均存在于固件工作树 `artifacts/` 下但未被 Git track；这不是已提交的
正式发布资产，也不代表真机或正式发布验证完成。固件仓库没有修改。

自动验证结果：定向 AhaType/账号/Voice 测试 22/22 通过；`mvn clean test` 为 317 tests、
0 failures、0 errors、0 skipped；`mvn clean package` 成功，317 tests 通过且
`RELEASE_ARTIFACT_CONTENTS=OK`；`Test-WindowsReleaseConfiguration.ps1` 返回 OK；当前
JAR 与 `target/release-1.5.3/input` 中的完整 Maven JAR 均返回 `RELEASE_ARTIFACT_CONTENTS=OK`，
准备流程返回 `FULL_MAVEN_JAR_STAGED=OK` 和 `RELEASE_INPUT_VALIDATION=PREPARED_WITHOUT_FIRMWARE`；
PowerShell 7 与 Windows PowerShell 5.1 均对 12 个发布脚本解析为 0 errors；`git diff --check`
通过。未生成正式 MSI：当前环境没有可用 WiX `candle.exe`/`light.exe`。

以上自动证据仍不等于真实账号、麦克风、键盘注入、USB/BLE、WCHISP、UAC、post-flash
reconnect、1.4.8 真机回读、干净 VM 安装升级、签名或正式发布验证；这些继续保持 pending。

## 35. AhaType account refresh ownership closeout (2026-09-18)

本轮代码提交为 `94fd23984b88df0db98ce8fd245c060406d0a152`，只收口
`CloudAccountManager.refreshProfile()` 的账号刷新响应归属，不修改已经完成的
`AhaTypeService.processIfEnabled()` 迟到响应保护。刷新请求开始时取得一次有效
`requestToken`，Authorization 使用同一个 token；响应写入配置前由
`AhaTypeService.persistCloudStateIfTokenCurrent()` 在现有 `configMutationLock` 内重新读取
当前 token，并将 token 检查、profile/quota/token_valid_until 合并和原子保存作为一个短临界区。
HTTP 请求和等待响应不持有该锁。返回 `PERSISTED` 才更新 CloudAccountManager 的 profile、
`loggedIn` 和成功状态；`STALE_TOKEN` 安静丢弃，不覆盖退出或新账号状态；`FAILED` 保留
“账号刷新成功，但本地保存失败”的安全反馈。账号状态的内存更新与登录/退出的持久化收口
使用 manager 内部轻量锁协调，但没有把网络请求放入锁中，也没有重构账号系统。

新增 CloudAccountManager 定向测试覆盖：刷新期间退出登录、刷新期间切换 token B、正常刷新
与 Authorization token、配置保存失败；既有 AhaType/Voice 单次处理和 processIfEnabled
迟到响应测试继续保留。定向测试共 25 项通过；`mvn clean test` 和 `mvn clean package`
均为 320 tests、0 failures、0 errors、0 skipped。真实账号、真实网络、麦克风、键盘注入、
USB/BLE、WCHISP、固件真机和正式发布验证仍为 pending。

## 36. WCHISP launch permission regression correction (2026-09-19)

本轮针对 `commit 4225f13` 引入的 Windows WCHISP 启动权限回归做最小修复，代码提交为
`4f8e88f3e6bccd3c6e15170560a5f7f696f61670`。此前生产调用链在非管理员 Studio 中先用
普通 worker 启动带 `requireAdministrator` 的 WCHISP，遇到 Windows 740 后才尝试 RunAs；
PowerShell 外层的 `InvalidOperationException` 使这条路径无法可靠识别 740，导致没有 UAC、
没有真正启动 WCHISP。当前 `runOfficialCommand()` 在启动前只根据 Studio 权限选择一次
`DIRECT_WORKER` 或 `RUNAS_WORKER`，随后只调用一次 operation-scoped capture worker：管理员
直接启动，非管理员在明确开始烧录时使用同一 WCHISP、CONFIG、HEX 和参数通过 RunAs 弹出一次
UAC。旧的 direct-first/740 重试不再是生产策略；既有 stdout/stderr/console 捕获、终态、
取消、超时和进程所有权路径保留，检测路径仍不请求 UAC。

RunAs 包装器将 Windows 1223 映射为 `UAC_CANCELLED`，结果解析继续给出“用户取消管理员授权”
的提示且不自动重试；`elevationUsed` 现在按实际 worker 模式记录，直接 worker 为 NO，RunAs
worker 为 YES。未修改固件、WCHISP CONFIG/命令参数、FirmwareUpdateService、BLE/USB、烧录后
reconnect 或 `0x9F` 回读路径。

本轮自动验证（使用工作区 `.tools` 中的 JDK 17 和 Maven 3.9.16）：

* WCHISP 定向测试：66 tests, 0 failures, 0 errors, 0 skipped；其中
  `WindowsWchIspFlasherTest` 21 项、`WchIspResultParserTest` 13 项、`WchIspRunnerTest`
  7 项、`OfficialWchIspAdapterTest` 8 项和 `FirmwareUpdateServiceTest` 17 项通过。
* `mvn clean test`：323 tests, 0 failures, 0 errors, 0 skipped。
* `mvn clean package`：`BUILD SUCCESS`，323 tests 通过，`RELEASE_ARTIFACT_CONTENTS=OK`。
* Windows PowerShell 5.1 与 PowerShell 7：本项目 12 个嵌入式 `.ps1` 文件均解析为 0 errors。
* `git diff --check`：通过。

以上是代码、脚本和自动化证据；本轮未执行真实 UAC 接受/取消交互、真实 WCHISP、USB ISP、
烧录、post-flash reconnect、`0x9F` 真机回读、签名安装包或干净 VM 验证。普通用户一次 UAC
烧录、管理员 Studio 免 UAC 烧录和取消后的真实 UI 终态仍需真机验证；旧章节中关于 740 后
重试的描述保留为历史记录，以本节当前启动策略为准。

## 37. Prepared WCHISP flash sequencing closeout (2026-09-19)

本轮代码提交为 `ad3d74e`。根因是第 3 步 ISP 检测与第 4 步显式烧录没有共享准备会话：
检测成功后，维护页又构造新的 `FirmwareUpdateRequest` 调用 `start(request)`，从而重复
preflight、HEX/runtime/CONFIG 准备和设备检测。设备在重复检测窗口离开 ISP 后，第二条路径
得到 `ISP_PRESENT=NO`，因此没有进入真正的 WCHISP 下载。

当前生产调用链为：

```text
正常模式读取 0x9F/选择 HEX
  -> prepareFlash(request)（异步；只做一次校验、runtime、CONFIG 和 command 准备）
  -> 进入 ISP
  -> diagnose(prepared)（同一会话的一次快速检测，成功后 ARMED）
  -> 用户点击开始烧录
  -> startPrepared(prepared)
  -> runPreparedOfficialOperation
  -> flashPrepared(session)
  -> 一个 operation-scoped WCHISP capture worker
  -> owned process 退出确认
  -> 以烧录前 transport baseline 和 flash completion time 等待新 session
  -> 0x9F 版本/协议/能力回读
```

`DeviceMaintenancePane` 不再在第 4 步调用普通 `start(request)`；准备会话在重新选择
固件、版本刷新、风险选项变化、窗口关闭和终态时失效并释放。准备和 ISP 检测不启动
WCHISP、不申请 UAC、不启动驻留或预热 worker。既有启动权限策略没有改变：管理员 Studio
使用 `DIRECT_WORKER` 且 `ELEVATION_USED=NO`，普通 Studio 在明确点击后使用一次
`RUNAS_WORKER` 且 `ELEVATION_USED=YES`；1223 仍映射为用户取消管理员授权，不自动重试。

本轮涉及的生产类和测试类为 `DeviceMaintenancePane`、`FirmwareUpdateService`、
`PreparedFlashSession`、`DefaultOfficialWchIspAdapter`、`FirmwarePostVerifier`、
`FirmwareUpdateServiceTest` 和 `OfficialWchIspAdapterTest`。prepared 诊断/烧录证据补充
`PREPARATION_COMPLETED_AT`、`ISP_DETECTED_AT`、`FLASH_CLICK_AT`、`LAUNCH_REQUEST_AT`、
`LAUNCH_MODE`、process start/exit，以及 post-flash baseline/verified transport session。
WCHISP 真正退出后才按原流程释放操作并进入实际终态；没有新增强杀、PID 猜测或全局扫描。

自动验证结果（均使用工作区 `.tools` 的 JDK 17 和 Maven 3.9.16）：

* prepared/WCHISP/post-flash 定向测试：40 tests, 0 failures, 0 errors, 0 skipped；
* `mvn clean test`：323 tests, 0 failures, 0 errors, 0 skipped；
* `mvn clean package`：`BUILD SUCCESS`，323 tests 通过，`RELEASE_ARTIFACT_CONTENTS=OK`；
* PowerShell 7 和 Windows PowerShell 5.1：全部 16 个仓库 `.ps1` 文件解析通过；
* `Test-WindowsReleaseConfiguration.ps1`：PowerShell 7/5.1 均返回 `OK`；
* `git diff --check`：通过。

固件仍为只读事实：仓库 `fix/1.4.8-shutdown-led` 的源码 HEAD 和 1.4.8 provenance
`sourceCommit` 都是 `cf4b7d20d2d68014161375a6dd9a9d5aa83a06d8`；provenance 的真实字段
为 `1.4.8`、`AhaKey-X1`、protocol `3.2`、capabilityMask `0x7FF`、`sourceTreeClean=true`。
`artifacts/AhaKey-X1-firmware-1.4.8-ch582.hex` 与同名 provenance 均存在，但两者都未被
Git track。源码与 provenance 一致只表示来源记录匹配，不表示 HEX/provenance 已提交、已
正式发布、已执行 WCHISP 或已完成真机验证。本轮未修改固件源码、HEX、provenance 或协议。

本轮未执行普通用户 UAC 接受/取消、管理员 Studio 实机、USB ISP、真实 HEX 烧录、烧录后
设备退出 ISP、重连、0x9F 回读、签名安装包或干净 VM 验证；代码和自动测试完成仍不等于
真机烧录完成。完整 Maven JAR 已由本轮 `clean package` 生成并通过 artifact gate；
`target/complete-run-1.5.3/app` 已重新生成并校验与该 JAR 的 SHA-256 一致
（`C8E69DC6F3862A16A41A35325E0EE18EACFD05E3DC2AF355E8E693327F60E063`），随后使用该
运行目录的当前 JDK 和显式 JavaFX module-path 启动 Studio，未自动执行烧录。运行目录中的
Java 类来自本轮完整 Maven JAR，没有旧 Java class overlay；WCHISP 可执行文件/DLL 及
其他非 Java 运行资产仅作为本机已有的非 Java 发布输入复用。后续真机测试继续使用该
运行目录。

## 38. WCHISP binary CONFIG production correction (2026-09-19)

> **历史结论，已被第 39 节更正并 supersede。** 本节保留当时从单次 `Code=3` 失败推导
> 二进制 CONFIG 的排查过程，不再代表当前 CLI 合同；不得据此把二进制 `.WCH` 传给 `-c`。

真实硬件测试证明第 37 节的 prepared 时序与 RunAs 已经到达厂商进程并识别 CH582 UID，
但生产 `DefaultOfficialWchIspAdapter` 仍用 `WchIspConfig.forCh582()` 写出 592 字节 UTF-8
`flash-config.ini`。WCHISP 的“配置文件不存在”是对不可接受配置的通用提示；现场文件实际
存在，控制台明确返回 `Code=3 / The configuration file failed`，因此失败点不是 UAC、
ISP presence、HEX 路径或进程启动，而是 `-c` 输入格式。原 adapter 测试只断言文本中有
`MCUName=CH582`，错误地把非厂商二进制格式固化成了通过条件。

本轮最小修复只改 production adapter 的配置准备：prepared 入口和兼容单次入口从同一
`RuntimeBundle.binaryConfig()` 读取已经过 runtime contract 验证的 66841 字节
`CONFIG_CH57X59X.WCH`，先检查布局，复制到操作目录后只用 `WchIspConfigLayout` 修改
CH582 slot 0，再次解析并核对实际 HEX 绝对路径。runtime 原配置和其他四个路径槽以及槽外
全部字节保持不变；WCHISP 命令改为 `-c <operation>/CONFIG_CH57X59X.WCH -o download -f
<hex>`。没有修改 RunAs 选择、prepared session、ISP 检测、一次点击、取消边界、终态捕获、
reconnect、`0x9F` post-verify、固件、协议或产品 SHA-256 约束。

自动验证：WCHISP/prepared 定向测试 46 项通过；`mvn clean test` 和 `mvn clean package`
均为 323 tests、0 failures、0 errors、0 skipped，package 返回
`RELEASE_ARTIFACT_CONTENTS=OK`。正式 release staging 同时通过完整 Maven JAR、Sherpa native、
模型、BLE driver、WCHISP privacy、1.4.8 HEX/provenance 输入门禁。重新生成的完整 app-image
中 Maven JAR 与运行 JAR 的 SHA-256 均为
`ECFAA5501C5889BA94BB775474605C85C6C566CB8F051292F29FA7FA226A8B6C`；可见客户端窗口已经
启动并加载 `sherpa-onnx-jni.dll`、`onnxruntime.dll` 和
`onnxruntime_providers_shared.dll`。自动测试和启动验证仍不能替代真实 WCHISP 0%～100%、
设备重连和 1.4.8 `0x9F` 回读；这些项目继续标记 pending。

## 39. WCHISP CLI text CONFIG correction (2026-09-19)

本节 **supersedes 第 38 节的二进制 CLI CONFIG 结论**。真实 WCHISP 3.9 命令行下载接口
的 `-c` 参数需要 UTF-8 文本 `flash-config.ini`；66841 字节
`CONFIG_CH57X59X.WCH` 是 runtime/GUI 基础配置，不是该 CLI 参数的替代品。

失败 operation `7ce38138-273d-46e9-9560-038c72040bbe` 已证明 UAC 成功，且
`PROCESS_STARTED=YES`、`LAUNCH_MODE=RUNAS_WORKER`，WCHISP 子进程实际启动约 77ms 后
返回 `Code=2 / Fail to get parameters from cfg file`；没有读取到 Device UID，也没有进入
Programming。该次命令的 `-c` 指向操作目录中的二进制 `CONFIG_CH57X59X.WCH`，因此直接
证据否定了第 38 节将二进制 `.WCH` 用作 CLI `-c` 输入的结论。

真实成功记录 `1e7ba4af-f857-4584-86a6-7743397502a9`、
`a23c0fbf-61c0-4419-8e25-9ec779498950`、
`86a7bebb-08e0-4768-bd73-2cb3928118df` 和
`b7913b0f-c7dd-4438-a463-db4b85cec8f7` 均使用
`-c <operation>/flash-config.ini -o download -f <selected hex>`，且以与此前 592 字节
`flash-config.ini` 相同的内容完成 `Device UID -> Ready programming -> Programming
0%~100% -> Finished / Code=0 / Message=Succeed`。因此此前的 `Code=3` 不能归因于文本
INI 格式。

当前 production adapter 的 prepared 与兼容单次入口均在 operation 目录以 UTF-8 写入
`WchIspConfig.forCh582(normalizedHex)`，并保持下载命令为
`-c <flash-config.ini> -o download -f <selected hex>`。runtime 内的二进制
`CONFIG_CH57X59X.WCH`、`WchIspConfigLayout` 及相关 runtime/发布/legacy 校验代码继续保留，
但 production adapter 不再为 CLI `-c` 复制、patch 或传入二进制 `.WCH`。RunAs/UAC、
prepared session、ISP 检测、显式开始、console 捕获、终态、取消/进程所有权、重连与
`0x9F` post-verify 均未改变。

本轮实际自动验证使用工作区 JDK 17 与 Maven 3.9.16：WCHISP 定向回归为 66 tests、
0 failures、0 errors、0 skipped；`mvn clean test` 和 `mvn clean package` 均为
323 tests、0 failures、0 errors、0 skipped，package 返回
`RELEASE_ARTIFACT_CONTENTS=OK`；`git diff --check` 通过。重新生成的完整 app-image 位于
`target/complete-run-1.5.3/AhaKeyStudio`，包含四个语音模型、三份 Sherpa/ONNX native DLL、
WCHISP runtime、BLE driver 以及 Firmware 1.4.8 HEX/provenance。当前 Maven JAR 与
app-image JAR 的 SHA-256 均为
`6850ABD319C597D12EA0D37F9D4D9B788218B57CB13D5BA67AAEFA42C75FAD3A`。客户端窗口已从该
app-image 启动，未自动执行烧录。

以上仅为代码、自动测试、发布输入、app-image 和启动证据；修复后的客户端仍需重新执行
真实 WCHISP 烧录、Programming 0%~100%、设备重连和 Firmware 1.4.8 `0x9F` 回读，状态
保持 **pending**。本轮不填写 commit hash，也不把既有成功记录冒充为本次修复后的真机成功。

## 40. WCHISP flash completion boundary product decision (2026-09-19)

本节 **supersedes 第 29、30、37 节以及其他历史章节中“只有 post-flash reconnect / `0x9F`
回读通过后才能进入 `SUCCESS`”的当前结论**。历史实现和验证过程继续保留用于追溯，但不再
代表当前产品语义。

当前“固件烧录完成”的唯一完成边界是 WCHISP 返回完整且严格的
`Finished + Code=0 + Message=Succeed`，并且本操作拥有的厂商进程已经退出。确认该终态后，
`FirmwareUpdateService` 立即以 `FirmwareUpdateState.SUCCESS`、`error=null` 完成本次操作并
释放 single-flight。厂商进程 exit code 100 不能覆盖该完整成功终态；相反，进度 100%、单独
的进程 exit code 0、模糊文本或不完整输出均不能构成成功。取消、超时、UAC 取消、进程启动
失败、进程归属不完整、明确失败状态和非零 vendor `Code` 继续 fail closed。

烧录成功路径不再进入 `WAITING_RECONNECT` / `VERIFYING`，也不自动调用
`FirmwarePostVerifier.awaitReconnect()` 或 `FirmwarePostVerifier.verify()`。未重连、未读取到
`0x9F`、后续手工回读版本不同，或用户在成功后关闭/隐藏固件管理窗口，都不会把已经记录的
WCHISP 成功结果改写为 `FAILED` 或 `CANCELLED`。`FirmwarePostVerifier`、`0x9F` 能力查询、
transport session/freshness 及其测试基础设施继续保留，可供其他功能或未来的手工验证流程
复用，但不再阻塞或推翻本次烧录成功。

维护页在成功后明确提示“固件烧录完成，请退出 ISP 并以普通模式重新连接设备。”；用户随后
自行退出 ISP、正常重新连接并检查固件版本。本次流程不自动读取设备版本，因此成功状态和
提示不得声称已经通过设备回读校验，也不得声称已经确认设备实际运行的版本。现有真实成功
记录中完整的 WCHISP 终态是本次产品决策依据；它们不等于本轮修改后已经完成真机复测。

本轮没有修改固件源码、HEX、协议、BLE/USB、RunAs/UAC、prepared session、ISP 检测、
WCHISP `-c/-o/-f` 参数、UTF-8 `flash-config.ini`、owned-process 等待或 FLASHING 不可取消
边界。修复后仍需真机重新执行 WCHISP 烧录，并由用户退出 ISP、正常重连和手工检查 Firmware
1.4.8；这些项目保持 **pending**。本轮不填写 commit hash。

本轮实际自动验证：FirmwareUpdateService、WCHISP parser/adapter 与维护页定向测试共
46 tests，0 failures、0 errors、0 skipped；`mvn clean test` 为 327 tests，0 failures、
0 errors、0 skipped；`mvn clean package` 为 327 tests，0 failures、0 errors、0 skipped，
并返回 `RELEASE_ARTIFACT_CONTENTS=OK`；`git diff --check` 通过。上述结果不包含真机烧录、
用户重连或设备版本手工检查。

## 41. Verified USB preference and complete AhaType account flow (2026-09-20)

本节记录 Windows Java 客户端在既有 transport session、审批 freshness、语音 worker 和
生命周期边界上的两项最小收口；不修改固件、协议、WCHISP、审批服务、Hook、GIF/OLED、
灯效或任务协议。

USB 继续是首选 transport。初次连接仍先尝试 USB；已经通过 BLE 连接时，状态轮询也会探测
后来插入的 USB。USB 只作为 candidate 打开，验证期间保留当前 BLE socket、reader 和 session，
且不发布断开 UI。只有 candidate 收到其自身 receiver 的新鲜、有效设备状态后，才创建新的
active transport session 并切到 USB；验证超时或失败只关闭 candidate，原 BLE 状态和审批
会话不受影响。USB 拔出时，客户端为保留的 BLE receiver 创建新的 active session，重新查询
当前 BLE 状态后恢复使用；旧 BLE/USB callback、延迟命令响应和旧审批状态均不能跨 session
满足新请求。主动断开和应用退出继续抑制自动迁移。immutable USB session、普通
`waitForResponse` token、状态接收单调时间和审批 freshness 门禁均保留。

AhaType 顶部开关在本地语音已就绪但账号未登录或 token 过期时保持关闭，并由 TopBar 直接
打开既有“云端账号 · AhaType”窗口；本地模型未就绪时只显示本地语音问题。“更多”中的账号
入口继续保留。登录、注册和 `/api/v1/auth/users/me` 分别保存 `user`、`quota`、`policy` 与
`token_valid_until`，兼容 snake_case/camelCase；手机号始终保存，密码仍仅在勾选记住密码
时保存，注册响应含 token 时自动登录，迟到响应继续按 token ownership 丢弃。

账号窗口首次以 520×400 打开，重渲染不会缩小用户已经调整过的窗口；它按 policy 显示启用的
日/周/月额度与使用量，并提供刷新、微信充值、兑换码和退出。
充值套餐只取自 `policy.recharge_prices_fen`；客户端调用
`POST /api/v1/payment/wechat/native` 创建订单，以轻量 ZXing 编码器本地显示服务端
`code_url`/`h5_url` 二维码，再轮询 `GET /api/v1/payment/wechat/order-status`。支付成功后
停止当前订单轮询、刷新 `/api/v1/auth/users/me` 并更新额度；失败和超时给出明确提示，关闭窗口
或发起新订单会递增订单 generation，旧结果不能关闭或更新新窗口。兑换码严格调用
`POST /api/v1/coupon/redeem`，body 为 `{"code":"..."}`，成功后刷新账号。

云端文本处理继续在独立 worker 中执行并只交付一次最终文本。登录失效、额度不足、网络/服务
异常和未知 JSON 分别给出可操作状态，但所有失败都返回原识别文本；不增加成功弹窗，也不在
日志中记录 token、密码、手机号、完整识别文本或二维码内容。顶部不恢复“日 0/0 · 周 0/0”。

本轮定向回归覆盖 BLE→USB 成功迁移、candidate 失败保留 BLE、USB 拔出回退、跨 session
响应隔离、主动断开/退出抑制迁移，以及 AhaType 登录/注册/过期、完整资料解析、支付订单成功/
失败/超时/关闭、兑换码、分类失败回退原文和最终文本单次注入，均通过；BLE 迁移用例另连续运行
3 次以验证异步边界。本次资料路径与窗口尺寸定向回归为 12 tests、0 failures、0 errors、
0 skipped；`mvn clean test` 与 `mvn clean package` 均为 342 tests、0 failures、
0 errors、0 skipped，package 返回 `RELEASE_ARTIFACT_CONTENTS=OK`；`git diff --check` 通过。

上述自动结果不代替真实环境验证。USB/BLE 热插拔、真实审批状态、真实账号、微信沙箱/实付、
兑换码、麦克风和最终键盘注入仍需 Windows 真机/真实服务人工验证，当前均保持 **pending**。

## PR #68 conflict resolution against eternal-dev (2026-09-20)

Merged upstream `a878f63` without replacing the primary workspace.
Retained upstream verified-USB preference, real AhaType/account behavior and
prepared WCHISP session/completion rules, together with Russian UI and local
shortcut/save fixes. Updated maintenance messages do not claim device readback.
Maven package: 354 tests, zero failures/errors/skips, release contents OK.
MSBuild Release and BLE localization regression passed.

## BLE legacy physical-status forwarding (2026-09-19)

`TcpServer.OnBleNotify` cached the legacy 13-byte `AA BB 00 ... CC DD`
response and returned before broadcasting it. Java therefore saw `0x82`
link metadata but never the `0x81` physical response, eventually entering
`TIMED_OUT_UNRESOLVED` and rebuilding the transport. The bridge now keeps
its cache update and forwards the original frame through the existing
`0x81` path. Legacy firmware status already parses correctly in Java;
`0x98`/`0x9F` support is independent and is not inferred from version 1.0.
`0x82`/cached `0x83` still cannot establish physical approval freshness.
Recovery, timing/session gates and USB semantics have not been weakened.

Added raw TCP/payload, parsed physical status, write/arrival timestamp,
freshness decision and recovery-reason diagnostics. Bridge regression
compiles production TCP/protocol code with hardware doubles and uses a
real loopback socket: the old implementation times out on legacy status;
the fixed implementation passes legacy/extended status, query routing,
cached metadata and command-response checks. Two Java regressions cover
firmware 1.0 status across separate AUTO/MANUAL queries and invalid/ACK
frames not satisfying freshness. Full protocol trace, formats and exact
build commands: [windows-ble-physical-status.md](windows-ble-physical-status.md).

Validation: Maven full suite **302 tests, 1 failure, 0 errors, 0 skipped**.
The unrelated, unchanged `InspectorPaneVoiceActionChoicesTest:46` searches
source text for LF while the checkout uses CRLF (confirmed read-only).
Focused protocol/BLE/freshness/task/USB package run **47/0/0/0**, with
`BUILD SUCCESS` and `RELEASE_ARTIFACT_CONTENTS=OK`. Bridge regression PASS;
MSBuild Release rebuild succeeded to `bin/Release-physical-status/` because
the running original EXE locks `bin/Release/`. Initial Maven dependency
download hit a transient TLS failure; `clean` hit a locked runtime library,
so successful packaging used `package`. `git diff --check` passed.
No firmware flashing, localization or voice changes. Running applications
were not restarted/replaced; USB/BLE hardware regression remains pending.

2026-09-19 live follow-up supersedes that last pending status for this BLE
physical-status fix: after the user stopped applications, the normal Release
bridge was rebuilt and launched; Java package and the 47 focused tests passed
again. After the user unplugged USB, the ordinary visible Java client connected
over BLE. During 11:11:42–11:15:32 Asia/Shanghai it maintained one TCP connection,
accepted five fresh physical status responses and recorded zero physical
timeouts/recovery/rebuild events. A separate read-only probe received 20/20
physical replies in 17–131 ms. Actual status was firmware 1.0, battery 100,
signal 50, mode 2, switch 0. The original reconnect loop is hardware-verified
fixed; switch transitions and broader USB regression were not exercised.

Remaining legacy compatibility issue: real `0x98` and `0x9F` replies are empty
success ACKs (`AA BB 98/9F 00 CC DD`), not the task-mode/capability payloads
expected by Java. Repeated 15-second task-mode waits delay physical polling
through the shared transaction lock; they did not trigger transport recovery.
This separate retry/capability behavior is documented but unchanged. No
firmware was flashed. The GUI client and rebuilt bridge were left running.

Independent PR checkout verification: the documented focused Java package
run passed 47 tests with no failures/errors/skips and release contents OK.
The C# loopback regression passed and MSBuild `/restore /p:Configuration=Release`
rebuilt the normal Release bridge successfully. No hardware interaction was
needed for these PR preparation checks.

## PR #66 conflict resolution against eternal-dev (2026-09-20)

Merged upstream `a878f63` without replacing the primary workspace.
The physical-status log now shares upstream acceptedSequence and retains
lastStatusUpdateNanos plus the receiver/session-bound transport snapshot.
Maven package: 344 tests, zero failures/errors/skips, release contents OK.
MSBuild Release and the bridge physical-status loopback regression passed.
Source-inspection tests normalize CRLF before multiline matching; test runs use
separate temporary directories to avoid shared GIF extraction conflicts.
No application installation, firmware flashing, or physical-device test was performed.

## PR #68 combined validation after PR #66 merge (2026-09-21)

Merged upstream `eternal-dev` at `9b1fb291f82533df61c93e9f0d39a7e815b0ccca`
into `feat/windows-russian-ui` in its dedicated checkout. Resolved all three
conflicts: keep localized bridge status logging while forwarding the original
physical response (no early return), retain localized inspector assertions and
CRLF normalization, and preserve both branches' stabilization evidence.

Combined validation on the merged tree:

- Maven `clean package`, using a checkout-specific `java.io.tmpdir`: **356 tests,
  0 failures, 0 errors, 0 skipped**, `RELEASE_ARTIFACT_CONTENTS=OK`.
- MSBuild `/restore /t:Rebuild /p:Configuration=Release /p:Platform=AnyCPU`: PASS.
- `BLE_tcp_bridge/tests/Test-PhysicalStatus.ps1`: PASS (query routing, legacy
  and extended forwarding, cached metadata, command responses).
- `BLE_tcp_bridge/tests/Test-Localization.ps1`: PASS (catalogs, placeholders,
  language preference priority, fallback).
- JavaFX `ShortcutEditorUiSmoke`, with `AHAKEY_STUDIO_SIMULATE_BLE=1` and an
  isolated draft: PASS (delete, clear, modifier order, local save, incomplete
  shortcut validation, toolbar at 1024/1280). The hook listener logged that
  port 8765 was already occupied; this UI smoke does not validate hook serving.
  The existing listener was left untouched.
- `git diff --check`: PASS.

The primary checkout and running applications were preserved. No installation,
firmware flashing, or physical-device testing was performed for this merge.

## 42. Unified client: optional local voice, lite layout (2026-10-23)

本节 supersedes 第 26 节中“安装包内置模型与 Sherpa DLL”和第 22/25 节中“短按不能使用
本地语音”的描述；这些章节保留为历史记录。`main` 上的轻量版 `ahakeyconfig-win-java`、完整版
`ahakeyconfig-win-model-java` 与 `eternal-dev` 合并为一个客户端，以 eternal-dev 代码为基础，
页面布局以轻量版为准。

**默认形态 = 轻量版。** 新安装不带模型、不带 Sherpa DLL、不显示 AhaType。顶部栏恢复轻量版的
单行布局；AhaType 和语音控件固定在“BLE驱动”之后，仅在本地语音可用时显示。“更多”菜单与设备信息
窗口保留轻量版原有项目和顺序，新增项放在其后；灯条页先亮度、AI 状态灯效，任务灯效模式放最后。

**本地语音（可选）。** 在“更多 → 设备信息 · 设置”的“本地语音（可选）”卡片中开启：客户端读取
`https://ahakey.com/local-voice/manifest.json`（schema 1；`AHAKEY_LOCAL_VOICE_MANIFEST_URL`
或 `-Dahakey.localVoice.manifestUrl` 可指向测试服务器，仅允许 HTTPS 或本机 HTTP），只接受
`models/encoder.int8.onnx`、`decoder.int8.onnx`、`tokens.txt`、可选 `silero_vad.onnx` 以及
`native/win-x64/onnxruntime.dll`、`sherpa-onnx-jni.dll`、可选 `onnxruntime_providers_shared.dll`。
每个文件校验大小和 SHA-256，先下载到 `%LOCALAPPDATA%\AhaKeyStudio\local-voice\staging`（可断点续传、
可取消），全部通过后才移入 `packs\<packId>` 并最后写 `installed.json`。可用 =
`~/.ahakey/local-voice.json` 中 `enabled=true` 且安装记录完整；变为可用时后台加载
VoiceInputManager，不需要重启。关闭可选择保留或删除模型；进程仍占用的 DLL 在下次启动时清理，同一
进程内重新安装时按文件合并（内容一致的保留）。`LibraryLoader` 加载后把 `sherpa_onnx.native.path`
指向实际目录；安装包不再传该参数。`model.enabled=false` 仅作开发用强制关闭开关。发布方用
`New-LocalVoicePack.ps1` 生成文件和 manifest 并上传到 ahakey.com。

**K1 语音键。** 短按、长按分别选择动作：自定义快捷键（默认 Win+H）、AhaKey 本地语音、禁用。
短按本地语音为切换模式（按一下开始、再按一下结束，超过 60 秒自动停止，避免忘记关闭后持续注入
文字）；长按为按住说话；切换录音中任意一次按键都会结束录音。每种触发方式可单独选择识别结果是否经
AhaType 云端整理（还需顶部开启 AhaType 并登录）。识别结果可输出繁体（OpenCC，来自完整版）。
草稿新增 `voiceSchema=2`、`voiceShortAhaType`、`voiceLongAhaType`；无 `voiceSchema` 的旧草稿中
短按 `AHAKEY_VOICE` 仍迁移为 Win+H。默认长按改为 Win+H；首次开启本地语音且两个触发均为默认值时，
长按自动改为本地按住说话。K1 面板与轻量版一致，含“模拟按一次 Key1 / 模拟长按 3 秒”，走与物理
F18 相同的路由。

**保存前预览（来自完整版）。** 写入键盘前列出 4 模式 × K2–K4 共 12 个绑定供确认（K1 只保存在
电脑上，不写入键盘）；取消则改动保留在本地。完整版的保存后回读校验未移植：它用 `0x97/0x98` 读按键，
而官方固件中 `0x97` 是语音键配置，可能误改设备设置；需要固件先提供按键读取命令。

验证：`mvn clean test` 382 tests、0 failures、1 skipped（无 pwsh 7）；`mvn clean package`
`RELEASE_ARTIFACT_CONTENTS=OK`。Windows 实机（无键盘）验证：默认形态与轻量版逐页截图对比；
本地 HTTP 服务器提供真实 Paraformer 模型包，开启 → 下载 → 校验 → 加载 Sherpa 成功；关闭保留/再开启
不重新下载；关闭删除/同进程再开启成功；启动语音输入、模拟长按/短按录音；官方 `test_wavs` 识别与
繁体转换正确。键盘真机、真实麦克风注入、AhaType 账号、保存预览写入设备仍待真机验证。

## 43. Guard legacy 0x93-0x9D commands against newer firmware (2026-10-23)

新一代固件（`win-zxy-harness` 适配的 CP4C，`0x9F` 回 ASCII catalog key，如
`x1-c582-hw1-p1-1.0.0-r001`）把 `0x97`–`0x9A` 用作侧拨、运行态模式、多运行态快照、兼容确认，
与本客户端的语音键、任务灯模式、槽位更新、心跳含义不同。本客户端在合入新固件支持之前，按连接识别：

- `0x9F` 回 catalog key → 本连接内不发送 `0x93`–`0x9D`（`0x95` 待机两代含义相同，不拦），
  `queryDeviceCapabilities()` 返回 null，不再把 key 文本解析成假版本号；任务灯只提示一次“新一代固件
  暂不支持”，不重试、不发心跳；按键保存仍由 `requireStabilizedDeviceContract()` 拦截。
- `0x9F` 回二进制能力记录、不回或超时 → 视为旧固件，行为与之前相同（含 1.4.3–1.4.6，以及不回 `0x9F` 的官方 v1.1.0）。超时结果在本连接内记住，后续命令不再重复等待 15 秒。

新固件的完整支持在阶段三从 `win-zxy-harness` 移植。验证：`mvn clean package` 386 tests、0 failures、
1 skipped，`RELEASE_ARTIFACT_CONTENTS=OK`；新增 `BleManagerFirmwareGenerationTest` 用假 USB 设备覆盖
新固件（两种帧格式）与旧固件两种情况。

## 44. Real keyboard check over USB, older firmware (2026-10-23)

Keyboard connected over USB; its firmware does not answer `0x9F` (like official v1.1.0) and rejects
`0x98`/`0x99` (no task lights). Found and fixed on `win-java-unified`:

- **Wrong HID interface.** Windows listed `mi_00&col02` (consumer control) before `mi_01`; the client opened
  it and every write failed. Only `mi_01` is used now (same as `win-zxy-harness`).
- **Reconnect loop.** The status reply sometimes arrived before the HID write call returned and was rejected as
  older than the query; the poll timed out and the client rebuilt the connection 8 times in 2.5 minutes.
  The query time is now taken when the write starts. After the fix: 0 recoveries in 150 s.
- **Task lights.** A `0x98` rejection turns task lights off for the connection with one notice instead of
  retrying every tick; finished tasks no longer send `0x99` while task lights are off.
- **`0x9F` timeouts.** One 15 s probe per connection. Standby, version read and update check answer at once
  afterwards: "当前固件不支持安全待机协议，请先更新固件" and "固件较早，读不到版本号…".
- Because the version is unknown, desktop F18 routing (needs ≥ 1.4.8) stays off on this firmware, so the
  physical K1 does whatever the firmware does by itself.

Verification: `mvn clean package` 391 tests, 0 failures, 1 skipped, `RELEASE_ARTIFACT_CONTENTS=OK`; on the
keyboard: connect, status (USB power, lever auto-approve), device dialog, Hook status, standby and version pages.
No configuration was written to the keyboard.

## 45. AhaType master switch and modifier-only K1 shortcuts (2026-10-23)

- **AhaType 总开关。** 顶栏只保留 AhaType 状态和一个开关（开关在“AhaType 开启/关闭”标题右侧），不再有
  “启动语音输入”按钮和“语音未就绪”标签。打开时：未下载本地语音则先弹窗说明功能、约 260 MB 下载和云端整理，
  用户确认后才下载；已下载则直接启用，语音输入随开关自动启动，并开启 AhaType 云端整理。关闭时停止语音、
  关闭云端整理，模型保留。下载、就绪、运行和失败状态显示在开关第二行。
- **BLE 驱动入口移到连接状态块。** 顶栏不再有“BLE驱动”按钮。点击第一个状态块（已连接/未连接）打开或置前
  `BLE_tcp_driver.exe`，长按 5 秒停止当前精确路径的自有/接管实例，行为与原按钮相同（`setupBleButtonLongPress`）。
- **左侧状态块加彩色圆点。** 与右侧状态一致，每块标题前有圆点：连接（绿 已连接 / 橙 扫描中 / 红 未连接）、
  电量（绿 USB 或 >50% / 橙 21–50% / 红 ≤20% / 灰 未连接或读取中）、拨杆（薄荷 自动批准 / 靛蓝 手动 / 灰 未连接）。
- **编辑配置 / 保存配置按钮移到编辑区。** 顶栏不再有该按钮，只保留“键盘控制中 / 配置编辑中”状态。按钮在右侧
  编辑区标题行右端（K1–K4、灯条、OLED、拨杆每个模块都有），行为不变：未编辑时进入编辑，编辑中写入键盘，
  写入时显示进度并禁用（`InspectorPane.createConfigModeButton`）。


## 46. PR #179 review corrections (2026-10-24)

This section supersedes earlier descriptions that treat `token_valid_until` as login expiry.
The field represents the AhaType service entitlement. An expired service period stops cloud
text processing and retains the original transcript, while the login token remains available
for profile refresh, coupon redemption, renewal orders and payment-status queries. JWT `exp`
and server HTTP/business 401 responses determine login expiry. JWT/`expires_in` values are no
longer copied into the service-entitlement field; subscription failures do not clear login.

Local voice download callbacks now belong to their captured operation. Cancel/disable invalidates
that operation before changing UI state; queued progress, failure and completion cannot overwrite
a newer operation or turn voice back on. Cancellation is checked while waiting for HTTP headers,
and streamed response bodies have a cancellation watcher and total body deadline because the
HttpClient header timeout does not bound `InputStream.read`. Cancellation retains partial files;
retry resumes them, including verification/reuse when the entire file was received before cancel.

The packaged JAR derives its runtime Class-Path from Maven dependencies, retaining the explicit
system-scope Sherpa API. A package-phase isolated classloader check invokes traditional-Chinese
conversion using the manifest alone and checks every shipped dependency. This covers OpenCC and
its transitive libraries, which ordinary Maven tests previously supplied implicitly. WCHISP's chip
database is required by the artifact gate only when licensed WCHISP is selected for packaging;
`-PrepareOnly` without that option no longer fails the optional-vendor gate.

Windows CI now runs the unfiltered `mvn -B -q clean package` and release-configuration check on
Windows/JDK 17. Local review validation used macOS/JDK 23 with Java 17 source/target: the portable
selection passed **380 tests, 0 failures, 0 errors, 1 Windows-only skip**, built the full JAR,
and the isolated artifact check returned `PACKAGED_RUNTIME_CLASSPATH=OK`. The unfiltered local
attempt was **402 tests, 1 failure, 22 errors, 1 skip**: PowerShell/SystemRoot-dependent tests
cannot execute on macOS; the firmware compatibility timeout also reproduces on the unchanged PR
baseline, and the occupied-port test depends on Windows socket binding behavior. The portable
command excluded these platform tests explicitly and skipped the PowerShell package invocation.
No Windows-only test was removed; the read-only-DLL deletion test now declares its Windows OS
requirement. Windows CI/full packaging, installer execution and real device verification remain
separate from the successful local portable checks. No firmware or device configuration was written.


## 47. Synthetic firmware process ownership in CI (2026-11-03)

CI run 41641836395 failed two `FirmwareUpdateServiceTest` futures at their existing
five-second test deadline. Windows production sources were identical to the preceding
passing run; no Windows device or approval behavior is changed here.

The synthetic completed backends used the compatibility `WchIspProcessResult`
constructor, which treats a positive diagnostic PID as an owned live process.
`FirmwareUpdateService.awaitOwnedProcessExit` correctly waits for owned processes
before releasing single-flight. A fake PID can therefore accidentally reference a
real host process. The fixture was not isolated from the machine running the test.

A new test drives the real service with the current JVM's PID as the fake diagnostic
PID. Before the fixture correction its future timed out deterministically; after the
correction the same service completed. Synthetic completed backends now explicitly
supply an empty `ownedProcessIds` list, including the prepared-session backend.
The diagnostic-only cases that assert preservation of explicit ownership metadata
remain unchanged. The production process ownership gate, success rules, UAC,
cancellation, command arguments and all production sources are unchanged.

Local Java 17/macOS targeted validation: `FirmwareUpdateServiceTest` passes 20 tests,
including the two CI failures and the new collision regression. This proves the
conditional fixture defect and its correction; without a Windows thread dump it does
not establish that both original CI timeouts had this unique cause. Full Windows CI
and packaging must still pass, and this is not Windows hardware or installer UAT.
The installed Mac candidate remains build539; this test-only change requires no new
Mac package or keyboard writes.

Final local focused run used cached/offline Maven on macOS/Java 17 and temporary
idle-sleep prevention: 20 tests, zero failures/errors/skips, 0.368 seconds. An
intervening local run had a different five-second future timeout while the host
load was high; that result is retained as unresolved timing evidence, not erased
by the green run. No existing test deadlines were expanded. The new collision
regression uses the same five-second async budget as neighboring success tests.

Full post-fix Windows test/package and release-configuration checks passed in
[CI 41648558493](https://github.com/AhakeyAI/desktop/actions/runs/41648558493); macOS and TypeScript jobs also passed.
This closes the automated CI recheck for this fixture correction, not Windows
hardware/installer UAT or the retained high-load timing observation.
## 韩语界面（ko）

- `LanguageManager` 新增 `ko`：系统语言为韩语时默认使用韩语，语言菜单增加「한국어」。键值文案在 `messages_ko.properties`；代码中的中文字面量通过 `localize("中文")` 查 `legacy_ko.properties`（键为中文原文）。`zh/en` 成对文案的辅助方法改为 `usesChineseSourceText()`，韩语与俄语一样走中文原文的翻译。
- 此前英文界面中仍直接显示中文的界面文案（云端账号、固件维护、钩子安装日志、OLED 上传错误、BLE 错误等）已统一包上 `localize(...)`，不改变中文与英文的显示结果；参与比较、持久化、协议、脚本内容与 WCHISP 输出解析的字符串保持不变。
- 韩语界面使用 Malgun Gothic（`KoreanFontSupport`、`style_ko.css`），避免 Segoe UI 缺少韩文字形时的逐字回退。
- 校验：`KoreanCatalogTest` 要求每个含中文的 `localize("...")` 字面量都有韩语翻译、`messages_ko` 覆盖全部英文键、占位符一致；`tools/i18n/ko_catalog.py` 用于查找缺失项与合并译文。翻译规范见 `docs/ko/translation.md`。
- BLE 驱动窗口（`BLE_tcp_bridge`）未本地化，仍为中文。
