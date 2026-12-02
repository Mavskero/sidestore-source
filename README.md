# Mavskero SideStore Source

SideStore / AltStore 软件源，分发三个个人 fork 的修改版：

| App | Fork | 上游 | 构建方式 |
| --- | --- | --- | --- |
| 轻哩 LiLite | [Mavskero/LiLite](https://github.com/Mavskero/LiLite) | liuliuya2333/LiLite | 本机 `scripts/release.sh lilite` |
| DouDuo | [Mavskero/DouDuo](https://github.com/Mavskero/DouDuo) | 81199000/DouDuo | 本机 `scripts/release.sh douduo` |
| YTKACE | [Mavskero/ytkace](https://github.com/Mavskero/ytkace) | itzzace/ytkace | fork 的 GitHub Actions（`fork-release.yml`） |

**源地址（在 SideStore → Sources → + 里添加）：**

```
https://raw.githubusercontent.com/Mavskero/sidestore-source/main/source.json
```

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
- bundle ID 与上游一致（`com.liuliuya.PiliNative`、`me.rrmm.douduo`、`com.google.ios.youtube`），
  所以 SideStore 会把已装的 App 原地更新，登录状态保留。
- 思路参考了 [osy/altstore-github](https://github.com/osy/altstore-github)、[altgen](https://pypi.org/project/altgen/)
  这类「从 GitHub Releases 生成源」的工具；这里自己实现是为了处理 fork 后缀版本和 YTKACE 的构建号。

## 版本号规则

`<上游主分支版本号>-mav.<N>`，例如 `2.0.6-mav.1`。

- 上游版本从 `upstream/<upstreamBranch>` 的版本文件读取（LiLite `Resources/Info.plist`、
  DouDuo `project.yml` + `project.pbxproj`、YTKACE `control`）。
- 同一上游版本上每次发布 N+1；合并了上游新版本后自动从 `.1` 重新开始。
- 当前版本还没发布时，再次 bump 不会跳号（`--force` 强制）。
- YTKACE 注入的是 YouTube，`CFBundleShortVersionString` 必须保持 YouTube 版本（会上报给 YouTube 服务器），
  所以 fork 版本写在 `CFBundleVersion`：SideStore 显示为 `21.47.6 (1.1.9-mav.1)`，只改 tweak 也能检测到更新。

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

`scripts/release.sh <app> --no-publish` 只构建并校验，不上传。

## 目录

```
apps.json                       源信息 + 每个 App 的 fork/上游/版本文件/元数据
scripts/fork_version.py         版本号维护
scripts/generate_source.py      生成 source.json
scripts/release.sh              本机构建 + 发布
.github/workflows/update-source.yml
forks/                          三个 fork 的本地仓库（git 忽略，各自独立）
```
