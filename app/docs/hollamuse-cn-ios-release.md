# Hollamuse 中国大陆 iOS 发布配置

首发为免费版，保留转写、摘要和聊天。Codemagic 运行 `hollamuse-cn-ios-testflight` 时读取 `hollamuse_cn_ios` 环境变量组，校验配置后构建 App Store 分发签名的 IPA，并上传 TestFlight。正式分发地区和上线时间在 App Store Connect 单独设置。

## 从哪里获取配置

| Codemagic 变量或凭据 | 来源 |
| --- | --- |
| `HOLLAMUSE_IOS_BUNDLE_ID` | 在 Hollamuse 所属的 Apple Developer 团队打开 Certificates, Identifiers & Profiles → Identifiers，注册明确的 App ID。同一团队下还需注册主 ID 加 `.widget`。主 App 开启 Sign in with Apple、Push Notifications、Associated Domains、App Groups、HealthKit、Hotspot Configuration 和 Access Wi-Fi Information。主 App 和 Widget 加入 `group.<Bundle ID>`。|
| `HOLLAMUSE_APPLE_TEAM_ID` | Apple Developer → Account → Membership details 中的 10 位 Team ID。|
| `HOLLAMUSE_APP_STORE_ID` | 使用正式 Bundle ID 在 App Store Connect → Apps 创建 Hollamuse 后，从 App Information 复制数字 Apple ID。|
| `HOLLAMUSE_API_BASE_URL` | 从国内生产部署、网关和 DNS 配置取面向 iOS 的 HTTPS API 根地址。它同时用于 REST 和语音 WebSocket。后端要信任此 App 所用的 Firebase 项目。|
| `HOLLAMUSE_SHARE_BASE_URL` | 从分享页生产部署取 HTTPS 根地址。后端分享链接应使用同一地址。该域名部署 `/.well-known/apple-app-site-association`，填入正式 Team ID 和 Bundle ID，并覆盖实际分享路由。|
| `HOLLAMUSE_PRIVACY_URL`、`HOLLAMUSE_TERMS_URL`、`HOLLAMUSE_SUPPORT_URL` | 在 Hollamuse 官网上发布 App 隐私政策、服务条款和支持页，填写各自的公开 HTTPS 地址。隐私政策应覆盖录音、转写、摘要、聊天、实际服务商、数据保存及删除方式。|
| `HOLLAMUSE_HELP_URL`、`HOLLAMUSE_SHOP_URL`、`HOLLAMUSE_DEVELOPER_DOCS_URL`（可选） | 填 Hollamuse 帮助中心、设备购买页和开发文档的 HTTPS 地址。帮助和开发文档留空时隐藏入口，购买页留空时打开 Hollamuse 官网。|
| `HOLLAMUSE_GOOGLE_SERVICE_INFO_PLIST` | Firebase Console → Project settings → Your apps，下载与正式 Bundle ID 对应的 Hollamuse iOS `GoogleService-Info.plist`，将完整 XML 填入变量组。配置 APNs 和仍在使用的 Firebase 服务。国区 Apple 登录由 Hollamuse 后端验证。|
| `HOLLAMUSE_AI_DISCLOSURE_ZH`、`HOLLAMUSE_AI_DISCLOSURE_EN`、`HOLLAMUSE_AI_CONSENT_VERSION` | 根据生产路由和服务商合同确认中英文告知。写清录音、转写文本和聊天内容会发给谁、用于什么，以及生产启用的回退服务。服务商或用途变化时更新告知并提升版本，应用会重新征求同意。|
| `HOLLAMUSE_ES100_HEALTH_METRICS` | 从 [ES100 真机验收记录](../lib/services/es100/DEVICE_API_COVERAGE.md) 取已通过的指标，逗号分隔。留空则关闭 ES100 健康指标。可填 `heart,oxygen,bloodPressure,stress,mood,hrv,steps,calories,sleep` 中已验收的项目。|
| `HOLLAMUSE_BUILD_VERSION`、`HOLLAMUSE_BUILD_NUMBER` | 填计划发布的三段式版本号和新的正整数构建号。后续构建号参考 App Store Connect 的 TestFlight 构建列表递增。|
| App Store Connect 集成和分发签名 | 在 Codemagic 配置名为 `hollamuse` 的 App Store Connect 集成。分发证书引用名用 `hollamuse_cn_distribution`，App Store 分发描述文件引用名分别用 `hollamuse_cn_app`、`hollamuse_cn_widget`。首包只包含 iPhone App 和 Widget，不包含 Watch App。|

