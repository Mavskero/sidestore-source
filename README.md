# Mavskero SideStore Source

SideStore / AltStore 软件源分发个人构建和上游发行版。上游自动同步 [JmViewer](https://github.com/liweimin39/JmViewer) 与 [PicaX](https://github.com/youshen2/PicaX) 正式版未签名 iOS IPA（每 15 分钟随 `update-source.yml` 自动检测新版本）；源中固定提供 [GoldenNugget Mobile 9.7.12（14）](https://github.com/GoldensHQ/GoldenNugget-mobile/releases/tag/9.7.12) 和 [TikTok 48.0.0（480032）+ InfiniTok 1.0.1](https://repo.ipavault.app)，TikTok 的基础 IPA 由 IPA Vault 提供。

TikTok 的 Duo 全屏构建内置 TikTokDuoFullscreen v5，需要 iOS 27.1 或更高版本。SideStore 显示为 `48.0.0.1`，基础版本为 48.0.0。 [Duo 全屏构建](https://github.com/Mavskero/sidestore-source/releases/tag/tiktok-48.0.0.1-duo-v5)

个人构建 / fork 修改版如下。

| App | Fork / 发布仓库 | 上游 | 构建方式 |
| --- | --- | --- | --- |
| 轻哩 LiLite | [Mavskero/LiLite](https://github.com/Mavskero/LiLite) | liuliuya2333/LiLite | 本机 `scripts/release.sh lilite` |
| DouDuo | [Mavskero/DouDuo](https://github.com/Mavskero/DouDuo) | 81199000/DouDuo | 本机 `scripts/release.sh douduo` |
| YTKACE | [Mavskero/ytkace](https://github.com/Mavskero/ytkace) | itzzace/ytkace | fork 的 GitHub Actions（`fork-release.yml`） |
| NeoFreeBird X | [Mavskero/NeoFreeBird](https://github.com/Mavskero/NeoFreeBird) | NeoFreeBird/app（`v7` 分支） | fork 的 GitHub Actions（`fork-release.yml`） |
| PureTieba | [Mavskero/TiebaPure-iOS](https://github.com/Mavskero/TiebaPure-iOS) | infinityf4p/TiebaPure-iOS | 本机 `scripts/release.sh tiebapure` |
| SnapSwitch | [Mavskero/SnapSwitch](https://github.com/Mavskero/SnapSwitch) | kylewhirl/SnapSwitch | 本机 `scripts/release.sh snapswitch` |
| hupuX | [Mavskero/hupuX](https://github.com/Mavskero/hupuX) | bidabrain/hupuX | 本机 `scripts/release.sh hupux` |
| 方寸 Fangcun | [Mavskero/fangcun-ios](https://github.com/Mavskero/fangcun-ios) | 自研（源码私有：`Mavskero/harmony-kwgt`） | 本机 `scripts/release.sh fangcun` |
| 方寸 Lite | [Mavskero/fangcun-ios](https://github.com/Mavskero/fangcun-ios)（`lite-v*` 标签） | 自研（同上，只含 iOS 玻璃系列组件） | 本机构建，见源码仓库 `docs/ios-port/lite-variant.md` |
| Kazumi | [Mavskero/Kazumi-Swift](https://github.com/Mavskero/Kazumi-Swift) | LinkPass888/Kazumi-Swift | 本机 `scripts/release.sh kazumi` |
| MuseKit | [Mavskero/musekit-ios](https://github.com/Mavskero/musekit-ios) | pingdotgg/t3code（独立改版） | 本机 Xcode Release 构建 |
| SideStore | [Mavskero/SideStore](https://github.com/Mavskero/SideStore) | SideStore/SideStore（`develop` 分支） | 本机 `scripts/release.sh sidestore` |

**源地址（在 SideStore → Sources → + 里添加）：**

```
https://raw.githubusercontent.com/Mavskero/sidestore-source/main/source.json
```

## 侧滑返回标准

所有 fork 的安卓式侧滑返回（返回顺序、分栏规则、左右与内外屏分开的感应宽度、实时预览、滑动不当点击）都按
[docs/android-back-gesture.md](docs/android-back-gesture.md) 实现；新 App 接入侧滑时照文末清单做，侧滑有新优化也要同步更新这份文档。

## 内屏旋转限制标准

iPhone Duo 内屏的方向限制（设置里的「内屏自动旋转」，默认仅横屏）按
[docs/inner-screen-rotation.md](docs/inner-screen-rotation.md) 实现：LiLite、PureTieba、DouDuo、hupuX、YTKACE、NeoFreeBird 都已接入，
新 App 照文末清单做，这套逻辑有新优化也要同步更新这份文档和各 App 的副本。

## 工作原理

```
fork 改代码 ──► fork_version.py bump ──► push ──► 构建 IPA ──► fork 的 GitHub Release (v<版本>)
                                                                     │
        SideStore ◄── source.json ◄── update-source.yml（每 15 分钟 / release.sh 触发）◄──┘
```

- `source.json` 由 [`scripts/generate_source.py`](scripts/generate_source.py) 生成，读取各 fork 的 Release，
  用 HTTP Range 只读取 IPA 里的 `Info.plist`，所以 `version` / `buildVersion` / `minOSVersion`
  与安装包完全一致（SideStore 安装时会核对，不一致会拒绝安装）。结果按 asset 缓存在 `cache/ipa-meta.json`。
- 格式是 AltStore 2.0 源格式（`versions[]`），同时保留旧字段（`version`、`downloadURL`…）兼容旧客户端。
- bundle ID 与上游一致（`com.liuliuya.PiliNative`、`me.rrmm.douduo`、`com.google.ios.youtube`、`com.atebits.Tweetie2`、`com.kylewhirl.SnapSwitch`、`com.hupux.HupuX`、`com.linkpass.kazumi`），
  所以 SideStore 会把已装的 App 原地更新，登录状态保留。
  例外是 TiebaPure：fork 用自己的 `io.github.mavskero.tiebapure`，可以和上游官方包同时安装。
  方寸 Lite 用 `com.yukarii.widgetstudio.lite` 和独立的 App Group，可以和方寸完整版同时安装。
- **扩展 / App 的显示名要有 ASCII 版本**：SideStore 用「App 名 + 扩展名」给扩展注册 App ID，旧版 SideStore 不转写中文，
  名字里有中文 Apple 会拒绝，安装报「Bundle identifier unavailable」（TiebaPure 的「用 TiebaPure 打开」就踩过）。
  Info.plist 里写英文名，中文放 `zh-Hans.lproj/InfoPlist.strings`。
- 思路参考了 [osy/altstore-github](https://github.com/osy/altstore-github)、[altgen](https://pypi.org/project/altgen/)
  这类「从 GitHub Releases 生成源」的工具；这里自己实现是为了处理 fork 后缀版本和 YTKACE 的构建号。

## 版本号规则

**硬性规则（所有项目，包括以后新加的）：每次发布的 IPA，`CFBundleShortVersionString`（SideStore 里的“版本”）
都必须和这个 App 之前所有发布不同。** SideStore 在新旧版本号都是标准 `x.y.z` 时只比较版本号、忽略构建号，
只改 `CFBundleVersion` 不会提示更新（NeoFreeBird 7.4.0-mav.2 / mav.3 都是 `12.46.1`，就没有提示）。

- 有自己版本号的 App（LiLite、DouDuo、TiebaPure、SnapSwitch、hupuX、Kazumi）：版本号直接是 fork 版本 `<上游版本>-mav.N`，`release.sh` 会校验 IPA 里的版本号。
- 注入别人 App 的 tweak（YTKACE、NeoFreeBird）：版本号 = `<原 App 版本>.N`，构建号 = fork 版本；
  原 App 的版本号/构建号另存在 Info.plist 的自定义键里，tweak 启动时在内存里还原，App 上报给服务器的仍是原版本。
- `generate_source.py` 发现某个 App 最新发布的版本号和旧发布重复时，会在 Actions 里报警告。

fork 版本：`<上游主分支版本号>-mav.<N>`，例如 `2.0.6-mav.1`。

- 上游版本从 `upstream/<upstreamBranch>` 的版本文件读取（LiLite `Resources/Info.plist`、
  DouDuo / TiebaPure `project.yml` + `project.pbxproj`、SnapSwitch / hupuX `project.pbxproj`、Kazumi `ios/project.yml`、YTKACE / NeoFreeBird `control`）。
- 同一上游版本上每次发布 N+1；合并了上游新版本后自动从 `.1` 重新开始。
- 当前版本还没发布时，再次 bump 不会跳号（`--force` 强制）。
- YTKACE 注入的是 YouTube。SideStore 在两边版本号都是标准 `x.y.z` 时只比较版本号、忽略构建号，所以 fork 序号
  必须进版本号：`CFBundleShortVersionString` = `<YouTube 版本>.N`，`CFBundleVersion` = fork 版本，
  SideStore 显示为 `21.47.6.3 (1.2.0-mav.3)`（四段不是 semver，SideStore 改为逐字比对版本号 + 构建号，每次发布都提示更新）。
  YouTube 会把这两个值上报服务器，所以真实版本另存在 `YTKACEYouTubeVersion`，tweak 启动时在内存里还原。
- NeoFreeBird 同理（注入 X）：显示为 `12.46.1.4 (7.4.0-mav.4)`；X 原来的版本/构建号存在 `NFBXVersion` / `NFBXBuildVersion`，
  由 `.github/fork/repack-ipa.sh` 写入，`src/Core/NFBAppVersion.m` 启动时还原。

```bash
scripts/fork_version.py status            # 各 fork：上游版本 / 当前版本 / 是否已发布 / 下一个版本
scripts/fork_version.py bump douduo --commit
```

## 发布一个新版本

```bash
cd forks/DouDuo && git switch main          # 在 release 分支上，改动已提交
cd ../.. && scripts/fork_version.py bump douduo --commit
git -C forks/DouDuo push origin main
scripts/release.sh douduo                   # 构建 → 校验 IPA 版本 → 发 Release → 触发源更新
```

YTKACE：`bump ytkace --commit` 后 push 到 main，`control` 改动会触发 fork 的 `Fork Release` 工作流，
构建好的 Release 由定时任务在 15 分钟内收进源。

NeoFreeBird：同样 `bump neofreebird --commit` 后 push 到 `v7`。fork 的 `Fork Release` 只编译 tweak
（`make SIDELOADED=1`，与上游 v7 Tests 的构建步骤相同），再把 `BHTwitter.dylib` 和 `BHTwitter.bundle`
换进上游同版本 Release 里的 `NeoFreeBird-sideloaded-X_*.ipa`（`.github/fork/repack-ipa.sh`），
所以不需要自己准备解密的 X 安装包。合并上游新版本时，要等上游对应的 `v<版本>` Release 发布后再 bump。

TiebaPure：和 DouDuo 一样本机构建，`release.sh` 调用上游的 `scripts/package-unsigned-ipa.sh`。
没装 xcodegen 时会跳过它的「xcodeproj 与 project.yml 一致」检查（fork 新增文件是手动登记进 pbxproj 的）。
Duo 适配说明：内屏系统本来就报 regular 尺寸类，会走上游的 iPad 双栏；fork 在内屏横屏把双栏改成按折痕分栏，
内屏竖屏改回单栏（与普通 iPhone 相同），见 `TiebaPure/Core/UI/DuoLayout.swift`；外屏和其他设备不变。
安卓式侧滑返回在 `TiebaPure/Core/UI/EdgeBack.swift`，行为与 LiLite / NeoFreeBird 一致（左右边缘都能返回）。

SnapSwitch：本机用最新 Xcode 构建（与上游 `release.yml` 相同的无签名 `xcodebuild`，含小组件和锁屏相机扩展），
上游 CI 用 Xcode 16.2 编不了 Icon Composer 图标（`icon.icon`），本机 Xcode 27 可以。源里的图标
`icons/snapswitch.png` 是用 Xcode 自带的 `ictool` 从 `icon.icon` 导出的。版本文件只有 `project.pbxproj`（三个 target 一起改）。
**SideStore 不处理 `Extensions/` 里的扩展**：锁屏相机扩展（Locked Camera Capture，相机控制键靠它）是 ExtensionKit 扩展，
只能放在 `Extensions/`（放进 `PlugIns/` installd 直接拒装）。SideStore 只改名、签名 `PlugIns/*.appex`，App 变成
`com.kylewhirl.SnapSwitch.<团队ID>`，这个扩展还是 `com.kylewhirl.SnapSwitch.CaptureExtension`，安装报
「Failed to set app extension placeholders」。所以 `release.sh` 打包时把它预先改成 `com.kylewhirl.SnapSwitch.<团队ID>.CaptureExtension`，
团队 ID 写在不提交的 `local/snapswitch.env`（`SNAPSWITCH_SIDESTORE_TEAM`）。换 Apple ID / 团队后要改这里重新发布；别人的团队装不上这个包。

hupuX：上游是 Kotlin Multiplatform 工程（安卓 / 桌面 / iOS 共用 `shared` 模块），iOS 工程在 `ios/HupuX`，
构建时 Xcode 的脚本阶段会先跑 Gradle 生成 `shared` 框架，需要 JDK 17。本机没有系统 Java，`local/hupux.env`（不提交）
把 `JAVA_HOME` 指向 Codex 工作目录里的 JDK 17。`release.sh` 的构建参数与上游 `build.yml` 的 iOS 任务相同（无签名 Release）。
fork 的本地仓库在 Codex 的工作目录（`~/Documents/Codex/2026-11-30/os-app/work/hupuX`），`forks/hupuX` 是指向它的软链接；
远端 `origin` = Mavskero/hupuX，`upstream` = bidabrain/hupuX。版本文件只有 `ios/HupuX/HupuX.xcodeproj/project.pbxproj`
（上游的 `MARKETING_VERSION` 与安卓版本号同步）。App 内「检查更新」看的是上游 Release：`1.8.19-mav.N` 比 `1.8.19` 新，
上游出 1.8.20 时才会提示。

方寸 Fangcun：自研项目 `harmony-kwgt` 的 iOS 移植版（`ios/Fangcun.xcodeproj`），本地仓库位于
`/Volumes/NVMeSSD/Projects/harmony-kwgt`（`forks/Fangcun` 是指向它的软链接），分支 `komponent-atomic-layers`。
源码保持私有在 `Mavskero/harmony-kwgt`，仅将编译好的未签名全量字体 `Sideload` IPA 发布到公开仓库
`Mavskero/fangcun-ios` 供 SideStore 和 Actions 读取（`Release` 配置保持纯公开 API 供 App Store 隔离）。版本文件为 `ios/Config/App.plist` 与
`ios/Config/Widgets.plist`（同步更新 `CFBundleShortVersionString`）；显示名在 Info.plist 保持 ASCII，
中文「方寸」放在 `zh-Hans.lproj/InfoPlist.strings`。设置 → 调试工具 内置「免会员调试」开关，
设置 → 透明背景 支持默认 / 原生透明 / 原生玻璃 / 壁纸裁剪模拟透明四模式（原生透明与原生玻璃免截图、换壁纸与移动位置自动适配，支持 iPhone Duo 内外屏，并保留壁纸截图裁剪作为兼容备选）；
App 与 WidgetKit 扩展共享动态解析的 App Group 容器（打包时 ad-hoc 写入 `com.apple.security.application-groups`，
兼容 SideStore 重签后的团队后缀）。

Kazumi：上游是原生 SwiftUI 版 [LinkPass888/Kazumi-Swift](https://github.com/LinkPass888/Kazumi-Swift)（iOS 26+ 液态玻璃、内置 MPVKit + Anime4K，已含 iPhone Duo 内外屏与分栏适配）。
本地仓库在 `forks/Kazumi`（远端 `origin` = `Mavskero/Kazumi-Swift`，`upstream` = `LinkPass888/Kazumi-Swift`），工程由 `xcodegen` 从 `ios/project.yml` 生成（`Runner.xcodeproj` 不入库，版本文件只有 `ios/project.yml`）。
`release.sh kazumi` 按上游 `release.yaml` 用本机最新 Xcode（Xcode 27）无签名 `archive` 并对嵌入的 framework / dylib 做 ad-hoc 签名，构建后恢复 `xcodegen` 改写的 `ios/Runner/Info.plist` 保持工作区干净。
弹弹play 弹幕凭据默认留空（支持在 App 设置页填自定义接口/请求头），如需打进包里可在不提交的 `local/kazumi.env` 里配置 `DANDAN_APP_ID` / `DANDAN_APP_SECRET`（可选 `DANDAN_API_URL`）。

`scripts/release.sh <app> --no-publish` 只构建并校验，不上传。

## 目录

```
apps.json                       源信息 + 每个 App 的 fork/上游/版本文件/元数据
scripts/fork_version.py         版本号维护
scripts/generate_source.py      生成 source.json
scripts/release.sh              本机构建 + 发布
.github/workflows/update-source.yml
forks/                          各 fork 的本地仓库（git 忽略，各自独立）
```
