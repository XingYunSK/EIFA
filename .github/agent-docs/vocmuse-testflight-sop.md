# 声沐（VocMuse）国区 TestFlight 上架 SOP

本文记录声沐 iOS 国区版本从代码准备到 TestFlight 上传的实际流程。目标是上传到 App Store Connect 的 TestFlight，暂不提交正式 App Store 审核。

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

### 3.3 归档和导出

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

## 7. 本次遇到的问题和处理方式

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

## 8. 完成标准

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

## 9. 失败时的排查顺序

1. 先确认使用的是正确分支和最新归档。
2. 检查 IPA 的 Bundle ID、Team ID 和 entitlements。
3. 检查 Xcode Apple Accounts 中的付费开发者团队。
4. 检查 App Store Connect 中的应用记录和 Bundle ID。
5. 检查 Xcode Organizer 的具体错误文本。
6. 区分阻止上传的错误和只影响符号化的 dSYM 警告。
7. 上传成功后，以 App Store Connect 的处理结果为最终依据。

