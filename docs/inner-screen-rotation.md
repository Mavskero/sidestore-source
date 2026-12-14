# 内屏旋转限制：标准与实现参考

本源里的 fork（LiLite、PureTieba、DouDuo、hupuX、YTKACE、NeoFreeBird、SideStore，以及以后新加的 App）在 iPhone Duo 内屏上的方向限制都按这份标准做。
新 App 接入时照「新 App 接入清单」逐条实现；**以后这套逻辑有任何新优化，都要同步写进这份文档**，并同步到各 App 的副本。

最早在 LiLite 里做（界面与手势 → 自动旋转），2026-12-12 推广到其余五个 App。

---

## 1. 行为

- 设置项「内屏自动旋转」：**不限制 / 仅横屏（左右）/ 仅竖屏**，**默认仅横屏**。只管内屏（短边 ≥ 600 pt，iPad 也算），外屏交给 App 自己。
- 选了限制后，手机转到不允许的方向时画面不动；在允许的两个方向之间（横屏左 ↔ 横屏右）仍会跟着手机翻转，并带半圈旋转动画（系统在这里只会瞬间跳过去，动画是 App 自己补的）。
- 进出全屏、点开新页面、弹出 sheet / 全屏页时都保持锁定。
- 已知限制：**从后台切回时如果手机竖着拿，系统会先按竖屏恢复**，App 转不回来（见第 2 节）；把手机横过来一次即恢复并重新锁住。设置页脚注里要写明。

## 2. 系统约束（2026-12-12 真机实测，iPhone Duo / iOS 27）

- 内屏上的 App 是**可调整大小的场景**（resizable scene）：
  - 不理会 `supportedInterfaceOrientations` 的方向列表；
  - `requestGeometryUpdate` 被拒，`UISceneErrorDomain` 101「当前窗口模式不允许以编程方式更改界面方向」。
- 唯一能固定方向的是 iOS 26 的 `prefersInterfaceOrientationLocked`。它锁的是**当前朝向**，而且系统只在场景**占满屏幕、居中、没被遮挡**时才遵守（见 `UIViewController.h` 的说明）。
- 进后台时系统会把场景按竖屏重排一次（给多任务界面截图），切回前台的动画期间锁定失效，所以竖着拿手机切回来会变竖。日志：`scene LL -> P bg`，切回时 `willEnterForeground P`，再请求转回横屏被 101 拒绝。
- 对照实验：在 Info.plist 加 `UIRequiresFullScreen = YES` 的版本，同样竖着拿切回来**保持横屏**（场景不再可调整大小，系统按 App 允许的方向恢复）。代价是内屏 / iPad 上不能分屏、开小窗、台前调度，而且苹果已标注这个键将来可能被忽略。**结论：维持可调整大小的场景，不加这个键**；以后如果要改，在这里记一笔。

## 3. 实现要点

1. **锁定答案**：给 window 里每个 view controller 的类替换 `prefersInterfaceOrientationLocked`（运行时 `class_replaceMethod`），答案是「这个场景现在朝向的方向在不在允许列表里」。不在内屏或「不限制」时返回原实现的答案。
2. **按 view controller 找 window**：弹出 / 收起中的 cover、sheet，以及正在 push 的页面，被问到时 view 还不在 window 里。要顺着 `presentingViewController` / `parent` 往上找，最后用当前前台窗口。否则会答「不锁」，场景立刻跟着手机变竖（LiLite mav.14 修的就是这个）。
3. **新类及时打补丁**：替换 `presentViewController:animated:completion:` 和 `addChildViewController:`，在新的 cover、sheet、子页面加入前就给它的类打补丁；更新锁定时遍历整棵 controller 树（children + presented），而不只是根和 presented 链。
4. **重新上锁的时机**：
   - 窗口变成 key window；
   - 场景将要进入前台、已激活；
   - 根 controller 的 `viewWillTransition` 转场完成（用 coordinator 的 completion，不依赖 App 自己的 scene delegate）；
   - 设置变了（Swift 用 `onChange`；tweak 监听 `NSUserDefaultsDidChangeNotification` 并比较值）。
   - **这个监听必须 `queue:nil`，回调里只 `dispatch_async` 到主线程**，绝不能用 `NSOperationQueue.mainQueue`：发通知的线程会等队列里的回调跑完，而 App 常在后台线程、自己的锁里写 defaults；主线程正好要那把锁时就互相等死，App 卡在启动 logo，被看门狗 8badf00d 杀掉（2026-12-12 X / YouTube 实测）。凡是可能从后台线程发出的通知都照此处理；UIKit 的场景 / 窗口通知只在主线程发，可以用主队列。
