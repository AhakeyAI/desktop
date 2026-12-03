# AhaKey Studio 功能差异与 Rust + Tauri 迁移交接

2026-12-03 · macOS 正式版 0.2.4 build 624

## 对比范围

| 项目 | 固定版本 |
| --- | --- |
| 比较基线 | `main@0ddab17fc8128d4090a5f1963354be666771f6f3` |
| 迁移参考实现 | `connect&talk@e25e23fbc58d5b0c67b2ff31269cb85b00befdb3` |
| 差异规模 | 529 个仅在业务分支的提交，833 个变更文件，其中 241 个是 macOS 源码文件 |
| 发布基线 | Studio 0.2.4 build 624，macOS 13.0+，Apple 芯片与 Intel 通用 |
| 完整差异 | [GitHub 比较页](https://github.com/AhakeyAI/desktop/compare/0ddab17fc8128d4090a5f1963354be666771f6f3...e25e23fbc58d5b0c67b2ff31269cb85b00befdb3) |

本文按两个固定源码提交的最终行为整理。此交接文件随合并请求提交，表内统计和正式 DMG 以所列参考实现为准。基线已有主界面、蓝牙连接、部分 Hook、AhaType 转写、固件更新与安装器，以下覆盖分支新增的功能及改变兼容性、数据状态或用户体验的改造。Windows Java 只有固件更新测试变化，生产实现无变化。历史验收用来定位证据，交付以固定提交为准。[适配总表](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/docs/ahastudio/mac-adaptation-master-wbs-2026-10-22.md) · [发布自测范围](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/docs/ahastudio/release-selftest-scope-2026-11-07.md)

## 1. 设备连接、身份与能力

- **Studio 直连和 Agent 后台连接。** 设置里说明两者的用途。Studio 直连用于读取和写入键盘配置，Agent 用于 Hook、任务状态联动和拨杆权限。两端互斥持有配置通道。进入组件编辑需要时临时接管，完成、返回或取消后归还后台。连接、读取、写入、取消有明确状态。旧固件不支持某项查询时应结束本次尝试，退出读中态，避免在编辑和后台控制之间反复切换。重连旧 UUID 失败时有连接超时及发现回退。[连接管理](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/BLE/AhaKeyBLEManager.swift) · [编辑会话](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioInspectorSession.swift) · [后台管理](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AgentManager.swift)
- **设备信息来自同一真实连接。** 顶栏、设备信息、BLE 调试详情，以及 Agent 发布的状态按实际设备身份和连接新鲜度同步。支持展示设备名、模式、电量、固件标识、硬件版本和 RSSI。高级调试里可查看 BLE 通道信息。切换设备要清除旧实时值和旧请求结果，低置信度字段显示未读取。通用 `1.0`、上台设备名称和上次缓存的能力均不能作为本次写入依据。按当前协议处理电量与 BAS 回退值，名称修改单独发命令并核对。[设备状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceStateReducer.swift) · [设备信息](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/DeviceInfoView.swift) · [固件识别](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareIdentityDisplay.swift) · [设备名](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceNameSubmission.swift)
- **按能力开放编辑。** 支持 HW1 和新版 PCB HW2，按完整固件标识、签名目录、功能查询和明确的兼容规则判断。例 `x1-c582-hw1-p1-1.0.1-r001` 与 `x1-c582-hw2-p1-1.0.1-r001` 的营销版本相同，能力可能不同。对可兼容的旧协议操作提供覆盖确认或「去升级」，对明确缺少协议支持的操作提供能力提示。[能力配置](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareCapabilityProfile.swift) · [运行时目录](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareRuntimeCatalog.swift) · [升级提示](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioFirmwareSupportMessage.swift)
- **协议层隔离设备、所有者和事务。** 合并 BLE 通知分片，校验帧边界和长度，按具体选择器、设备和连接代际匹配应答。串行化无事务 ID 的命令，同操作码的迟到 ACK 不得推进下一请求。取消、超时和所有权交接应清理当前等待及排队请求。保留官方命令空间 `0x00–0x9F`、用户 SDK `0xA0–0xEF` 与系统保留区的区别。[帧重组](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceNotificationFramer.swift) · [应答匹配](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceResponseMatcher.swift) · [命令队列](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CommandTurnQueue.swift) · [命令策略](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfigurationCommandPolicy.swift) · [命名空间](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareCommandNamespace.swift)

## 2. 虚拟键盘、组件编辑与草稿

- **统一组件入口。** 点击虚拟键盘的灯条、LCD、按键、模式键或拨杆，在同一右侧栏先查看再点「修改」。顶部 Claude、Cursor、Codex、DIY Tab 只切换浏览的四套键位，实际工作模式由实体 Mode 键切换。取消底部快捷切实体模式与重复键盘设置入口。查看态显示当前组件信息，按键标题取用户的按键描述并说明实体换模式时 LCD 会短暂显示这些描述。[主界面](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/AhaKeyStudioView.swift) · [模式选择](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioModeSelection.swift)
- **组件独立保存。** 编辑区底部统一「写入键盘」，连接或读设置时显示转圈图标和「设置读取中」。写入中的编辑控件锁定，提交使用启动时的快照。读回成功轮可「继续编辑」或「完成编辑」，后者按交互释放直连。保存某个按键或组件的画面、灯效不应提交其他组件的草稿。[编辑状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioConfirmedEdit.swift) · [保存按钮](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioKeyboardWriteLabel.swift) · [写入结果](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/KeyboardWriteResultAlert.swift)
- **持久化按设备隔离。** 当前设备确认值、编辑草稿、上次成功基线、素材元数据和结果凭据分别建模。当前连接已读回的设置优先显示，本设备未同步改动用于编辑和标记。旧版没有基线的草稿保留为待核对，新设备不会复用它。键位、待机、语音引导和拨杆的设备快照仅接收当前连接代际的读回。当前实现用规范化 peripheral UUID 打后缀 `.device.<UUID>`，资源文件用 `devices/<UUID>/…`，未知设备归 `unassigned`。迁移 KV/文件之前先核对数据所有权，遇到身份不明确保留待认领。[设备作用域](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioDeviceScope.swift) · [草稿历史](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioDeviceDraftHistory.swift) · [基线](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioKeyBaselines.swift) · [写入凭据](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioWriteReceipts.swift)
- **重连读取与冲突解决。** 自动读取设备支持的四模式按键与语音路由，更新当前展示。保存前重新读取目标，与编辑基线比对。冲突时允许采用硬件值或经确认覆盖。旧固件无法读当前值时，兼容的局部写入仍保留「写入键盘」，用弹窗说明覆盖风险。只有 ACK 时保留较低级别的结果，超时和部分提交保留草稿和可重试上下文。[重连读取](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioReconnectKeyRead.swift) · [写入提案](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioKeyWriteProposal.swift) · [旧固件组件写入](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLegacyComponentWriter.swift)
- **按键与宏。** 支持单键／组合键、宏与底层动作读回。支持无动作显示及可写时重新赋值，未知编码或不完整宏保留原值。宏支持按下、松开、延时、排序、删除及预览。按键和拨杆复用宏编辑器，延时可手输并按固件单位校验，按键宏编辑器预算 98 字节，延时单位 3 ms、单步上限 765 ms。需要更长延时可增加多个步骤。将「无动作」「读失败」「未知动作」「读回超限」保留为不同状态。[按键设置](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/OrdinaryKeySettingsView.swift) · [宏编辑器](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/MacroStepsEditor.swift) · [普通键读回](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/OrdinaryKeyReadback.swift)

- **虚拟键盘模拟操作。** 可在画布模拟短按电源切模式、长按关机、开机、重连、Mac／Windows 平台选择、日常屏幕和主题。模拟态按独立时序恢复画面，整个操作只影响本地预览。迁移时应防止模拟动作进入实体 BLE 命令队列。[模拟状态机](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/StudioKeyboardPreviewState.swift) · [画布模型](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioKeyboardPreviewModel.swift)

## 3. 拨杆与待机

- **拨杆可以独立配置两档。** 查看态显示实体当前档位。编辑态分「位置1：拨杆在上」和「位置2：拨杆在下」，各选自动批准、手动批准、快捷键、宏或不执行。审批选项才展示紧邻的各工具策略，快捷键和宏各有自己的内嵌编辑区。两档为整机设置，所有键位 Mode 都可查看各工具策略。用保存后的实际档位绑定计算有效动作，支持上手动、下自动互换，任一自定义档位按其真实动作运行。切换通知标题给出上下位置，副标题给出类型和具体动作，避免按出厂方位硬编码。[拨杆编辑](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioLeverPositionEditor.swift) · [档位说明和通知](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioLeverPresentation.swift) · [绑定策略](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ApprovalBindingPolicy.swift)
- **待机是整机配置。** 「模式与待机」查看态显示设备当前值，编辑态将「已读取当前设置」和刷新图标置于控件下方。根据协议支持关闭、30、60、120 分钟，读写完成核对持久状态。恢复出厂移至设置，使用独立二步弹窗。计时器设定的分钟数、实际降电与唤醒行为应分别验证。[待机界面](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StandbySettingsView.swift) · [WS2 读回](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS2SettingsReadback.swift) · [待机确认](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedStandbySetting.swift)

## 4. 语音键路由、AhaType 与 Fn/Globe

| 用户选项 | 实际链路及兼容要求 |
| --- | --- |
| macOS 原生转写 | 键盘发送 Consumer Voice，系统处理听写，长按可触发系统 Siri。首次听写开启提示来自系统。 |
| AhaType 转写 | F18 进入 Studio，App 执行本地语音识别。登录和云端开关控制是否继续发往云端整理。短按和长按的 App 处理选项分别保存。 |
| 自定义快捷键 | 内置 Fn/Globe 走 AhaKey 指定设备的 HID 映射。显式设置的普通 F19、Right Alt 或任意其他快捷键按真实键发送，交由 Typeless、微信输入法等应用处理。 |

- **路由以当前键盘读回为准。** 支持按模式的 K1 类型化路由与事务读回，修改一套模式不连带改其他模式。兼容旧固件的全局 Consumer 入口和明确的首次初始化流程。读回 F18 应恢复到对应设备和模式的 AhaType 路由，旧云端配置不得串到另一台键盘。进出语音模式、切 Mode、重连、后台交接时取消失效的事件，并按真实设备恢复 HID 配置。Consumer 恢复按固件能力处理，独立短长按固件键绑定与 App 的短长按转写配置分别判断。[语音设置](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioVoiceConfiguration.swift) · [K1 协议](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/K1OutputRouteProtocol.swift) · [K1 事务](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/K1OutputRouteTransaction.swift) · [初始化](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/K1RouteInitialization.swift)
- **Fn 使用可被输入法识别的 HID 路径。** 微信输入法和 Typeless 的 Fn 原链路要求实体 AhaKey 产生等效 Fn 按下与松开。使用按设备作用域的系统 HID 映射，验证目标、处理遗留 F19/F18 兼容及冲突，退出或换路由时按记录恢复。分别检验「本机 Fn」「AhaKey 的 Fn/Globe」「自定义直发 F19」；短按、长按、换模式、重连与并发录音均应覆盖。[HID 映射](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/HIDFunctionKeyBridge.swift) · [按键路由](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/VoicePressRouter.swift) · [按下与松开](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/NativeVoicePressGate.swift)
- **实时转写和回填。** 冷启动立即给出麦克风启动反馈，短按一次开始、再短按结束，长按松手结束。录音胶囊流式展示小字号转写，约 360 pt 宽、可自动换行且上限三行。停顿、重复词和识别结果滚动合并时保留前后内容，只在结束后回填一次。兼容的 macOS 26 优先使用新版 Speech 转写并检查语言资源，旧系统保留原接口。新版流式链路不把系统听写命令当作 App 的编辑指令。「换行」等词的逐字效果按识别引擎区别验证。[语音引擎](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AdaptiveNativeSpeechCaptureSession.swift) · [语音会话](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/NativeSpeechTranscriptionService.swift) · [胶囊](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/VoiceStatusHUDController.swift)
- **无输入焦点时保留文稿。** 结束和粘贴前检查可编辑目标。焦点不存在、变更或粘贴不可确认时，胶囊保留结果，允许复制或关闭。Key1 查看态可滚动浏览待复制的结果，编辑态隐藏列表。新录音和迟到结果应通过会话身份隔离，防止旧转写覆盖新结果。[粘贴目标](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/VoicePasteTarget.swift) · [待复制列表](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioDeferredVoiceTranscriptList.swift)
- **云端整理与账户。** AhaType 未登录或未开启时，点击保存相应配置会引导用户开启或打开登录弹窗。区分用户主动关闭、认证失效、会员到期、额度不足和云端超时。除真实认证失效外保留登录，云端失败时及时回填本地原文并说明原因。云端整理交互超时上限为 8 秒，迟到整理结果不得再覆写输入框。按设备、模式、短按与长按还原选择，同时尊重总开关。[处理策略](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/VoiceProcessingPolicy.swift) · [云端请求](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/InteractiveCloudRequest.swift) · [账户](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/CloudAccountManager.swift) · [语音编辑界面](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/VoiceHandoffSettingsView.swift)

## 5. 灯条与任务展示

- **单任务灯效。** 按当前模式读和配置各事件状态，管理亮度、设备支持的灯效目录、候选试播及提交。读取旧固件能力需要有限尝试，真实不支持时保留可解释状态。写入聚合当前模式的灯效草稿，读回校验后才清理。界面仅显示当前模式的灯效。虚拟灯条和实体预览使用同一选中的预览项，离开、取消或到期恢复正常运行状态。[灯效编辑器](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioLightInspectorView.swift) · [灯效目录](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3LightCatalog.swift) · [写入计划](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioLightWritePlan.swift)
- **多任务灯效。** 进入多任务编辑可看虚拟灯珠，按三会话模拟红黄绿分段，第四段熄灭。支持播放到实体键盘、结束自动恢复。状态随任务变化换色，当前固件和虚拟预览均不额外闪烁。真实任务最多四个槽位。选择多任务并正式写入时，LCD 与灯条联动切为多任务；单独预览不改日常展示。[多任务灯效](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioMultitaskLightView.swift) · [多任务预览](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3MultitaskLightPreview.swift) · [预览恢复](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLightPreviewRestoration.swift)
- **任务来源和当前终端。** Hook 事件以可识别的会话 ID 聚合进行中、等待处理、已完成和退出状态。前台终端跟随需要当前窗口／标签和会话对应证据，Terminal／iTerm 只读采集受系统授权约束。读任务快照不改变显示。旧格式缺少会话身份时按单任务处理。Studio 与 Agent 交接时重新建立展示会话，运行态模式仅作用于当前连接。[任务源](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLiveTaskSource.swift) · [终端身份](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3TerminalTaskIdentity.swift) · [任务日志](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3LiveTaskJournal.swift) · [展示会话](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3PresentationSession.swift)
- **展示协议。** `0x98` 设置模式，`0x90` 送单任务，`0x99` 送多任务，`0x9A` 是心跳。错误模式下任务帧也可能返回成功 ACK，心跳不能作为展示模式读回或画面新鲜度。要求有同一代已建立模式、明确所有权及角色，并实现旧命令排空。[展示协议](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3PresentationProtocol.swift) · [展示控制](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioPresentationController.swift)

## 6. LCD 画面、主题和素材传输

- **三状态编辑。** 查看态用与按键一致的次级字号，展示当前展示模式和各状态缩略图。「修改」后在一个区域里切单任务／多任务并选择进行中、等待处理、已完成三张图片，单／多任务共用编辑样式，使用底部一个「写入键盘」。单任务素材按当前键位 Mode 管理，另有固件默认槽，由「已完成」图片复用；多任务素材为共享资源。支持的固件一共 19 个位置，即 4×4 单任务与 3 个多任务位置。读回仅有元数据的固件上，本地缩略图须经当前设备、位置和素材身份校验才能当成真实内容。[屏幕查看态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioScreenSummaryView.swift) · [屏幕编辑](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioDeviceScreenView.swift) · [画面计划](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioScreenArtworkPlan.swift)
- **设备主题。** 支持 Light／Dark 的固件主题读取、编辑和持久化。查询、写入和确认分别处理，旧固件给出升级提示。应用自身外观、虚拟预览和设备的主题事实分开保存。[主题协议](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/AhaKeyDeviceTheme.swift) · [编辑状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioDeviceThemeModel.swift)
- **图片和动图自适配。** 支持 PNG、JPG、GIF，按固件画面尺寸、帧数及容量约束自动缩放与抽帧。WS3 默认槽上限为 8 帧，其余状态槽为 12 帧，当前固件按 10 FPS 播放。旧协议按自身约束。小尺寸源文件走旧式展开帧时仍按设备像素布局传输。协商到 ACR3／ACR4 才走对应紧凑路径，若能力允许可以明显减少传输字节。50 KB 和几十秒不可作为所有固件与任意 GIF 的保证。[帧编码](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/OLEDFrameEncoder.swift) · [传输协商](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/NegotiatedResourceUpload.swift) · [ACR3](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CompactResourceProtocol.swift) · [ACR4](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ACR4ResourceProtocol.swift)
- **上传、读回、替换、删除与恢复。** 展示进度，支持取消后重新读取并重试，确认对话说明将覆盖的设备槽和待写入文件。写前复核当前素材状态，换设备不能由旧设备的未确认事务永久锁死。事务结果不明时保留原设备草稿，已确认的槽不随失败再次全部写入。区分素材已写入和展示模式已应用。个别旧固件取消传输后需要正常关机再开启方可释放固件事务。GIF 与灯条前台更新使用缓存和受控刷新，迁移后复测持续播放及后台负担。[上传](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ResourceUpload.swift) · [进度](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ResourceTransferProgress.swift) · [冲突处理](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioResourceConflictReadiness.swift) · [维护](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ResourceMaintenance.swift) · [动图预览](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/GIFPreviewFrames.swift)

## 7. 状态钩子、后台与权限

- **状态钩子设置。** 「添加」下拉选工具，每行显示品牌图标、安装和验证状态，支持独立安装、卸载和诊断。设置标题显示后台及蓝牙各自连接状态。Hook 安装日志放在高级调试里的独立 Tab，BLE 信息、配置和只读通信日志归高级区，灯效预览保留在组件编辑器。[设备设置](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/DeviceInfoView.swift) · [验证状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioHookVerificationView.swift) · [工具目录](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioHarnessCatalog.swift)
- **固定入口与实际验证。** 部署 `~/Library/Application Support/AhaKeyConfig/bin/ahakey-hook`，先核对可执行入口及自检结果，再更改各工具配置和必要的信任哈希。原子替换，保留其他 Hook，只清理自己拥有的配置。分别记录工具检测、配置已写入、入口自检、真实回调。按入口、配置和执行宿主核对真实回执，缺少回执时显示「等待验证」。旧进程首次迁移应提示重启所属宿主，可复制所需恢复命令，Studio 不自动结束用户会话。[入口部署](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioHookEntryInstaller.swift) · [安装与自检](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/HookEntryInstallation.swift) · [执行宿主](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/HookExecutionHost.swift) · [验证回执](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/StatusHookReceipts.swift)
- **可安装适配。** Claude Code、Cursor、Codex、Kimi Code 有各自的状态或权限接入。WorkBuddy、GitHub Copilot CLI、Antigravity、OpenCode V1、Cline CLI、Pi 和 OpenClaw 接入任务状态，OpenClaw 仅针对本机 Gateway。在「添加」中发现工具和标为可安装依照实际适配能力。千问办公显示企业版 HTTP Hook 的配置说明，豆包工作显示本机 Hook 接口尚未确认。其他工具如 OpenCode 2、Gemini CLI、Qwen Code 等可按目录检测，检测到不代表已有回调适配。记录覆盖的版本和入口，Orca、LobeHub、T3 Code、终端或远端宿主各自送真实事件再判定生效。[适配矩阵及版本证据](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/docs/ahastudio/agent-hook-adapters-2026-11-26.md) · [检测实现](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioHarnessCatalog.swift)
- **实体拨杆审批。** 对应实体档位的已确认绑定、会话授权、当前连接与事件必须同时有效。自动授权拿不到时交回工具原审批链路，手动档依工具语义要求批准。不可把接管不可用、无授权、超时或自己执行不了转成拒绝。Claude/Cursor 需各工具真实 Hook；Codex Desktop 对已授权原会话更改下一轮审批，当前轮保留原策略。Kimi Code Desktop 控制已授权原会话，自动档为完全自动，手动档请求批准；官方应用可装载已授权的原会话。Kimi CLI 的默认策略和已经运行的 CLI TUI、普通 Kimi/Work 的实时切换能力分开呈现。[审批控制](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ApprovalAutomationControl.swift) · [Codex 交接](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopLeverCoordinator.swift) · [Kimi 交接](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopLeverCoordinator.swift) · [Kimi 默认策略](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiConfigPolicySync.swift)
- **回收已改的策略。** 保存接管前原值与 Studio 最后写入值。断连、停止后台或退出时恢复原设置。如果用户已经主动改成新值，保留用户新值并归还控制。恢复记录应跨进程崩溃恢复，身份变更或状态过期时暂停自动控制并反馈。[Codex 状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopLeverState.swift) · [Kimi 状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopLeverState.swift) · [撤销反馈](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ApprovalRevocationFeedback.swift)

## 8. 固件升级与恢复出厂

- **按硬件准备进入 ISP。** HW1 按住语音键接入供电，HW2 同时按住语音键和电源键接入供电，复用客户端中与实际硬件对应的向导。180 秒等待内监控 CH582 的 USB ISP 枚举，未识别不发擦写。超时、取消或设备未进入 ISP 时可从界面重试。普通数据模式与 ISP 必须区分。无法读取旧固件身份时，准备页默认显示 HW1 步骤，并仍按实际校验决定是否可烧录。[固件升级窗口](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/FirmwareFlasherView.swift) · [准备状态](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareFlashingPreparation.swift) · [烧录器](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AhaKeyFirmwareFlasher.swift)
- **真实性和操作结果分层。** 官方目录按板型、完整固件标识、签名、哈希和组成验证。手动 HEX 检查结构和地址范围。保留 DataFlash 与明确授权清空配置分别处理。UI 区分 ISP 识别、写入、代码校验、重启、重新连接的运行态核验。手选 HEX 缺可信预期目录时，可以确认代码已写入和校验通过，运行态发布目录核验仍待完成。[镜像校验](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareImageValidation.swift) · [签名目录](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareReleaseCatalog.swift) · [发布组成](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareReleaseComposition.swift)
- **恢复出厂两步引导。** 从设置进入统一弹窗，先说明影响并核对连接和供电，再确认整机恢复。恢复键位、语音、待机、拨杆、灯光与固件可恢复的显示状态，保留本地草稿。按固件支持区分一次式与可重复事务，支持读取恢复状态和默认值核对。供电方式需要保证配置通道仍可用，忘记主机走独立功能。若中断、全部或部分未核对，界面展示可验证的状态，不能标为恢复完成。[恢复界面](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioFactoryResetSheet.swift) · [恢复事务](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/RestoreInitializationTransaction.swift) · [恢复读回](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/RestoreInitializationReadback.swift)

## 9. 诊断、帮助、安装器和更新

- **权限诊断、引导与帮助。** 引导里管理麦克风、语音识别、输入监控、辅助功能和适用的终端自动化，允许用户返回诊断后重开新手引导。帮助中心收录当前版本的功能说明和 FAQ，中文／英文与对应插图随包发布，图片支持点开看大图。包含虚拟键盘不同状态、语音、灯条、LCD、按键和宏、拨杆、设备信息、Hook、权限与烧录等。[上手引导](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/UnifiedAhaKeyOnboardingView.swift) · [权限探测](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/SystemPermissionProbe.swift) · [帮助中心](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioHelpCenterSheet.swift)
- **技术支持入口。** 帮助每页底部居中放技术支持，Studio 主界面悬浮入口使用同一图标，可拖动、悬停查看名称，默认位于帮助中心上方，进入组件编辑隐藏。底部导航「开源社区」访问 GitHub 组织。客服培训手册与用户 FAQ 在飞书，桌面端帮助资源打包进产品。[支持入口实现](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioSupportEntry.swift) · [开源社区](https://github.com/AhakeyAI) · [企业微信技术支持](https://work.weixin.qq.com/kfid/kfc00ca7ee781639e5d)
- **检查更新与安装器。** 更新提示移至右下角，展示版本、下载进度与结果。DMG 保留拖拽至 Applications 的原生入口，使用自定义背景、居中 AhaKey 标志、英文安装引导，去掉 Applications 周围虚线框。发布脚本支持单架构或通用包，构建主程序与 Agent，校验嵌入组件和拖拽入口。正式发布走 Developer ID 签名、Hardened Runtime、公证、装订票据和安装器验证；GitHub 工作流分离候选构建和已验证产物提升。[更新](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AppUpdateManager.swift) · [安装包](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/scripts/package_dmg.sh) · [安装器校验](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/scripts/verify_release_installer.py) · [发布工作流](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/.github/workflows/release.yml) · [正式提升](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/.github/workflows/promote-verified-release.yml)

## 10. Rust + Tauri 迁移切分

| 顺序 | 建议落点 | 代码审核与验收 |
| --- | --- | --- |
| P0 协议与状态 | Rust 解析、设备状态机、命令队列、设备能力与事务。用类型隔离协议版本。 | 用 Swift 现有帧和测试向量交叉验证。覆盖分帧／粘帧、同操作码不同选择器、旧 ACK、超时、队列取消、断连和 App／Agent 交接。 |
| P0 设备与旧数据 | Rust 设备存储，原生蓝牙桥接，短时配置所有权。 | 双设备反复互换，核对身份、RSSI、已读值、草稿和事务互不串。导入前留原数据，用只读路径处理无法认领的旧草稿。迁移失败允许继续使用上一版。 |
| P0 语音与 HID | 使用 macOS 原生桥接或签名辅助进程承接 IOKit、Speech、AVFoundation、Accessibility、剪贴板与非激活胶囊。Rust 保留路由和语音会话状态。 | 覆盖 Consumer／F18／Fn／直发 F19，短按、长按、冷启动、切 Mode、重连和 Dock。复查 TCC 与签名身份迁移，确保无输入框时复制可用。 |
| P0 Hooks 与后台 | 保留固定可执行入口或提供兼容启动器，重用已有配置和回执合同。Rust 处理安装、真实回执、后台生命周期和恢复记录。 | 旧进程第一次迁移提示重启。逐工具用真实事件确认，新增工具或切宿主不得污染既有回执。审批缺证据走原流程，断电和退出能恢复策略。 |
| P1 配置与展示 | 组件和存储模型在 Rust，Tauri 渲染查看／编辑／冲突／进度。编解码和图片缩放在后端，媒体预览限帧。 | HW1、HW2 与旧固件兼容路径覆盖待机、拨杆、按键、灯条、LCD。LCD 和灯条按协议共享模式，重连后按策略应用。 |
| P1 安装、升级与恢复 | 系统级更新、USB ISP 及签名目录由 Rust／原生桥接处理，Tauri 负责可见向导。 | 分别测 HW1／HW2 进 ISP、180 秒超时重试、保留与清空配置、写后读回及两次恢复断电保持。Intel 与 Apple 芯片各测一次正常安装和启动。 |
| P2 帮助与诊断 | 复用帮助结构、语言资源、截图、客服入口和错误文案。 | 打开每个帮助 Tab 并放大图片，检查设置状态、日志类别、滚动、窗口缩放和支持链接。 |

Rust 与 WebView 的接口建议按组件暴露类型化读取、草稿保存、提交、取消、预览和恢复；进度事件包含操作 ID、设备 ID、阶段和结果。前端以 Rust 发布的状态为准。蓝牙命令、USB 烧录、文件系统、Hook 配置写入及系统权限通过受限的本地命令调用。启动端迁移时先复用已签名的 Hook／Agent 路径，确认 Tauri 签名身份和旧权限能平稳过渡再切换。日志默认不扩散转写正文、凭据、用户文件路径和会话内容。[Tauri Commands](https://v2.tauri.app/develop/calling-rust/) · [Tauri Capabilities](https://v2.tauri.app/security/capabilities/) · [Tauri macOS 签名](https://v2.tauri.app/distribute/sign/macos/)

## 11. 证据与发布边界

| 验收对象 | 已有证据与迁移复测 |
| --- | --- |
| build 624 | 源码执行 1,213 项 Swift 测试，0 失败。最终 DMG 通过 Apple 公证、票据与 Gatekeeper；挂载实物确认包内版本、提交和签名，Studio 与 Agent 同含 `arm64`、`x86_64`。Intel 真机启动未复跑。 |
| HW1／HW2 | 参考分支内的硬件记录与专门测试，按固件完整标识匹配。发布构建的自动测试不能合并解释为最新包在所有 HW1／HW2 固件组合上完成完整实机验收。 |
| 待机与资源性能 | 独立复测实际静置唤醒、持续多任务／GIF、高容量素材、取消后重新写入及断电保持。设置值读回和短时 UI 正常只证明各自阶段。 |
| Hook 与宿主 | WorkBuddy 5.3.14 包内引擎和 Copilot CLI 1.0.116 有实际回调记录。其他工具按适配矩阵的真实进程、隔离试验或基于源码验证的层级分别采信。第三方宿主和远端进程逐一复测。 |
| 仍受外部能力限制 | 固件长宏完整读回、独立短长按的设备协议、旧协议动图速度及多任务闪烁，以准确的固件能力为准。Kimi 已运行原 TUI／普通 Work 的实时外部授权需对应官方或已验证接口。 |

[固件长宏读回 Issue #12](https://github.com/AhakeyAI/AhaKey-X1-hardware-source/issues/12) · [固件短长按 Issue #17](https://github.com/AhakeyAI/AhaKey-X1-hardware-source/issues/17) · [实机记录目录](https://github.com/AhakeyAI/desktop/tree/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/docs/validation)

## 附录 A · 复现差异

```sh
base=0ddab17fc8128d4090a5f1963354be666771f6f3
head=e25e23fbc58d5b0c67b2ff31269cb85b00befdb3
git rev-list --left-right --count "$base...$head"
git diff --shortstat "$base" "$head"
git diff --name-status "$base" "$head"
git log --oneline "$base..$head"
git diff "$base" "$head" -- ahakeyconfig-mac/Tests
```

## 附录 B · 协议迁移索引

| 能力 | 桌面端协议定位 | 审核重点 |
| --- | --- | --- |
| 名称与身份 | `0x01` 改名、`0x9F` 固件目录身份 | 改名按当前设备 ACK 更新。目录身份使用完整标识。 |
| 普通键 | `0x87` 读回，按键、宏、描述各有子命令 | 区分空动作与读失败。按模式、键号匹配应答。 |
| 灯效 | `0x84` 映射、`0x85` 亮度、`0x88` 各类查询、`0x91` 临时预览 | 能力目录解析、全局亮度和按模式映射分开。 |
| 待机、语音引导、拨杆 | `0x95`、`0x96`、`0x97` | 读响应与 6 字节写 ACK 分开。拨杆同时含实体位置和绑定。 |
| 主题 | `0x88/0x04` 查询、`0x8E/0x02` 写入 | 同一 `0x88` 上按选择器、帧长度和数据签名区分。 |
| 多任务展示 | `0x98`、`0x90`、`0x99`、`0x9A` | 配置态、当前连接有效模式、任务状态与心跳分开。 |
| 扩展命令 | `0x9E` 含 K1/v1、恢复初始化、ACR3/v3、ACR4/v4 | 用家族、版本、动作和事务标识联合匹配。未知版本保持未知。 |

[主协议](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/BLE/AhaKeyProtocol.swift) · [WS2 读回](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS2SettingsReadback.swift) · [WS3 读回](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3DisplayReadback.swift) · [应答匹配](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceResponseMatcher.swift)

## 附录 C · 变更源码索引

共有 241 个 macOS 源码路径。A 为新增，M 为修改。索引包括协议、模型、原生系统桥接、UI 和后台入口，可用来检查功能交接是否遗漏。

### Agent · 18

- A [Agent/AgentHookStateDelivery.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/AgentHookStateDelivery.swift)
- A [Agent/AgentLegacyCommandDrain.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/AgentLegacyCommandDrain.swift)
- A [Agent/AgentPresentationSession.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/AgentPresentationSession.swift)
- M [Agent/AgentStatusQueries.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/AgentStatusQueries.swift)
- M [Agent/AhaKeyAgent.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/AhaKeyAgent.swift)
- M [Agent/ClaudeHookHandler.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/ClaudeHookHandler.swift)
- A [Agent/CodexDesktopLeverAgent.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/CodexDesktopLeverAgent.swift)
- M [Agent/CodexHookHandler.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/CodexHookHandler.swift)
- M [Agent/CursorCliLeverSync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/CursorCliLeverSync.swift)
- M [Agent/CursorHookHandler.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/CursorHookHandler.swift)
- M [Agent/CursorPermissionsJsonLeverSync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/CursorPermissionsJsonLeverSync.swift)
- M [Agent/HookClient.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/HookClient.swift)
- M [Agent/HookSupport.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/HookSupport.swift)
- M [Agent/KimiConfigDiagnostic.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/KimiConfigDiagnostic.swift)
- M [Agent/KimiConfigLeverSync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/KimiConfigLeverSync.swift)
- A [Agent/KimiDesktopLeverAgent.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/KimiDesktopLeverAgent.swift)
- M [Agent/KimiHookHandler.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/KimiHookHandler.swift)
- M [Agent/main.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Agent/main.swift)

### App 入口 · 1

- M [AhaKeyConfigApp.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/AhaKeyConfigApp.swift)

### BLE · 2

- M [BLE/AhaKeyBLEManager.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/BLE/AhaKeyBLEManager.swift)
- M [BLE/AhaKeyProtocol.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/BLE/AhaKeyProtocol.swift)

### Models · 22

- M [Models/AhaKeyStudioModels.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/AhaKeyStudioModels.swift)
- A [Models/NativeVoicePressGate.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/NativeVoicePressGate.swift)
- A [Models/StudioDeviceDraftHistory.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioDeviceDraftHistory.swift)
- A [Models/StudioDeviceScope.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioDeviceScope.swift)
- A [Models/StudioInlineKey.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioInlineKey.swift)
- A [Models/StudioK1VoiceProposal.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioK1VoiceProposal.swift)
- A [Models/StudioK1VoiceSave.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioK1VoiceSave.swift)
- A [Models/StudioKeyBaselines.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioKeyBaselines.swift)
- A [Models/StudioKeyWriteProposal.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioKeyWriteProposal.swift)
- A [Models/StudioLegacyComponentPlan.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioLegacyComponentPlan.swift)
- A [Models/StudioLeverPresentation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioLeverPresentation.swift)
- A [Models/StudioLightDrafts.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioLightDrafts.swift)
- A [Models/StudioLightWritePlan.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioLightWritePlan.swift)
- A [Models/StudioModeSelection.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioModeSelection.swift)
- A [Models/StudioReconnectKeyRead.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioReconnectKeyRead.swift)
- A [Models/StudioResourceDraftStore.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioResourceDraftStore.swift)
- A [Models/StudioVoiceConfiguration.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioVoiceConfiguration.swift)
- A [Models/StudioVoiceGlobalChange.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioVoiceGlobalChange.swift)
- A [Models/StudioWriteReceipts.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/StudioWriteReceipts.swift)
- A [Models/VoicePressRouter.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/VoicePressRouter.swift)
- A [Models/VoiceProcessingPolicy.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/VoiceProcessingPolicy.swift)
- A [Models/VoiceTranscriptCompletion.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Models/VoiceTranscriptCompletion.swift)

### ReleaseTools · 1

- A [ReleaseTools/main.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/ReleaseTools/main.swift)

### Shared · 96

- A [Shared/ACR4ResourceProtocol.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ACR4ResourceProtocol.swift)
- A [Shared/AhaKeyDeviceTheme.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/AhaKeyDeviceTheme.swift)
- A [Shared/AntigravityStatusHooks.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/AntigravityStatusHooks.swift)
- A [Shared/ApprovalAutomationControl.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ApprovalAutomationControl.swift)
- A [Shared/ApprovalBindingPolicy.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ApprovalBindingPolicy.swift)
- A [Shared/ApprovalRevocationFeedback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ApprovalRevocationFeedback.swift)
- A [Shared/BLEConnectionAttemptGuard.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/BLEConnectionAttemptGuard.swift)
- A [Shared/ClineStatusHooks.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ClineStatusHooks.swift)
- M [Shared/CodexConfigLeverSync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexConfigLeverSync.swift)
- A [Shared/CodexDesktopLeverCoordinator.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopLeverCoordinator.swift)
- A [Shared/CodexDesktopLeverState.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopLeverState.swift)
- A [Shared/CodexDesktopLeverStatus.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopLeverStatus.swift)
- A [Shared/CodexDesktopSessionBridge.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopSessionBridge.swift)
- A [Shared/CodexDesktopSettingsFrame.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexDesktopSettingsFrame.swift)
- A [Shared/CodexHookApproval.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexHookApproval.swift)
- M [Shared/CodexHookTrust.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CodexHookTrust.swift)
- A [Shared/CommandTurnQueue.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CommandTurnQueue.swift)
- A [Shared/CompactResourceProtocol.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CompactResourceProtocol.swift)
- A [Shared/ConfigurationCommandPolicy.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfigurationCommandPolicy.swift)
- A [Shared/ConfirmedModeChange.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedModeChange.swift)
- A [Shared/ConfirmedOrdinaryKeySetting.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedOrdinaryKeySetting.swift)
- A [Shared/ConfirmedSideSwitchSetting.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedSideSwitchSetting.swift)
- A [Shared/ConfirmedStandbySetting.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedStandbySetting.swift)
- A [Shared/ConfirmedVoiceHandoff.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedVoiceHandoff.swift)
- A [Shared/ConfirmedVoiceModeChange.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedVoiceModeChange.swift)
- A [Shared/ConfirmedWS3DisplaySetting.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedWS3DisplaySetting.swift)
- A [Shared/ConfirmedWS3Presentation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ConfirmedWS3Presentation.swift)
- A [Shared/CopilotStatusHooks.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CopilotStatusHooks.swift)
- A [Shared/CursorApprovalPolicySync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/CursorApprovalPolicySync.swift)
- A [Shared/DeviceConfigurationSnapshot.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceConfigurationSnapshot.swift)
- A [Shared/DeviceFrameDecoder.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceFrameDecoder.swift)
- A [Shared/DeviceNameSubmission.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceNameSubmission.swift)
- A [Shared/DeviceNotificationFramer.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceNotificationFramer.swift)
- A [Shared/DeviceResponseMatcher.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceResponseMatcher.swift)
- M [Shared/DeviceStateReducer.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/DeviceStateReducer.swift)
- A [Shared/FirmwareArtifactVerification.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareArtifactVerification.swift)
- A [Shared/FirmwareCapabilityProfile.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareCapabilityProfile.swift)
- A [Shared/FirmwareCatalogSelection.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareCatalogSelection.swift)
- A [Shared/FirmwareCatalogStore.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareCatalogStore.swift)
- A [Shared/FirmwareCommandNamespace.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareCommandNamespace.swift)
- A [Shared/FirmwareFlashingPreparation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareFlashingPreparation.swift)
- A [Shared/FirmwareIdentityDisplay.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareIdentityDisplay.swift)
- A [Shared/FirmwareImageValidation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareImageValidation.swift)
- A [Shared/FirmwareReleaseCatalog.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareReleaseCatalog.swift)
- A [Shared/FirmwareReleaseComposition.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareReleaseComposition.swift)
- A [Shared/FirmwareRuntimeCatalog.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/FirmwareRuntimeCatalog.swift)
- A [Shared/GitHubReleasePage.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/GitHubReleasePage.swift)
- A [Shared/HookEntryInstallation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/HookEntryInstallation.swift)
- A [Shared/HookExecutionHost.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/HookExecutionHost.swift)
- A [Shared/JSONHooksConfiguration.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/JSONHooksConfiguration.swift)
- A [Shared/K1OutputRouteProtocol.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/K1OutputRouteProtocol.swift)
- A [Shared/K1OutputRouteTransaction.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/K1OutputRouteTransaction.swift)
- A [Shared/K1RouteInitialization.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/K1RouteInitialization.swift)
- A [Shared/KimiApprovalRequestMigration.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiApprovalRequestMigration.swift)
- A [Shared/KimiConfigPolicySync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiConfigPolicySync.swift)
- A [Shared/KimiDesktopInstanceDiscovery.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopInstanceDiscovery.swift)
- A [Shared/KimiDesktopLeverCoordinator+Desktop.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopLeverCoordinator%2BDesktop.swift)
- A [Shared/KimiDesktopLeverCoordinator.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopLeverCoordinator.swift)
- A [Shared/KimiDesktopLeverState.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopLeverState.swift)
- A [Shared/KimiDesktopPermissionBridge.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopPermissionBridge.swift)
- A [Shared/KimiDesktopServerMetadata.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiDesktopServerMetadata.swift)
- A [Shared/KimiHooksConfiguration.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiHooksConfiguration.swift)
- A [Shared/KimiManagedPermissionDefaults.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiManagedPermissionDefaults.swift)
- M [Shared/KimiPermissionModeSync.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiPermissionModeSync.swift)
- A [Shared/KimiPrivateCredentialFile.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/KimiPrivateCredentialFile.swift)
- M [Shared/LaunchAgentConfiguration.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/LaunchAgentConfiguration.swift)
- M [Shared/LiveStateWriteCoalescer.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/LiveStateWriteCoalescer.swift)
- A [Shared/ManagedStatusHookFile.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/ManagedStatusHookFile.swift)
- A [Shared/NegotiatedResourceUpload.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/NegotiatedResourceUpload.swift)
- A [Shared/OpenClawStatusHooks.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/OpenClawStatusHooks.swift)
- A [Shared/OpenCodeStatusHooks.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/OpenCodeStatusHooks.swift)
- A [Shared/OrdinaryKeyReadback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/OrdinaryKeyReadback.swift)
- A [Shared/PiStatusHooks.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/PiStatusHooks.swift)
- A [Shared/RestoreChannelAdmission.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/RestoreChannelAdmission.swift)
- A [Shared/RestoreInitializationReadback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/RestoreInitializationReadback.swift)
- A [Shared/RestoreInitializationTransaction.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/RestoreInitializationTransaction.swift)
- A [Shared/StatusHookReceipts.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/StatusHookReceipts.swift)
- A [Shared/StudioKeyboardPreviewState.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/StudioKeyboardPreviewState.swift)
- A [Shared/WS2SettingsReadback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS2SettingsReadback.swift)
- A [Shared/WS3CommandOwnership.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3CommandOwnership.swift)
- A [Shared/WS3DisplayReadback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3DisplayReadback.swift)
- A [Shared/WS3DisplaySettingFeedback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3DisplaySettingFeedback.swift)
- A [Shared/WS3ForegroundSource.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ForegroundSource.swift)
- A [Shared/WS3LightCatalog.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3LightCatalog.swift)
- A [Shared/WS3LiveTaskJournal.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3LiveTaskJournal.swift)
- A [Shared/WS3MultitaskLightPreview.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3MultitaskLightPreview.swift)
- A [Shared/WS3PresentationProtocol.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3PresentationProtocol.swift)
- A [Shared/WS3PresentationRequestTarget.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3PresentationRequestTarget.swift)
- A [Shared/WS3PresentationSession.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3PresentationSession.swift)
- A [Shared/WS3ResourceMaintenance.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ResourceMaintenance.swift)
- A [Shared/WS3ResourceTransferProgress.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ResourceTransferProgress.swift)
- A [Shared/WS3ResourceUpload.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3ResourceUpload.swift)
- A [Shared/WS3TaskLightAnimation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3TaskLightAnimation.swift)
- A [Shared/WS3TaskObservation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3TaskObservation.swift)
- A [Shared/WS3TerminalTaskIdentity.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3TerminalTaskIdentity.swift)
- A [Shared/WS3UploadFeedback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Shared/WS3UploadFeedback.swift)

### Utilities · 56

- A [Utilities/AdaptiveNativeSpeechCaptureSession.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AdaptiveNativeSpeechCaptureSession.swift)
- M [Utilities/AgentManager.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AgentManager.swift)
- M [Utilities/AhaKeyFirmwareFlasher.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AhaKeyFirmwareFlasher.swift)
- M [Utilities/AhaTypeTextOptimizer.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AhaTypeTextOptimizer.swift)
- M [Utilities/AppUpdateManager.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/AppUpdateManager.swift)
- M [Utilities/CloudAccountManager.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/CloudAccountManager.swift)
- A [Utilities/CloudAuthenticationFailure.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/CloudAuthenticationFailure.swift)
- A [Utilities/CodexApprovalSetupController.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/CodexApprovalSetupController.swift)
- A [Utilities/DeviceInfoFirmwareReadback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/DeviceInfoFirmwareReadback.swift)
- A [Utilities/FirmwareReleaseLibrary.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/FirmwareReleaseLibrary.swift)
- A [Utilities/FirmwareUpdateManager.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/FirmwareUpdateManager.swift)
- A [Utilities/GIFPreviewFrames.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/GIFPreviewFrames.swift)
- A [Utilities/HIDFunctionKeyBridge.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/HIDFunctionKeyBridge.swift)
- A [Utilities/InteractiveCloudRequest.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/InteractiveCloudRequest.swift)
- A [Utilities/KeyboardSettingsFeedback.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/KeyboardSettingsFeedback.swift)
- A [Utilities/LightBarLayerView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/LightBarLayerView.swift)
- A [Utilities/NativeSpeechCaptureSession.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/NativeSpeechCaptureSession.swift)
- A [Utilities/NativeSpeechRecognitionUpdate.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/NativeSpeechRecognitionUpdate.swift)
- M [Utilities/NativeSpeechTranscriptionService.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/NativeSpeechTranscriptionService.swift)
- M [Utilities/OLEDFrameEncoder.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/OLEDFrameEncoder.swift)
- A [Utilities/PermissionGuidePlacement.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/PermissionGuidePlacement.swift)
- A [Utilities/PermissionRecheckStatus.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/PermissionRecheckStatus.swift)
- A [Utilities/PermissionRefreshMonitor.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/PermissionRefreshMonitor.swift)
- A [Utilities/SpeechTranscriptSnapshot.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/SpeechTranscriptSnapshot.swift)
- A [Utilities/StudioConfirmedEdit.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioConfirmedEdit.swift)
- A [Utilities/StudioDeviceInspectorModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioDeviceInspectorModel.swift)
- A [Utilities/StudioDeviceThemeModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioDeviceThemeModel.swift)
- A [Utilities/StudioHarnessCatalog.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioHarnessCatalog.swift)
- A [Utilities/StudioHookEntryInstaller.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioHookEntryInstaller.swift)
- A [Utilities/StudioInlineLightBatch.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioInlineLightBatch.swift)
- A [Utilities/StudioInlineLightOperation.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioInlineLightOperation.swift)
- A [Utilities/StudioInspectorSession+Device.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioInspectorSession%2BDevice.swift)
- A [Utilities/StudioInspectorSession.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioInspectorSession.swift)
- A [Utilities/StudioKeyboardPreviewModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioKeyboardPreviewModel.swift)
- A [Utilities/StudioKimiPermissionsModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioKimiPermissionsModel.swift)
- A [Utilities/StudioLCDInspectorModel+Device.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLCDInspectorModel%2BDevice.swift)
- A [Utilities/StudioLCDInspectorModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLCDInspectorModel.swift)
- A [Utilities/StudioLegacyComponentWriter.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLegacyComponentWriter.swift)
- A [Utilities/StudioLightInspectorModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLightInspectorModel.swift)
- A [Utilities/StudioLightPreviewRestoration.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLightPreviewRestoration.swift)
- A [Utilities/StudioLiveTaskSource.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioLiveTaskSource.swift)
- A [Utilities/StudioPresentationController.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioPresentationController.swift)
- A [Utilities/StudioResourceConflictReadiness.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioResourceConflictReadiness.swift)
- A [Utilities/StudioResourceInspectorModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioResourceInspectorModel.swift)
- A [Utilities/StudioRestoreInspectorModel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioRestoreInspectorModel.swift)
- A [Utilities/StudioScreenArtworkPlan.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioScreenArtworkPlan.swift)
- A [Utilities/StudioTaskLightMonitor.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/StudioTaskLightMonitor.swift)
- A [Utilities/SystemPermissionProbe.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/SystemPermissionProbe.swift)
- A [Utilities/TaskForegroundBridge.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/TaskForegroundBridge.swift)
- A [Utilities/TerminalFocusAccess.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/TerminalFocusAccess.swift)
- A [Utilities/TerminalForegroundSource.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/TerminalForegroundSource.swift)
- A [Utilities/TerminalSelectionQuery.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/TerminalSelectionQuery.swift)
- A [Utilities/VoiceHandoffHost.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/VoiceHandoffHost.swift)
- A [Utilities/VoicePasteTarget.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/VoicePasteTarget.swift)
- M [Utilities/VoiceRelayService.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/VoiceRelayService.swift)
- M [Utilities/VoiceStatusHUDController.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Utilities/VoiceStatusHUDController.swift)

### Views · 45

- M [Views/AhaKeyStudioView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/AhaKeyStudioView.swift)
- A [Views/AppUpdateCard.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/AppUpdateCard.swift)
- M [Views/ContentView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/ContentView.swift)
- M [Views/DeviceInfoView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/DeviceInfoView.swift)
- M [Views/FirmwareFlasherView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/FirmwareFlasherView.swift)
- A [Views/KeyCaptureOverlay.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/KeyCaptureOverlay.swift)
- M [Views/KeyMappingView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/KeyMappingView.swift)
- A [Views/KeyboardWriteResultAlert.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/KeyboardWriteResultAlert.swift)
- A [Views/LivePermissionRefresh.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/LivePermissionRefresh.swift)
- A [Views/MacroStepsEditor.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/MacroStepsEditor.swift)
- A [Views/MultitaskLightCanvas.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/MultitaskLightCanvas.swift)
- M [Views/OLEDManagerView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/OLEDManagerView.swift)
- A [Views/OrdinaryKeySettingsView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/OrdinaryKeySettingsView.swift)
- A [Views/PermissionSetupGuide.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/PermissionSetupGuide.swift)
- A [Views/SideSwitchSettingsView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/SideSwitchSettingsView.swift)
- A [Views/StandbySettingsView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StandbySettingsView.swift)
- A [Views/StudioDeferredVoiceTranscriptList.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioDeferredVoiceTranscriptList.swift)
- A [Views/StudioDeviceInspectorView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioDeviceInspectorView.swift)
- A [Views/StudioDeviceScreenView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioDeviceScreenView.swift)
- A [Views/StudioDeviceThemeRow.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioDeviceThemeRow.swift)
- A [Views/StudioFactoryResetSheet.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioFactoryResetSheet.swift)
- A [Views/StudioFirmwareSupportMessage.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioFirmwareSupportMessage.swift)
- A [Views/StudioHelpCenterSheet.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioHelpCenterSheet.swift)
- A [Views/StudioHookVerificationView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioHookVerificationView.swift)
- A [Views/StudioInspectorSection.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioInspectorSection.swift)
- A [Views/StudioK1InitializationView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioK1InitializationView.swift)
- A [Views/StudioKeyboardWriteLabel.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioKeyboardWriteLabel.swift)
- A [Views/StudioKimiInstanceInspectionView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioKimiInstanceInspectionView.swift)
- A [Views/StudioKimiPermissionsView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioKimiPermissionsView.swift)
- A [Views/StudioLCDForegroundOption.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioLCDForegroundOption.swift)
- A [Views/StudioLeverPositionEditor.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioLeverPositionEditor.swift)
- A [Views/StudioLightEffectPicker.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioLightEffectPicker.swift)
- A [Views/StudioLightInspectorView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioLightInspectorView.swift)
- A [Views/StudioMultitaskLightView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioMultitaskLightView.swift)
- A [Views/StudioNoticeCard.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioNoticeCard.swift)
- A [Views/StudioResourceInspectorView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioResourceInspectorView.swift)
- A [Views/StudioScreenSummaryView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioScreenSummaryView.swift)
- A [Views/StudioStatusHookIcon.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioStatusHookIcon.swift)
- A [Views/StudioSupportEntry.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/StudioSupportEntry.swift)
- M [Views/UnifiedAhaKeyOnboardingView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/UnifiedAhaKeyOnboardingView.swift)
- A [Views/VoiceHandoffSettingsView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/VoiceHandoffSettingsView.swift)
- A [Views/WS3DisplaySettingsView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/WS3DisplaySettingsView.swift)
- A [Views/WS3LightCatalogView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/WS3LightCatalogView.swift)
- A [Views/WS3ResourceUploadView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/WS3ResourceUploadView.swift)
- A [Views/WS3TaskOverviewView.swift](https://github.com/AhakeyAI/desktop/blob/e25e23fbc58d5b0c67b2ff31269cb85b00befdb3/ahakeyconfig-mac/Sources/Views/WS3TaskOverviewView.swift)

## 附录 D · 其他变更目录

| 范围 | 变更路径数 | 主要内容 |
| --- | ---: | --- |
| `.github/` | 3 | CI、候选版发布与已验证产物提升 |
| `README.md` | 1 | 项目说明 |
| `ahakeyconfig-mac/Sources/` | 241 | macOS 主程序、后台、协议、视图与系统适配 |
| `ahakeyconfig-mac/Tests/` | 178 | Swift 回归测试与协议向量 |
| `ahakeyconfig-mac/Resources/` | 43 | 帮助内容及插图、安装器资源、设备默认画面、图标、本地化与固件工具 |
| `ahakeyconfig-mac/Packaging/` | 2 | 安装打包资源 |
| `ahakeyconfig-mac/Prototypes/` | 8 | 界面原型与交互样例 |
| `ahakeyconfig-mac/scripts/` | 26 | 构建、签名、公证核验及回归脚本 |
| `ahakeyconfig-win-java/` | 1 | 固件更新测试 |
| `docs/` | 329 | 适配规格、WBS 与版本化验收记录 |
| 其他 macOS 项目文件 | 1 | `ahakeyconfig-mac/Package.swift` |
