# 工作笔记（iOS 移植工程）

这是自用安卓工作笔记（包名 cn.cckdn.note，安卓版 1.8.76）的苹果端移植工程，用 Flutter 写，打包成未签名 IPA 后用巨魔（TrollStore）侧载安装。

## 一、当前完成到哪一步

### 已经移植并通过本地测试的逻辑层

| Dart 文件 | 对应安卓文件 | 作用 |
|---|---|---|
| lib/models/block.dart | Block.java | 图文块（文字/照片） |
| lib/models/note.dart | Note.java | 笔记数据结构、状态文案、人员拼接 |
| lib/models/memo.dart | Memo.java | 备忘数据结构 |
| lib/core/crypto_util.dart | QiniuClient 签名段、Prefs 密码段 | HMAC-SHA1、SHA-256 加盐、Base64URL、随机盐、恢复码 |
| lib/core/location_resolver.dart | LocationResolver.java | 正文自动识别房号/区域名，读数段保留房号 |
| lib/core/prefs.dart | Prefs.java | 七牛凭证、人员/类型/位置名单、模型配置、密码哈希、失败编号等本地设置 |
| lib/core/app_log.dart | AppLog.java | 运行日志（内存 + 文件滚动 + 脱敏） |
| lib/cloud/qiniu_client.dart | QiniuClient.java | 七牛上传/列举/删除/签名/公开链接/编号规则 |
| lib/cloud/llm_client.dart | LlmClient.java | OpenAI 兼容接口提炼短标题 |
| lib/cloud/html_builder.dart | HtmlBuilder.java | 生成分享网页（单条/合并/备忘）和卡片标签 |
| lib/db/note_database.dart | NoteDbHelper.java | 本地 SQLite：笔记表、备忘表，CRUD 与排序 |

本地单元测试 13 条全部通过（位置识别 7 条、密码哈希与七牛编号 6 条）。

### 还没做的部分（按优先级）

1. **界面层（最大块）**：笔记列表、编辑页、详情页、搜索页、重点标记页、备忘列表/编辑/详情、草稿箱、设置页、大图查看器、开屏密码锁。当前 lib/main.dart 还是占位首页。
2. **上传与同步编排**：笔记/备忘的并行上传（高清 + 小图）、写 JSON 和网页、改日期清旧目录残留、云端拉取与增量比对、冲突判定、失败编号跳过。底层七牛接口已就绪，编排流程待补。
3. **图片处理**：拍照/相册选图、双档压缩、缩略图、按需加载。
4. **微信分享（iOS 端）**：需在微信开放平台登记 iOS 应用（Bundle ID cckdn.noteapp）。个人主体能否开通主动卡片分享，安卓端已核实受限，iOS 端同样受限；链接被动卡片标签已随网页生成带上。

## 二、本地怎么验证逻辑层

在装了 Flutter 3.50.4 的机器上：

```
flutter pub get
flutter test
```

> 注意：这台 Linux 云主机只能跑 Dart 单元测试，不能编译 iOS 安装包；iOS 打包必须在 macOS（或云端 Mac）上做。

## 三、怎么出 IPA（云端 Mac，无需买 Mac、无需 99 美元开发者账号）

工程里已配好 GitHub Actions：`.github/workflows/build-ipa.yml`。

1. 把整个工程推到一个 GitHub 仓库（公开或私有都行）。
2. 仓库页面进 Actions，选“打包未签名 IPA（供巨魔安装）”，点 Run workflow；或打一个 `v*` 标签推送自动出包。
3. 云端 Mac 自动编译，产物在该次运行的构件（artifact）里下载，是一个未签名 IPA。
4. iPhone 上打开巨魔，点右上角加号，选这个 IPA 安装。

### 设备兼容性（已核实）

- **iOS 16.5**：在巨魔支持窗口（14.0 beta2 – 16.6.1）内，可永久安装。
- **iOS 27**：巨魔不支持（漏洞在 17.0.1 已补，17.0.1 之后含 18/26/27 均不可用）。这台只能走免费 Apple ID 签名侧载，7 天到期需电脑刷新，同时最多装 3 个侧载应用；能否在 27 上签下来需实测。

## 四、数据与云端兼容

- 云端文件编号规则和安卓端完全一致：
  - 笔记正文：`notes/yyyy/MM/dd/<remoteId>.json`，网页：`…/<remoteId>.html`
  - 笔记照片：`notes/<日期目录>/<remoteId>/img_<hash>.jpg`，小图同名 `_thumb.jpg`
  - 备忘网页：`memos/html/<remoteId>.html`
- 七牛空间 ymcool、上传域名、AK/SK、展示域名沿用安卓端设置，在 App 设置页填。
- 新旧两端读写同一份云端 JSON/网页，理论上可互相同步；字段映射以 models 目录为准。

## 五、关键配置

- iOS Bundle ID：`cckdn.noteapp`
- 显示名：工作笔记
- 版本：pubspec.yaml 里 `version: 1.8.76+96`，与安卓版对齐
- 权限说明：相机、相册、保存照片已在 Info.plist 配置用途文案
