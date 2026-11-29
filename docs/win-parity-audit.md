# 繁花梦 iOS 启动器 × Win 版对齐审计

日期：2026-11-29

对象：`ios/main_l1.m`（主界面与 API）、`ios/NCLRSidebar.swift`、构建脚本

对照：`win启动器/01-源码/FhmLauncher`（AppVersion 1.3.12）

## 结论



* 离线登录已彻底移除：没有离线档案、离线 UUID、离线皮肤写入，启动只接受 Microsoft 正版令牌。

* Bundle ID 全链路为 `cn.mcfhm.launcher`，显示名「繁花梦」，`nclr://` 回调保留给 Microsoft OAuth；登录保持 NCLR 的浏览器 PKCE，不改成设备代码。

* 首页、个人主页、设置页、封禁弹窗与 Win 版口径一致；进服链路为「正版令牌 → 封禁名单 → 资源 → session/handshake → 启动」。

* 本轮修掉 8 个真实问题（见下）；`api.mcfhm.cn` 公开接口实测均可用。

* iOS 仍未真实编译；所有验证均为静态解析 + 线上接口实测。

## 本轮修复



1. **session 地址推导缺 `/session`**

   `sessionURLString` 从 `…/handshake` 截断后直接返回 `…/api/launcher`，配置缺 `launcherSessionUrl` 时会 404。现按 Win `ResolveSessionUrl` 补 `/session`。

2. **封禁字段脏数据误拦**

   Win 的 `GetBanStatusAsync` 在 `banned=true` 但 `ban` 为空时降级为未封禁。iOS 原先直接拦；现要求同时解析出带 `name` 的封禁记录。

3. **配置不刷新**

   Win 20 秒轮询里带 5 分钟配置刷新、失败 1 分钟重试。iOS 原先只在进页面拉一次，公告 / 更新日志 / 封禁公告不会更新。现 `pollServer:` 按 `configRefreshDue` 节流刷新。

4. **令牌过期只能重新登录**

   Win 用 `refresh_token` 自动续期并留 5 分钟余量。iOS 现在把 refresh token 存 Keychain（service `cn.mcfhm.launcher`，account `microsoft-refresh-token`），`ensureValidTokenWithCompletion:` 走 微软 → Xbox → Minecraft 全链路；`launchTapped` 先续期再启动，`invalid_grant` 才要求重登。过期余量从 60 秒改为 300 秒。

5. **封禁检查晚于资源下载**

   Win 先查封禁再准备文件。iOS 原先资源缺失时先启动几百 MB 下载。现封禁检查提前到资源检查之前，`banChecked` 在换账号 / 游戏退出后重置。

6. **握手错误没有服务端正文**

   Win 的格式是 `正版校验被拒绝（HTTP 403）：<正文前 120 字>`。iOS 现在用 `postJSONDetailed:` 带回响应正文，按同样格式提示；并按 Win 顺序校验 `ok` → `token`，区分「无法识别的内容 / 没有确认结果 / 没有返回票据」。

附带对齐：



* 选路结果持久化到 `NSUserDefaults`（120 秒内冷启动直接复用，对应 Win 的 `endpoint-cache.json`）。

* 个人主页新增披风卡：不显示披风 + 账号可用披风列表，`PUT/DELETE /minecraft/profile/capes/active`，成功后同步本地 `cape.png`，与 Win 的披风下拉一致。

* 皮肤上传成功后重新拉取 Microsoft 档案，披风 / 皮肤状态不会停留在旧缓存。

* 游玩数据在页面可见时每 20 秒检查、60 秒节流刷新（对应 Win `ProfileView.Bind` 的 `_statsRefreshUtc`）。

* `/api/status` 的 `worlds` 为空数组时也走 `/api/worlds` 兜底（Win 是 `Count == 0` 触发）。

* 封禁申诉地址只允许 http/https。

* 设置页新增「用户协议」「隐私政策」，指向 `mc.mcfhm.cn` 的 terms/privacy，与 Win 关于页入口一致。

### 本轮继续修复（图标与首启协议）



1. **主屏图标仍是 NCLR 的 N**

   构建脚本原来固定编译 `ios/NCLRG.icon`。现改为编译 `ios/Assets.xcassets/AppIcon.appiconset`，图标直接取自 Win 版 `Assets/app-512.png`（SHA256 `DD647321…BCE81D`），裁掉原圆角外框、补成满幅方形并生成 iPhone/iPad 全尺寸；`compile-app-icon.sh` 校验 actool 产出的主图标名为 `AppIcon`。