## 首包验收

- 在中国大陆网络用 iPhone 验证 Apple 登录、Firebase 会话刷新、推送和账号注销。确认 Apple 授权撤销及后端删除流程均成功。
- 用 iPhone 和 ES100 验证配对、电量、录音导入、断网后补传、摘要和聊天。开启健康指标前，按验收表核对该指标在目标固件上的值、单位和时间。
- 检查 Xcode 隐私报告和 IPA 内第三方 SDK 的隐私清单与适用的签名。项目清单声明了本项目的 Required Reason API 用途。提交时按生产实际的数据流填写 App Store Connect 的 App 隐私表单，包含独立的 Apple Health 集成。
- 中国大陆发行所需的 App 备案信息在 App Store Connect 单独填写。审核备注中提供可用的访问方式、录音设备连接步骤和可复现的审核路径。
- 首发包含 AI 聊天。按 [Apple 的中国大陆合规说明](https://developer.apple.com/cn/help/app-store-connect/reference/app-information/app-and-compliance-information) 准备生成合成服务声明、生产所用大模型或算法的备案信息，以及第三方技术的授权或使用协议。

## 国内后端的品牌配置

在国内 API 容器设置 `HOLLAMUSE_CN_RELEASE=true`。如果聊天经过单独部署的 LLM gateway，也在该容器设置同一变量。默认聊天身份和产品问答会使用 Hollamuse。配置服务端 `OMI_SHARE_BASE_URL` 为与 iOS 打包一致的 Hollamuse 分享域名。启用会议摘要邮件时，设置 `SHARE_EMAIL_FROM_ADDRESS` 为邮件服务已验证的 Hollamuse 发件地址。


## 国区登录服务

使用 `backend/deploy/hollamuse.compose.yaml` 部署时，设置 `HOLLAMUSE_API_ORIGIN` 与打包的 `HOLLAMUSE_API_BASE_URL` 相同，使用 HTTPS 根地址且末尾不加斜杠。将 `HOLLAMUSE_APPLE_CLIENT_ID` 设为正式 `HOLLAMUSE_IOS_BUNDLE_ID`。分别生成随机的 `HOLLAMUSE_POSTGRES_PASSWORD` 和 `HOLLAMUSE_OTP_KEY`，各使用至少 32 字节。数据库卷 `accounts` 保存用户及会话，需与录音卷一起备份。

在镜像外的 `HOLLAMUSE_BACKEND_ENV` 文件配置以下服务端参数。

- 火山引擎短信 SendSms 使用 `VOLCENGINE_ACCESS_KEY_ID`、`VOLCENGINE_SECRET_ACCESS_KEY`、`SMS_ACCOUNT`（消息组 ID）、`SMS_SIGN_NAME`（已审核签名）、`SMS_TEMPLATE_ID`（验证码模板 ID）。模板参数为 `${code}`，六位数字，五分钟有效。`HOLLAMUSE_SMS_DAILY_LIMIT` 默认 500 次。反向代理需正确传递客户端 IP，并限制可信代理来源。
- Apple 账号注销使用 `HOLLAMUSE_APPLE_TEAM_ID`、`HOLLAMUSE_APPLE_KEY_ID` 和 `HOLLAMUSE_APPLE_PRIVATE_KEY`（PEM，支持字面量 `\n`）。

同一手机号或同一 Apple 身份再次登录会使用原用户 ID。两种方式分别建号，国区首次部署使用空数据库和新存储卷，跳过已有 Firebase 账号、开发环境录音和历史业务数据的导入。会话有效期 30 天。离线退出后本机清除凭据，服务端对应会话会在到期时失效。
