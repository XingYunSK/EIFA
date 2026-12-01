# ES100 iOS SDK 1.3.1 接口覆盖

来源为供应商 SDK 的头文件与 Omi 的 ES100 桥接代码。接口声明只能确认参数和文档约定，固件能力与成功回包需要在 ES100 上核对。每次验收记录型号、固件、输入、SDK 错误码、设备回包、手环或 App 上的可见结果。

真机已读到电量 90%。设备页曾显示 `-600`，旧版提示没有记录触发指令。新版会在对应行提示不支持，并在日志里区分 `hasHRM` 能力检查与具体 SDK 方法的返回码。

## 第三期验收表

| 功能与供应商接口 | 输入及预期回包 | 当前状态与真机验收 |
| --- | --- | --- |
| 最近一次心率 · `getCurrentDayTotalWorkoutData:`、健康采样帧 | 同一天内按时间取最新有效心率，来源为当天汇总或采样帧 | 已接健康区。使用厂商 Demo 的采样流程并按 `hasHealthExpansion` 选接口，移除了单独用 `hasHRM` 禁用整行的判断。待真机回包 |
| 实时心率 · `onNotifyHRMReal:`、`setRestHeartRateMeasureType:speakerState:block:` | 文档写明开关与静音模式。回调字段的注释标为告警值和时间 | 待确认开启后是否连续回传普通测量值，以及退出、断连时的停止行为 |
| 血氧、血压、情绪、HRV · `getSampleFrameList:endTime:block:`、`getSampleFrameListNew:endTime:block:`、`getSampleDetailData:endTime:index:block:` | 读取当天采样帧，按帧起始时间和分钟偏移计算采样时间，每项显示最新有效值 | 已接健康区。待对照官方 App 的数值和测量时间 |
| 步数与热量 | 步数以当天采样帧的分钟值去重后汇总。热量取当天汇总的 `totalCalorie` 并换算为千卡 | 已接健康区。步数标为今日采样步数，待对照官方总步数与热量。路程字段单位待确认 |
| 科学睡眠 · `getSciSleepModelWithStartTime:endTime:block:` | 读取近七天的 `kSDKQuerySleepDayByDay`，按厂商的 20:00 分界显示最近一天睡眠时长 | 已接健康区。待用一晚跨零点样本验证日期归属、时区和时长 |
| 运动记录 · `getRecordList:endTime:block:`、`getRecordSummary:block:`、`getRecordDetail:block:`、`getRecordDetailModel:block:` | 起止时间读取列表，按运动记录 ID 读摘要。不同运动类型返回不同字段 | 待用已结束的运动核对 ID、时间、距离和时长 |
| 压力 · `downloadStressDataFileModel:endTime:filePath:block:` | 读取近七天，在手机侧筛选时间范围并取最新有效样本 | 已接健康区。待对照压力值与测量时间 |
| 提醒与闹钟 · `getIncomingEnableBlock:`、`getSupportAPPNoticeBlock:`、`getAlarmArrayModel:` | 来电开关，短信和其他 App 通知类型的开关，已启用的闹钟时间 | 设备页已接只读状态，待核对真机 |
| 亮屏时长 · `readLightTime:`、`readLightSetTimeList:`、`setLightTime:Block:` | 先读取当前秒数及设备返回的选项，选择后写入，再读当前秒数 | 已接设备页。待确认能读选项、改值、重连后读回，并比对手环界面及实际亮屏时间 |
| 录音存储 · `getStorageCapacityInfoBlock:` | 无参数。读取 `total` 与 `free`，单位按 SDK 标注为 KB | 已接设备页。读取当前容量后录一段话，再读一次并对照手环。检查已用、剩余和总容量能对应。待真机回包 |
| 勿扰模式 · `readDNDInfo:`、`setDNDInfo:block:` | 读取全天勿扰、定时勿扰、开始和结束时间 | 已接只读状态。分别比对关闭、全天和跨午夜定时的显示。该设置还包含振动及消息提醒字段，真机确认完整回包后再开放修改 |
| 抬腕亮屏、连续心率开关、单位 | 详见索引中的 `ScreenAutoLight`、`ContinueMeasureHeartRateSwitch`、`Unit` | 待核对当前固件和实际回包。验收时先读原值，再写入并重连读回 |
| 录音删除/清空、解绑、恢复出厂、固件升级 | 详见索引中的录音删除、清空、解绑、重置及 OTA | 需单独确认目标设备及数据影响 |

## 真机取样顺序

1. 在 ES100 记下固件版本，保持 iPhone 与手环连接。依次读取当前心率、亮屏时长与设备存储，记录 App 对应行的结果和指令日志。SDK 以 `100000` 表示成功，`-601` 表示回包为空，`-600` 表示指令不受支持。心率行也可能由设备报告的 `hasHRM` 能力关闭。
2. 佩戴手环完成一次心率测量与一次已结束的步行运动。记录手环显示的测量时间、心率、今日总步数和运动起止时间。将同一窗口的历史帧读两次，核对时间和字段是否一致。运动列表以设备记录 ID 核对重复读取结果。
3. 用一晚跨午夜睡眠检查日期归属。核对手环显示的入睡及醒来时间，与 SDK 返回的每夜记录对应。压力取样前先查 `hasPressure`，分别记录有有效样本和无样本时的回包。
4. 亮屏时长从手环返回的选项中另选一项，核对立即读回、手环界面和重连读回三个结果。容量读数则用新录音前后的剩余容量作对照。

## SDK 方法索引

[逐项索引](SDK_METHODS.tsv)包含蓝牙、通用设备、录音和 OTA 四个主接口头文件的方法，列出声明行、App 接入状态和真机验收状态。其他型号专用模块（地图、支付宝、表盘、Wi-Fi 等）的子管理器由对应能力确认后再扩展覆盖。