5. **后台与过渡状态**：场景不在前台（`activationState != foregroundActive`）或朝向未知时，沿用上一次的答案，不按后台截图时的竖屏重算。刚切回的 0.8 秒内，设备方向通知不算「转手机」。
6. **左右翻转**：锁只能锁住当前方向，所以手机转到另一个允许的方向时：
   - 先临时放开（`turning`），等场景跟过去（`sceneTurned`）再锁回；1.5 秒没跟过去就放弃，重新锁住。
   - 预测目标方向要用「手机方向 → 屏幕方向」的偏移：Duo 内屏和机身差 90°，按内 / 外屏分别学习。
   - **只在场景没被锁、能跟着手机转时学习**；被锁住时学到的偏移会差 90°，之后竖着拿会被当成横屏而误放开。
   - **启动时学一次**：场景启动时朝向就是手机拿着的方向，这是「一启动就锁住」时唯一能学偏移的机会。开始监听方向后，第一条方向通知通常比异步的学习块先到并记下 `lastDevice`，学习块不能因此跳过，否则偏移永远是 -1，锁着时左右翻转永远不跟随（2026-12-12 YouTube 日志发现）。
7. **半圈动画**：横屏左 ↔ 右尺寸不变，系统直接跳过去。放开锁之前先把窗口淡出（0.08 s），跳完在 `viewWillTransition` 里把窗口从反方向转回来（0.5 s）并淡入；0.6 s 内没跳就只淡入。开启「减弱动态效果」时不转。
8. 切回前台发现朝向不允许时，仍然调用一次 `requestGeometryUpdate`：内屏会被拒，iPad 全屏时可能生效。这次转向不能拿来学习偏移。

## 各 App 的实现位置

五个 Swift App 共用同一套旋转逻辑（PureTieba / DouDuo / hupuX 三份完全相同，可直接复制）；LiLite 是原始版本，和全屏播放的方向请求合在一起，在 `FullscreenPresentation.swift` 里。SideStore 兼容 iOS 15，调用 `requestGeometryUpdate` 前额外检查 iOS 16 可用性。
ObjC 两个 tweak 的 `InnerScreenRotation.{h,m/mm}` 也完全相同（YTKACE 用 `.mm`），各自只多一个读设置的胶水文件。启动时环境变量 `ISR_TRACE=1` 会把锁定的问答过程打到 stderr（`devicectl device process launch --console -e '{"ISR_TRACE":"1"}'`）。

| App | 实现 | 设置界面 | 键（默认值） |
| --- | --- | --- | --- |
| LiLite | `Sources/PiliNative/Playback/FullscreenPresentation.swift`（`TheaterOrientation`、`OrientationLockHook`、`RotationLimit`）；场景回调在 `Settings/DeviceScene.swift` | 界面与手势 → 自动旋转（内外屏各一项） | `rotation.large` / `rotation.compact`（0 不限制，1 竖屏，2 横屏；默认 0）；调试用 `PILI_ORIENT_TRACE=1` 打日志，`Settings/OrientationProbe.swift` 接收 Darwin 通知 |
| PureTieba | `TiebaPure/Core/UI/InnerScreenRotation.swift`；在 `EdgeBack.swift` 的 `Marker.didMoveToWindow` 里 `install()` | `Features/Settings/SettingsView.swift` →「屏幕方向」 | `rotation.inner`（2） |
| DouDuo | `DouDuo/InnerScreenRotation.swift`；`DouDuoApp.init` 里 `install()` | `DYSettingsScreen.swift` →「屏幕方向」 | `rotation.inner`（2） |
| hupuX | `ios/HupuX/HupuX/Navigation/InnerScreenRotation.swift`；在 `EdgeBack.swift` 的 `Marker.didMoveToWindow` 里 `install()` | `SettingsView.swift` →「内屏自动旋转」卡片 | `rotation.inner`（2） |
| SideStore | `SideStore/InnerScreenRotation.swift`，`AltStore/AppDelegate.swift` 启动时调用 `install()` | `SideStore/Views/Settings/InstallationSettingsView.swift` → 设置 → 安装与屏幕 → 内屏自动旋转 | `rotation.inner`（2） |
| YTKACE | `Tweak/Features/Orientation/InnerScreenRotation.mm`；胶水 `InnerRotation.mm`（`YTKACEInstallInnerRotation`，在 `Entry.mm` 的模块列表里） | `Tweak/Settings/YTKACESettingsPages.mm` → General →「Inner Screen Rotation」 | `YTKACE.Preference.App.InnerScreenRotation`（2，`Preferences.mm` 注册默认值） |
| NeoFreeBird | `src/Hooks/InnerRotation/InnerScreenRotation.m`；胶水 `InnerRotation.m`（构造函数） | `src/Settings/Pages/GeneralSettingsViewController.m`（选项表 `showInnerRotationPicker:`），注册表在 `src/Core/BHTSettings.m` | `inner_screen_rotation`（2） |