2. **首启没有强制阅读用户协议**

   Win 首启弹 `AgreementWindow`，不同意就退出。iOS 现在首屏 `viewDidAppear` 弹出可滚动的完整协议（正文从 Win 的 `AgreementWindow.xaml.cs` 原样导出到 `ios/Agreement.txt`），提供「隐私政策」「不同意」「同意并继续」；同意后写入 `NSUserDefaults`（key `cn.mcfhm.launcher.agreement.accepted`，版本 `2026-11-26`），启动按钮也做了二次拦截。iOS 没有合法的 “退出 App” API，点「不同意 → 退出应用」才调用 `exit(0)`，与 Win 的退出行为一致。

## 线上接口实测

基址 `https://api.mcfhm.cn`，2026-11-29 经代理实测：



| 接口                                | 结果  | 说明                                                                                                                               |
| --------------------------------- | --- | -------------------------------------------------------------------------------------------------------------------------------- |
| `GET /api/config`                 | 200 | serverName = 繁花梦服务器，serverAddress=auto，minLauncherVersion=1.3.12，update.latestVersion=1.3.12，banNotice.enabled=true，modpacks 1 个 |
| `GET /api/status`                 | 200 | online=true，version=26.3，latencyMs≈62，players 0/20，tps 20，worlds 3，playtime 2875s                                                |
| `GET /api/ban?name=&uuid=`        | 200 | ok=true，banned=false，fresh=true，带 lastSyncAt                                                                                     |
| `GET /api/worlds`                 | 200 | `{ok, fresh, lastSyncAt, worlds:[…]}`，字段与客户端解析一致                                                                                 |
| `GET /api/modpacks`               | 200 | Fabulously Optimized 26.3 / fabric / 15.0.0-beta.4                                                                               |
| `GET /api/player?name=XiaoYuan08` | 200 | playtimeSeconds=2793，firstPlayed=2026-11-24，lastSeen=2026-11-27；此前用错名字 `xiaoyuan` 才 404                                          |
| `POST /api/launcher/session`      | 400 | 无效 token 返回空正文；客户端提示「正版校验被拒绝（HTTP 400）」                                                                                          |
| `POST /api/launcher/handshake`    | —   | 需真实令牌，未实测                                                                                                                        |

线路：`mc6.mcfhm.cn:25565`（IPv6）与 `frp-oak.com:26122`（IPv4）。本机经代理两条 TCP 均可建连；iOS 设备真实网络未验证。

## 模块对照



| 模块                    | iOS | 说明                                                                                   |
| --------------------- | --- | ------------------------------------------------------------------------------------ |
| 首页公告                  | ✅   | status.announcementInfo 优先，其次 config.announcement；标题 / 正文 / 等级色 / 详情链接一致             |
| 服务器带                  | ✅   | 金苹果徽标、`繁花梦 · 生存主服`、`自动选路 · FHM-Core 26.3`、6px 状态点、快速启动按钮                             |
| 地址复制                  | ✅   | 点服务器带复制；auto 时提示自动选路；点在快速启动上不复制                                                      |
| 三列统计                  | ✅   | 在线 / 上限、累计游玩、延迟（≤800 绿、≤2000 橙、否则暂无）                                                 |
| 世界表                   | ✅   | 7 列权重 2.0/1.3/0.8/0.9/0.9/0.8/0.8，最后一行不画分隔线                                          |
| 刷新节奏                  | ✅   | 状态 20s；线路每 3 跳（60s）；配置 5min / 失败 1min                                                |
| 启动链路                  | ✅   | 令牌→封禁→资源→握手→启动；票据在资源就绪后申请                                                            |
| 握手校验                  | ✅   | 仅 HTTPS/loopback；session `{accessToken}`、handshake `{v:2,token}`；必须 2xx 且 `ok==true` |
| 封禁弹窗                  | ✅   | 公告标题 / 说明 / 玩家 / 原因 / 封禁时间 / 期限 / 申诉按钮                                               |
| 个人主页                  | ✅   | 账号卡、游玩数据（`X 小时 Y 分`、未登录 / 暂无）、皮肤同步、披风切换                                              |
| 设置页                   | ✅   | 主题、资源并发、界面动效、更新日志、关于、协议 / 隐私入口                                                       |
| 登录方式                  | ✅   | 保持 NCLR 浏览器 PKCE（client `da723f82…`），用户已确认不改设备代码；Win 的设备代码实现不启用                      |
| 用户协议                  | ✅   | 首启强制阅读 Win 同文协议；同意状态按版本落 `NSUserDefaults`，不同意可退出                                     |
| 更新日志                  | ⚠️  | Win 有独立页面和手动刷新；iOS 放在设置页，进页面自动拉取                                                     |
| 启动器更新                 | ➖   | Win 自更新 exe；iOS 走侧载 / 重签，无自更新通道                                                      |
| 整合包                   | ➖   | Win 支持 mrpack/Fabulously Optimized；iOS 固定 26.3 原版资源，可正常进服，但没有性能模组                    |
| Java / 内存 / 分辨率 / JVM | ➖   | iOS 由 Horizon 内置运行时，无这些设置                                                            |
| 主屏图标                  | ✅   | `AppIcon.appiconset` 由 Win 金苹果生成全尺寸，actool 主图标名 `AppIcon`                            |

