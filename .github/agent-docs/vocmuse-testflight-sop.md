# 声沐（VocMuse）国区 TestFlight 上架 SOP

本文记录声沐 iOS 国区版本从代码准备到 TestFlight 上传的实际流程，也包含从零创建 Apple 发布资料和提交正式审核的步骤。目标是让第一次接触 iOS 发布的人知道每一步在哪里做、看到什么结果，以及什么时候需要账号持有人介入。

## 全流程总览

```mermaid
flowchart LR
    A[Apple Developer 账号] --> B[Bundle ID 与能力]
    B --> C[App Store Connect App 记录]
    C --> D[Xcode 配置与归档]
    D --> E[TestFlight 上传]
    E --> F[处理与测试]
    F --> G[商店资料与隐私信息]
    G --> H[选择构建并提交审核]
    H --> I[审核通过后发布]
```

本文不嵌入固定界面截图。Apple 页面和 Xcode 界面会随版本变化，文档使用官方页面链接、菜单路径和成功标志，维护成本更低。

## 从零开始的完整上架流程

### A. 加入 Apple Developer Program

1. 准备一个开启双重认证的 Apple 账号。
2. 在 [Apple Developer Program enrollment](https://developer.apple.com/account) 开始注册。
3. 选择个人或组织身份。
4. 完成身份、联系方式和付款流程。
5. 等待会员资格生效，并确认可以进入 Certificates, Identifiers & Profiles。

账号主体会影响 App Store 的卖家名称。个人或个体户账号会显示个人法定姓名，组织账号会显示组织法定名称。公司运营应用时，应在发布前确认这个显示结果符合运营安排。

### B. 创建 Bundle ID 和开发能力

在 [Apple Developer Identifiers](https://developer.apple.com/account/resources/identifiers/list) 中：

1. 创建 App ID，类型选择 **App IDs → App**。
2. 填写唯一的 Bundle ID，例如 `com.vocmuse.ios`。
3. 按应用实际功能启用 Push Notifications、Sign in with Apple、Associated Domains、App Groups 等能力。
4. 为 Widget 或其他扩展分别创建 Bundle ID。
5. 保存后回到 Xcode，确认工程中的 Bundle ID 与 Apple Developer 页面完全一致。

### C. 准备证书和签名

新手优先使用 Xcode 自动管理签名：

1. Xcode → **Settings → Apple Accounts** 登录 Apple 账号。
2. 打开 `app/ios/Runner.xcworkspace`。
3. 选择 Runner target → **Signing & Capabilities**。
4. 勾选 **Automatically manage signing**。
5. Team 选择付费开发者团队。
6. 检查主 App 和扩展的 Bundle ID。

如果自动签名无法修复，才进入 Apple Developer 的 Certificates、Profiles 页面手动创建证书和描述文件。不要为了消除某个编辑器红色提示而删除现有证书或切换到 Personal Team。

### D. 创建 App Store Connect App 记录

在 [App Store Connect](https://appstoreconnect.apple.com/apps) 中：

1. 点击左上角 **+ → New App**。
2. 平台选择 **iOS**。
3. 填写 App 名称、主要语言、Bundle ID 和 SKU。
4. 选择用户访问范围。
5. 点击 **Create**。

Apple 要求先创建 App 记录，再上传构建。创建后应用通常处于 **Prepare for Submission** 状态。

### E. 填写商店基础资料

进入 App Store Connect 的 App 页面，至少准备：

- App 名称和副标题
- 主要语言和本地化文本
- App 图标
- iPhone 截图，必要时补充 iPad 截图
- 描述、关键词和宣传文本
- 技术支持 URL
- 隐私政策 URL
- 年龄分级
- 主要类别和次要类别
- 版权信息
- App 审核联系信息、审核备注和测试账号
- 中国大陆销售范围和价格设置

如果应用需要登录，审核备注中应提供可用的审核账号、登录步骤和关键功能入口。不要让审核员必须自行注册、等待人工审批或依赖无法访问的服务。

### F. 填写 App Privacy 和合规信息

在 App Store Connect 的 **App Privacy** 中，按应用和第三方 SDK 的真实行为填写数据类型、用途、是否与用户关联以及是否用于追踪。隐私政策 URL 必须可以正常访问。

对于 VocMuse，至少核对录音、语音转写、聊天内容、账号标识、设备标识、诊断数据、联系人、日历、健康数据和位置信息是否实际收集或发送。AI 服务商和数据跨境路径必须以生产配置和合同为依据。

上传构建后还要完成出口合规问题。若 TestFlight 显示 **Missing Compliance**，进入构建详情回答加密使用问题或上传已批准的说明。

### G. 上传 TestFlight 构建

按照本文第 3 至第 9 节完成归档、签名检查、Xcode 上传和构建处理。

### H. 测试与修复

1. 先添加内部测试员，验证登录、录音、转写、聊天、分享、通知和深链。
2. 修复阻塞问题后再邀请外部测试员。
3. 外部测试的第一个构建可能需要 Apple Beta App Review。
4. 记录测试反馈、崩溃和关键设备兼容性问题。

### I. 正式提交 App Review

1. 在 App Store Connect 的版本页面填写全部必填元数据。
2. 在 Build 区域点击 `+`，选择已处理完成的构建。
3. 确认审核备注、演示账号、隐私信息和出口合规均完成。
4. 点击 **Add for Review**。
5. 在草稿提交页面点击 **Submit for Review**。
6. 在 App Store Connect 观察 `Waiting for Review`、`In Review`、`Pending Developer Release` 或拒审状态。
7. 审核通过后选择自动发布、手动发布或分阶段发布。

正式上架前要再次确认中国大陆销售范围、价格、隐私政策和应用名称。

## 3. 新手快速流程

第一次操作时，按下面顺序执行。每一步都先确认上一行的结果，再继续。

1. 确认 Apple Developer 账号已经加入付费开发者计划。
2. 确认 App Store Connect 中已经创建“声沐”，并且 Bundle ID 是 `com.vocmuse.ios`。
3. 在 Xcode 打开 `app/ios/Runner.xcworkspace`，不要打开 `.xcodeproj`。
4. 选择发布 Scheme `prod`，确认运行目标不是普通真机运行目标。
5. 运行项目规定的构建配置验证。
6. 选择 **Product → Archive**。归档成功后，Xcode 会打开 Organizer。
7. 在 Organizer 选择最新的 `VocMuse` 归档，点击 **Distribute App → App Store Connect → Distribute**。
8. 等待出现 **Upload completed**，再点击 **Done**。
9. 打开 [App Store Connect TestFlight](https://appstoreconnect.apple.com/apps/6850195935/testflight/ios)，等待构建处理完成。
10. 构建状态变为可测试后，再添加测试员。

新手不应直接点击 **Product → Run** 代替 Archive。Run 只用于本机调试，不能产生 TestFlight 构建。

## 3.1 操作前需要准备的内容

开始前需要用户本人准备或确认：

- Apple 账号已登录 Xcode，并能看到付费开发者团队。
- App Store Connect 已登录同一团队。
- 应用名称、Bundle ID、版本号和构建号已经确定。
- 后端生产地址、隐私政策、服务条款和支持页面已经可用。
- AI 服务商、数据流向和隐私告知已经确认。
- 如果 Apple 弹出双重认证、协议确认或验证码，必须由账号持有人本人完成。

本 SOP 说明完整发布路径，但不代替 Apple 账号注册、付款、协议签署和 APP 备案的实际办理。涉及验证码、协议确认和最终提交的步骤需要账号持有人本人完成。

## 4. 发布信息

- 应用名称：声沐
- 英文名称：VocMuse
- Bundle ID：`com.vocmuse.ios`
- Widget Bundle ID：`com.vocmuse.ios.widget`
- App Group：`group.com.vocmuse.ios`
- App Store Connect App ID：`6850195935`
- 当前构建：`1.0.0 (1)`
- 发布分支：`codex/hollamuse-cn-release`
- 发布范围：中国大陆
- 构建方式：本地 Xcode
- CI：本次未使用 Codemagic

不要把 Apple 密码、App 专用密码、API 私钥或验证码写入文档和仓库。

## 5. 发布前准备

### 5.1 Apple 账号和团队

在 Xcode 的 **Settings → Apple Accounts** 检查登录账号和团队。

本次确认结果如下：

- Apple 账号：`alwka@foxmail.com`
- 开发者团队：`XUEZHI HUANG`
- Team ID：`Y672A4HMJL`
- Xcode 中的团队角色：`Admin`
- App Store Connect 中的角色：`账户持有人、管理`
- 已注册测试设备：2 台

在 App Store Connect 中确认应用记录已经创建，并且 Bundle ID 与 Xcode 一致。

### 5.2 Apple Developer 配置

在 Apple Developer 的 Identifiers 页面确认以下资源存在并已启用所需能力：

- `com.vocmuse.ios`
- `com.vocmuse.ios.widget`
- App Groups
- Push Notifications
- Sign in with Apple
- Associated Domains

如果应用使用 Widget、推送、App Groups 或 Sign in with Apple，这些能力需要使用付费开发者团队签名。

### 5.3 国区构建配置

在归档前确认：

- 使用 `prod` scheme 和国区发布配置
- Bundle ID 为 `com.vocmuse.ios`
- 生产环境 API 地址正确
- 国区版本不会把 Firebase 配置文件打进最终包
- 国区版本的登录、通知和后端 PostgreSQL 配置符合当前产品方案
- 隐私政策、服务条款、支持页面可以访问
- AI 数据流和隐私告知已经核实，不能根据代码猜测实际模型服务商

## 6. 本地验证

### 6.1 查看分支和工作区

```bash
git status --short --branch
git log --oneline -5
```

发布前工作区应当清洁，或者明确知道每个未提交文件的用途。

### 6.2 构建配置验证

使用项目中已有的国区构建验证脚本。命令以当前分支和 `app/AGENTS.md` 的说明为准。例如：

```bash
cd /Users/cq/code/EIFA
bash app/scripts/validate_mobile_build_config.sh --flavor prod --profile mobile_beta
```

如果项目提供更具体的国区验证脚本，优先使用该脚本。

### 6.3 选择正确的 Scheme 和目标

在 Xcode 顶部工具栏检查：

- Scheme 选择 `prod`。
- 归档动作使用 iOS 真机或 **Any iOS Device ( arm64 )** 目标。
- 不要使用 `dev` Scheme 归档国区 TestFlight 包。

如果顶部没有 `prod` Scheme，先检查项目配置和当前分支，不要临时猜一个 Scheme 继续上传。

### 6.4 版本号和构建号

在归档前确认 `Marketing Version` 和 `Current Project Version`。同一个版本号不能重复上传相同构建号。

- 版本号示例：`1.0.0`
- 构建号示例：`1`
- 如果 App Store Connect 已存在 `1.0.0 (1)`，下一次上传至少要把构建号改成 `2`。

### 6.5 归档和导出

使用 Xcode 打开 `app/ios/Runner.xcworkspace`，选择发布 scheme，执行：

1. **Product → Archive**
2. 在 Organizer 中选择归档
3. 点击 **Distribute App**
4. 选择 **App Store Connect**
5. 先完成导出或让 Xcode 直接进入上传流程

本次实际生成并验证过的产物如下：

- 归档：`/tmp/vocmuse-release.Im0SqGng/VocMuseCN.xcarchive`
- IPA：`/tmp/vocmuse-release.Im0SqGng/export2/VocMuse.ipa`

临时目录中的旧归档不要重复使用。以最后一次签名验证通过的归档和 IPA 为准。

## 7. IPA 签名检查

上传前至少检查以下项目：

- App 的 Bundle ID 为 `com.vocmuse.ios`
- Widget 的 Bundle ID 为 `com.vocmuse.ios.widget`
- Team ID 为 `Y672A4HMJL`
- App Group 正确
- 生产 APNs entitlement 正确
- Associated Domains 正确
- IPA 中没有不应随国区版本发布的 Firebase 配置

可以使用 `codesign`、`security cms -D` 和 `unzip` 检查签名和 embedded provisioning profile。不要只根据 Xcode 当前编辑器中的红色提示判断最终归档是否可上传，必须以最终归档和 IPA 的签名检查结果为准。

## 8. Xcode 上传流程

1. 打开 Xcode 的 **Window → Organizer**。
2. 在 **Archives** 中选择 `VocMuse` 的 `1.0.0 (1)` 归档。
3. 点击 **Distribute App**。
4. 选择 **App Store Connect**。
5. 点击 **Distribute**，等待 Xcode 完成分析、重签名、生成 IPA 和上传。
6. 看到 **Upload completed** 后点击 **Done**。

本次实际上传结果是：

- 上传成功，App Store Connect 已接收构建。
- Xcode 报告了第三方蓝牙框架缺少 dSYM 的警告。
- 警告涉及 `JLBmpConvertKit.framework`、`JLDialUnit.framework`、`JLLogHelper.framework`、`JL_AdvParse.framework`、`JL_BLEKit.framework`、`JL_HashPair.framework` 和 `JL_OTALib.framework`。
- 这些警告不阻止 TestFlight 构建上传，但会影响这些框架崩溃日志的符号化。后续可以单独补充对应 dSYM。

## 9. App Store Connect 检查

### 9.1 处理中的正常状态

上传完成后，构建可能依次显示以下状态：

- `Processing` 或“正在处理”：Apple 正在检查包内容。
- “缺少出口合规信息”：需要在 TestFlight 构建详情中回答加密问题。
- “可测试”或 `Ready to Test`：可以添加测试员。
- `Invalid Binary` 或“无效二进制”：需要打开构建详情查看具体错误，不能只看 Xcode 的上传成功提示。

处理期间不要重复上传同一个构建号，也不要删除当前归档。

### 9.2 处理完成后的页面操作

上传完成后打开：

[App Store Connect TestFlight](https://appstoreconnect.apple.com/apps/6850195935/testflight/ios)

检查路径：

1. 进入 **TestFlight**。
2. 选择 **iOS**。
3. 查看版本 `1.0.0`。
4. 等待 Build `1` 从“正在处理”变为可测试状态。
5. 如果有导出合规、测试信息或 Beta 审核提示，按页面要求补全。
6. 添加内部或外部测试人员，并通过 TestFlight 邀请测试。

Xcode Organizer 只能确认归档、签名和上传结果。构建是否处理完成、是否能添加测试员，必须以 App Store Connect TestFlight 页面为准。

## 10. App Store Connect 处理完成后的测试流程

1. 在 TestFlight 的构建详情中完成出口合规问卷。
2. 如果只给团队成员测试，进入内部测试组并添加已有 App Store Connect 用户。
3. 如果邀请外部人员，创建外部测试组，填写测试说明，并等待 Apple 对外部测试的必要审核。
4. 测试员通过 TestFlight 邀请安装。
5. 首次测试先验证登录、录音、转写、聊天、分享链接和通知等国区核心路径。

## 11. 本次遇到的问题和处理方式

### 11.1 Xcode 显示 Personal Team 能力错误

Xcode 的 Signing & Capabilities 页面一度显示 `XUEZHI HUANG (Personal Team)`，并提示 Personal Team 不支持推送、Associated Domains、Sign in with Apple 等能力。

处理方式：

- 不删除账号或证书。
- 不根据编辑器页面的错误直接判定上传失败。
- 在 Xcode Settings 的 Apple Accounts 中确认付费开发者团队。
- 以最终归档和 IPA 中的 Team ID、entitlements、签名结果为准。
- 本次最终 IPA 使用的是 `Y672A4HMJL`，签名和导出均成功。

### 11.2 Organizer 初次显示 No Archives

归档文件已经存在，但 Organizer 初次打开时显示 `No Archives`。

处理方式：

1. 将最终 `.xcarchive` 放入标准目录：

   ```text
   ~/Library/Developer/Xcode/Archives/YYYY-MM-DD/
   ```

2. 完全退出并重新打开 Xcode。
3. 再次打开 **Window → Organizer → Archives**。
4. 确认归档出现后再分发。

### 11.3 上传时出现 dSYM 警告

第三方二进制框架缺少对应 dSYM 时，Xcode 可能显示 `Upload Symbols Failed`。本次上传仍然完成，警告没有阻止 App Store Connect 接收构建。

后续如果需要完整崩溃符号化，再单独向 SDK 提供方索取匹配 UUID 的 dSYM，并补充到崩溃分析系统。

### 11.4 AI 服务和隐私告知不能凭猜测确定

代码中存在历史上的 AI 告知内容，但它不等同于生产环境的真实路由。发布前要从服务器生产配置、服务商合同和实际请求链路确认：

- 转写服务商
- 摘要服务商
- 聊天模型服务商
- 数据是否跨境传输
- 是否用于模型训练
- 用户授权和隐私政策中的披露内容

如果实际路由或告知文案发生变化，需要先更新隐私告知和应用文案，再重新归档上传。

## 12. 完成标准

一次 TestFlight 上传完成后，满足以下条件才算结束：

- [ ] App Store Connect 应用记录存在
- [ ] Bundle ID 和 Team ID 正确
- [ ] 归档签名检查通过
- [ ] Xcode 显示 Upload completed
- [ ] App Store Connect TestFlight 页面出现目标构建
- [ ] 构建处理状态为可测试
- [ ] 导出合规和测试信息已完成
- [ ] 测试人员能够收到邀请并安装
- [ ] 已记录剩余警告，例如缺少第三方 dSYM
- [ ] AI 服务商、数据流和隐私告知已经核实

## 13. 失败时的排查顺序

1. 先确认使用的是正确分支和最新归档。
2. 检查 IPA 的 Bundle ID、Team ID 和 entitlements。
3. 检查 Xcode Apple Accounts 中的付费开发者团队。
4. 检查 App Store Connect 中的应用记录和 Bundle ID。
5. 检查 Xcode Organizer 的具体错误文本。
6. 区分阻止上传的错误和只影响符号化的 dSYM 警告。
7. 上传成功后，以 App Store Connect 的处理结果为最终依据。