PureTieba 最低支持 iOS 16.4，设置里的 `onChange` 用单参数的旧写法；tweak 里 iOS 26 的 API 一律用 selector 调，这样旧 SDK 也能编过。

文案：tweak 要把新字符串加进所有语言的 `Localizable.strings`（中文写中文，其余语言先放英文），NeoFreeBird 用 `check_localization.py` 检查。

## 新 App 接入清单

1. 复制对应语言的共享实现（Swift：PureTieba 的 `InnerScreenRotation.swift`；ObjC：NeoFreeBird 的 `InnerScreenRotation.{h,m}`），启动时调用一次安装函数。
2. 设置里加「内屏自动旋转」三选一，默认仅横屏，改动后立即生效（Swift 调 `InnerScreenRotation.refreshAll()`）；脚注写明第 1 节的已知限制。
3. 冷启动测一次：App 要能进主页（不卡 logo）。
4. 检查 Info.plist 有没有 iPhone 的 `UISupportedInterfaceOrientations`。锁定由系统执行，系统只能读 Info.plist；YouTube 原包只有 `~ipad` 的列表，锁定在内屏不生效，YTKACE 打包时补上了同样的四个方向（`Scripts/sideload-repack.sh`）。
5. 检查 App 自己有没有覆盖 `prefersInterfaceOrientationLocked`，或者自己用 `requestGeometryUpdate` 控制全屏方向，避免和这套逻辑打架。
6. 在 iPhone Duo 真机内屏上过一遍：
   - 横屏左 ↔ 右翻转有动画；
   - 竖着拿时进出全屏、点开页面、弹出页都不变竖；
   - 外屏行为不变。
7. 把这个 App 加进上面的「各 App 的实现位置」表。

## 变更记录

- 2026-12-14（SideStore 0.7.0-mav.2）接入共享旋转限制。iPhone 的 Info.plist 允许四个方向，外屏保留原来的竖屏行为。半开时「安装与屏幕」按系统报告的分隔带分栏，摊平或合上时恢复单栏。已在 iPhone Duo 模拟器上检查冷启动、折叠、展开与转向，真机待验证。

- 2026-12-12（YTKACE 1.2.1-mav.11、NeoFreeBird 7.4.2-mav.3、LiLite 1.0.26-mav.17、PureTieba 1.4.15-mav.17、DouDuo 2.3.0-mav.3、hupuX 1.8.19-mav.23）：
  - YouTube 内屏锁定不生效：Info.plist 补 iPhone 的 `UISupportedInterfaceOrientations`（推断的原因，见清单第 4 条，待真机确认）；
  - 所有副本：启动时一定学一次偏移（见第 3 节第 6 条）；
  - tweak 加 `ISR_TRACE` 调试日志。日志显示系统只问最上层可见窗口的根 controller（YouTube 是启动动画窗口、`GOOModalWindow`），而且答的都是「锁」。
- 2026-12-12（YTKACE 1.2.1-mav.10 / NeoFreeBird 7.4.2-mav.2）：修复 X、YouTube 卡在启动 logo。原因是 `NSUserDefaultsDidChangeNotification` 用主队列监听导致死锁（见第 3 节第 4 条），改为 `queue:nil` + 异步回主线程。用真机崩溃日志定位，调试签名副本验证两者都能进主页。
- 2026-12-12：本文档建立。LiLite 的内屏锁定推广到 PureTieba、DouDuo、hupuX、YTKACE、NeoFreeBird（默认仅横屏）。真机确认后台切回变竖是系统限制（第 2 节），决定不加 `UIRequiresFullScreen`。
- 2026-12-11（LiLite mav.14 / mav.15）：
  - 按 view controller 找 window（cover、push 过程中不再误答「不锁」）；
  - 新的 presented / child controller 加入时就打补丁；
  - 后台期间沿用上次答案；
  - 只在没被锁时学习偏移；
  - 切回前台时请求转回。
- 2026-12-0x（LiLite mav.6）：横屏左右翻转的半圈旋转动画。
