# 声沐（VocMuse）国区 TestFlight 上架 SOP

本文记录声沐 iOS 国区版本从代码准备到 TestFlight 上传的实际流程。目标是上传到 App Store Connect 的 TestFlight，暂不提交正式 App Store 审核。

## 0. 新手快速流程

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

## 0.1 操作前需要准备的内容

开始前需要用户本人准备或确认：

- Apple 账号已登录 Xcode，并能看到付费开发者团队。
- App Store Connect 已登录同一团队。
- 应用名称、Bundle ID、版本号和构建号已经确定。
- 后端生产地址、隐私政策、服务条款和支持页面已经可用。
- AI 服务商、数据流向和隐私告知已经确认。
- 如果 Apple 弹出双重认证、协议确认或验证码，必须由账号持有人本人完成。

本 SOP 不包含 Apple 账号注册、付款、协议签署、APP 备案或正式 App Store 审核提交。

## 1. 发布信息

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

## 2. 发布前准备

### 2.1 Apple 账号和团队

在 Xcode 的 **Settings → Apple Accounts** 检查登录账号和团队。

本次确认结果如下：

- Apple 账号：`alwka@foxmail.com`
- 开发者团队：`XUEZHI HUANG`
- Team ID：`Y672A4HMJL`
- Xcode 中的团队角色：`Admin`
- App Store Connect 中的角色：`账户持有人、管理`
- 已注册测试设备：2 台

在 App Store Connect 中确认应用记录已经创建，并且 Bundle ID 与 Xcode 一致。

### 2.2 Apple Developer 配置

在 Apple Developer 的 Identifiers 页面确认以下资源存在并已启用所需能力：

- `com.vocmuse.ios`
- `com.vocmuse.ios.widget`
- App Groups
- Push Notifications
- Sign in with Apple
- Associated Domains

如果应用使用 Widget、推送、App Groups 或 Sign in with Apple，这些能力需要使用付费开发者团队签名。

### 2.3 国区构建配置

在归档前确认：

- 使用 `prod` scheme 和国区发布配置
- Bundle ID 为 `com.vocmuse.ios`
- 生产环境 API 地址正确
- 国区版本不会把 Firebase 配置文件打进最终包
- 国区版本的登录、通知和后端 PostgreSQL 配置符合当前产品方案
- 隐私政策、服务条款、支持页面可以访问
- AI 数据流和隐私告知已经核实，不能根据代码猜测实际模型服务商

## 3. 本地验证

### 3.1 查看分支和工作区

```bash
git status --short --branch
git log --oneline -5
```

发布前工作区应当清洁，或者明确知道每个未提交文件的用途。

### 3.2 构建配置验证

使用项目中已有的国区构建验证脚本。命令以当前分支和 `app/AGENTS.md` 的说明为准。例如：

```bash
cd /Users/cq/code/EIFA
bash app/scripts/validate_mobile_build_config.sh --flavor prod --profile mobile_beta
```

如果项目提供更具体的国区验证脚本，优先使用该脚本。

### 3.3 选择正确的 Scheme 和目标

在 Xcode 顶部工具栏检查：

- Scheme 选择 `prod`。
- 归档动作使用 iOS 真机或 **Any iOS Device ( arm64 )** 目标。
- 不要使用 `dev` Scheme 归档国区 TestFlight 包。

如果顶部没有 `prod` Scheme，先检查项目配置和当前分支，不要临时猜一个 Scheme 继续上传。

### 3.4 版本号和构建号

在归档前确认 `Marketing Version` 和 `Current Project Version`。同一个版本号不能重复上传相同构建号。

- 版本号示例：`1.0.0`
- 构建号示例：`1`
- 如果 App Store Connect 已存在 `1.0.0 (1)`，下一次上传至少要把构建号改成 `2`。

### 3.5 归档和导出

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

## 4. IPA 签名检查

上传前至少检查以下项目：

- App 的 Bundle ID 为 `com.vocmuse.ios`
- Widget 的 Bundle ID 为 `com.vocmuse.ios.widget`
- Team ID 为 `Y672A4HMJL`
- App Group 正确
- 生产 APNs entitlement 正确
- Associated Domains 正确
- IPA 中没有不应随国区版本发布的 Firebase 配置