## 真实构建记录（2026-11-29）

本机（macOS 15.7.5 / Intel i5-12600KF / MacPro7,1）跑通了完整链路：

```
HORIZON_DIR="$PWD/.local/horizon" bash scripts/prepare-horizon.sh
cargo build --target aarch64-apple-ios --release -p horizon-ios      # 34 分钟，产出 195 MB 静态库
HORIZON_DIR="$PWD/.local/horizon" CARGO_TARGET_DIR="$PWD/.local/horizon/target" \
  PROFILE=release IPA_NAME="FHM-unsigned.ipa" bash scripts/build-launcher.sh
```

- 工具链：Xcode 16.3（16E140，iOS 18.4 SDK）+ Rust 1.100.0；macOS 15.7.5 能跑的最新 Xcode 就是 26.3 一档，App Store 只提供要求 macOS 26.6 的 27.2，因此这里用 16.3。
- 产物：`dist/FHM-unsigned.ipa`，56 MB（解包 149 MB / 24 项），arm64，ad-hoc 签名，`MinimumOSVersion 15.0`，`CFBundleIdentifier cn.mcfhm.launcher`，`CFBundleDisplayName 繁花梦`。
- 二进制里确认带 `api.mcfhm.cn`、`mc6.mcfhm.cn`、`HORIZON_QUICK_PLAY`；包内无 `*.jar`、无 `ship.hzr3`。

### 这轮真编译抓出来并修掉的问题

1. **`main_l1.m` 缺 CommonCrypto 头**：用了 `CC_SHA1` / `CC_SHA256` 却没 `#import <CommonCrypto/CommonDigest.h>`，clang 直接报 8 个错误。已补。
2. **`UIDocumentPickerViewController` 仍在用 iOS 14 就废弃的 `initWithDocumentTypes:inMode:`**（4 处）。改为 `initForOpeningContentTypes:asCopy:` + `UTTypeData` / `UTTypePNG`。
3. **披风刷新闭包强捕获 `NCLRAuth` 单例**触发 retain-cycle 告警。改为先取 `uuid` 再进 block。
4. **`prepare-horizon.sh` 的补丁实际一个都没打上**：`HORIZON_DIR` 在本仓库内部时，`git apply` 把路径当外层仓库的工作区，凡命中外层 `.gitignore`（`.local/`、`horizon-client/`）的文件都被静默 `Skipped patch`，退出码仍是 0。现在先 `git init` 隔断，并且每打完一个补丁都做 `--reverse --check` 自证。
5. **`verify-launcher-ipa.sh` 的 `lipo` 参数顺序反了**（`-verify_arch arm64 <file>`），lipo 把文件路径当架构名，必报错。改为 `<file> -verify_arch arm64`。
6. **同脚本的 Swift 运行时断言过严**：它要求存在 `/usr/lib/swift` 的 rpath，但按绝对路径链接系统 Swift 库时 dyld 根本不需要 rpath。改为「有 `@rpath/libswift*` 时才要求 rpath，否则确认绝对路径依赖存在」。
7. **actool 在无模拟器运行时的机器上产不出 `Assets.car`**：`compile-app-icon.sh` 现在检测不到运行时就退回 `CFBundleIconFiles` 的完整 PNG 图标集（13 个尺寸），有运行时的 CI 仍强制要求 `Assets.car`。

## 仍需处理

1. **CI 与本地工具链不一致**：CI 固定 Xcode 27，本地只能到 16.3（iOS 18.4 SDK）。本地构建通过不代表 CI 通过，反之亦然。
2. **图标在 CI 与本地走两条路**：CI 有模拟器运行时会产出 `Assets.car`（`CFBundleIconName = AppIcon`），本地无运行时走 PNG 图标集。两条路都要在真机上确认主屏图标显示正常。
3. **真机验证**：IPA 未签名发布，需要自己的证书重签；首启协议、披风、会话换票这条链只有真机能验。

## 复验



```
python "$env:TEMP\parse_objc.py" ios/main_l1.m   # 仅 3 个既有误报
git diff --check
git apply --reverse --check patches/ios-quick-play.patch   # 在已打补丁的 horizon 树上
```

线上接口：



```
Invoke-RestMethod https://api.mcfhm.cn/api/config -Proxy http://127.0.0.1:7897
Invoke-RestMethod https://api.mcfhm.cn/api/status -Proxy http://127.0.0.1:7897
```