可以使用 `codesign`、`security cms -D` 和 `unzip` 检查签名和 embedded provisioning profile。不要只根据 Xcode 当前编辑器中的红色提示判断最终归档是否可上传，必须以最终归档和 IPA 的签名检查结果为准。

## 5. Xcode 上传流程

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

## 6. App Store Connect 检查

### 6.1 处理中的正常状态

上传完成后，构建可能依次显示以下状态：

- `Processing` 或“正在处理”：Apple 正在检查包内容。
- “缺少出口合规信息”：需要在 TestFlight 构建详情中回答加密问题。
- “可测试”或 `Ready to Test`：可以添加测试员。
- `Invalid Binary` 或“无效二进制”：需要打开构建详情查看具体错误，不能只看 Xcode 的上传成功提示。

处理期间不要重复上传同一个构建号，也不要删除当前归档。

### 6.2 处理完成后的页面操作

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

## 7. App Store Connect 处理完成后的测试流程

1. 在 TestFlight 的构建详情中完成出口合规问卷。
2. 如果只给团队成员测试，进入内部测试组并添加已有 App Store Connect 用户。
3. 如果邀请外部人员，创建外部测试组，填写测试说明，并等待 Apple 对外部测试的必要审核。
4. 测试员通过 TestFlight 邀请安装。
5. 首次测试先验证登录、录音、转写、聊天、分享链接和通知等国区核心路径。

## 8. 本次遇到的问题和处理方式

### 7.1 Xcode 显示 Personal Team 能力错误

Xcode 的 Signing & Capabilities 页面一度显示 `XUEZHI HUANG (Personal Team)`，并提示 Personal Team 不支持推送、Associated Domains、Sign in with Apple 等能力。

处理方式：

- 不删除账号或证书。
- 不根据编辑器页面的错误直接判定上传失败。
- 在 Xcode Settings 的 Apple Accounts 中确认付费开发者团队。
- 以最终归档和 IPA 中的 Team ID、entitlements、签名结果为准。
- 本次最终 IPA 使用的是 `Y672A4HMJL`，签名和导出均成功。

### 7.2 Organizer 初次显示 No Archives

归档文件已经存在，但 Organizer 初次打开时显示 `No Archives`。

处理方式：

1. 将最终 `.xcarchive` 放入标准目录：

   ```text
   ~/Library/Developer/Xcode/Archives/YYYY-MM-DD/
   ```

2. 完全退出并重新打开 Xcode。
3. 再次打开 **Window → Organizer → Archives**。
4. 确认归档出现后再分发。

### 7.3 上传时出现 dSYM 警告

第三方二进制框架缺少对应 dSYM 时，Xcode 可能显示 `Upload Symbols Failed`。本次上传仍然完成，警告没有阻止 App Store Connect 接收构建。

后续如果需要完整崩溃符号化，再单独向 SDK 提供方索取匹配 UUID 的 dSYM，并补充到崩溃分析系统。

### 7.4 AI 服务和隐私告知不能凭猜测确定

代码中存在历史上的 AI 告知内容，但它不等同于生产环境的真实路由。发布前要从服务器生产配置、服务商合同和实际请求链路确认：

- 转写服务商
- 摘要服务商
- 聊天模型服务商
- 数据是否跨境传输
- 是否用于模型训练
- 用户授权和隐私政策中的披露内容

如果实际路由或告知文案发生变化，需要先更新隐私告知和应用文案，再重新归档上传。

## 9. 完成标准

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

## 10. 失败时的排查顺序

1. 先确认使用的是正确分支和最新归档。
2. 检查 IPA 的 Bundle ID、Team ID 和 entitlements。
3. 检查 Xcode Apple Accounts 中的付费开发者团队。
4. 检查 App Store Connect 中的应用记录和 Bundle ID。
5. 检查 Xcode Organizer 的具体错误文本。
6. 区分阻止上传的错误和只影响符号化的 dSYM 警告。
7. 上传成功后，以 App Store Connect 的处理结果为最终依据。

