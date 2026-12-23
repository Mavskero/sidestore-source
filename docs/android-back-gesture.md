# 安卓式侧滑返回：标准与实现参考

本源里所有 fork（YTKACE、NeoFreeBird、LiLite、PureTieba、DouDuo、hupuX、Lun，以及以后新加的 App）的侧滑返回都按这份标准做。
新 App 加侧滑时照着「新 App 接入清单」逐条实现；**以后侧滑有任何新优化，都要同步写进这份文档**（并更新 Claude 的项目记忆）。

主要使用设备是 iPhone Duo（外屏 + 可展开的内屏），所以每条规则都要同时考虑内外屏和内屏的分栏布局。

---

## 1. 手感

- 从屏幕**左边缘或右边缘**向内滑都算返回。设置里可选「左右两侧 / 仅左侧 / 仅右侧」。
- 开启震动时，手指滑到触发距离会轻震一下。带箭头的 App 会同步点亮箭头。
  - hupuX 和 LiLite 从按下位置计算向内的水平距离。按住时页面保持静止，松手时距离达到 `min(d, 宽度 × d / 400)` 才执行返回。快速短滑、越过阈值后滑回阈值内、手势中断都取消。接收返回的页面在松手前被替换时，放弃本次返回。
  - hupuX 的边缘箭头跟随手指，图片查看器和编辑弹窗的独立横拖手势让出已启用的边缘。手势从中间开始时保留原有操作。
  - PureTieba 滑过触发距离 `d`（窄窗格按比例缩短）且速度 > -200，或至少滑过 `min(24, d)` 且速度 > 500 时返回。
  - ObjC 版（YTKACE、NeoFreeBird）：滑过触发距离 `d`；或至少 `min(24, d)` 且速度 > 900；松手时往回甩（< -300）且没超过 1.5d 则取消。箭头进度 = 距离 / d。
  - DouDuo：滑过 `d`，或预测落点超过 `2d`。
- 判定为侧滑：横向为主且朝内，`dx * 方向 > 1.75 * |dy|`。贴着边缘竖着滑（亮度、音量）不算。
- 侧滑**优先于**边缘处的其他手势：滚动、分页、轮播、系统自带的左缘返回都让给它（识别器挂在 window 上，`canBePrevented(by:)` 返回 NO，并要求 window 内的其他**拖动**手势（`UIPanGestureRecognizer`，含滚动视图和系统返回）等它失败）。
- **感应带里的点击照常生效**（2026-12-04 加入，hupuX 先做）：内屏侧栏按钮正好落在左侧感应带里，点了没反应。两处原因都要避开：
  - 只让拖动手势等侧滑失败；SwiftUI 自己的 `UIKitResponderGestureRecognizer`（按钮、点击）、滚动视图的 `UIScrollViewDelayedTouchesBeganGestureRecognizer`、window 的 `_UISystemGestureGateGestureRecognizer` 都不能等，否则点击被吞。
  - 「这一下返回做什么」（`EdgeBackStep.resolve`，会向响应链问第一响应者）放到 `gestureRecognizerShouldBegin`（手指真的开始滑）再算，不要在按下时（`shouldReceive`）算——在按下时算也会吃掉感应带里的点击。
  - 侧滑开始后仍会取消这次触摸，`SwipeTapGuard` 保证滑动不变成点击。
- 窄的窗格（分屏、浮窗）每侧最多占宽度的 1/4。
- 横屏时刘海一侧安全区很宽：感应带从内容开始处算起，`max(设置宽度, 安全区 + 8)`（tweak 里这样做）。
- 震动有独立开关，默认开。
- **全屏视频里也能侧滑**（2026-12-06 加入，hupuX）：网页正文里的视频全屏播放时，WebKit 会把播放器放进一个**新的窗口**，
  只装在主窗口上的识别器管不到它。每个新出现的窗口（`UIWindow.didBecomeVisibleNotification`，键盘窗口除外）都要装上侧滑；
  在 App 主窗口以外的窗口里侧滑 = 关闭全屏视频（`WKWebView.closeAllMediaPresentations`，再关掉该窗口里弹出的播放器）。

## 2. 返回顺序（每滑一次只做一步）

1. 收起键盘。
2. 退出全屏；关闭图片查看器、抽屉、弹窗（走它的「取消」）。
3. 在叠在上面的 sheet / 页面里先返回一级，没有可返回的就关闭它。拒绝关闭的（例如未发送的草稿）保持不动。
4. 面板和分栏：
   - 手指所在的那一栏 / 那一侧先处理。
   - 右边缘：在面板或分栏里返回一级，到头了再关闭它。
   - 左边缘，或从分栏自己的左边缘向右滑：直接关闭它。
   - **只有左缘返回的 App（DouDuo）也要让评论等面板两侧都能关**：面板开着时，左缘右滑、右缘左滑都关闭面板；
     页面自己的左缘返回感应带压在面板上面时，开着面板就先关面板，再滑一次才返回上一页。
     面板里头像、按钮贴着边，所以用同时识别（`simultaneousGesture`）判「按下点在感应带里 + 往里滑过触发距离」，
     不盖透明带；只有面板旁边露出可横滑的视频分页时，才在左缘加一条独占带防止同时翻页。半折常驻的评论不关。
5. 返回上一页。hupuX 和 LiLite 在松手后才开始返回动画。分栏以外左右两侧都只退一级：帖子 → 评论 → 楼中楼要一级一级退回，不要让某一侧「一口气」跳回列表（NeoFreeBird 曾让左缘直接退出整串评论页，2026-12-09 撤掉）。
6. 在其他标签页：回到第一个标签（首页）。
7. 在首页根部：列表滚到顶并刷新，配一下更重的震动。
   **Lun** 在第 5 步先检查网页是否正在加载。加载时第一次侧滑只停止加载，再滑一次才后退。由网页打开的标签页（`opener`）退到第一页后，再滑一次关闭它并回到来源标签页。
   都退到头时不刷新页面，第一滑只「待命」并显示 toast「再滑一次退出」，再滑一次退出（仍遵守第 8 步的「下一次触摸」规则）。
8. 刷新后约 3 秒内再滑一次：退出 App（`UIApplication` 的 `suspend`）。期间显示 toast「再滑一次退出」。
   **不能只看时间**（2026-12-06 加入）：退出的那一滑必须是刷新之后的**下一次触摸**。窗口上挂一个不参与识别、只计数的触摸计数器
   （Swift `EdgeBackTouchCounter`，ObjC `NFBTouchCounter` / `YTKACETouchCounter`），刷新时记下当时的计数，再滑时计数必须正好 +1。
   中间有任何点击、滚动、打开页面（计数多了），或者执行了别的返回步骤、换了标签页，都立即作废并收起 toast，下一滑重新从头算。
   判断要在触摸已经计数之后做（手指开始滑或松手时），不能在按下时（`shouldReceive`）做，否则计数还没加上。
   没有首页时间线、直接「两滑退出」的分支（NeoFreeBird）同样适用。

## 3. 侧滑区域宽度（2026-12-04 加入）

- **四个独立宽度**：外屏左、外屏右、内屏左、内屏右。只有左缘返回的 App（目前是 DouDuo）只给左侧两项。
- **内外屏判定**：窗口所在屏幕（`windowScene.screen.bounds`）的短边 ≥ 600pt 算内屏，否则算外屏。iPhone Duo 外屏短边 466，内屏 669；iPad 也归内屏一组；普通 iPhone 都是外屏。和 LiLite 的「自动旋转 外屏 / iPhone、内屏 / iPad」用同一条线。
  每次触摸开始时按当前窗口重新取宽度，所以折叠 / 展开后会立刻换成对应那组。
- **默认值**：外屏左、外屏右、内屏右 = 这个 App 原来的单一宽度；**内屏左 = 原宽度 × 1.4（四舍五入）**，给保护壳的边框留位置。
  - 「原宽度」先读旧的单一宽度设置（用户改过就沿用改过的值），没有才用代码默认值。旧键保留，只作为新默认值的基数，旧备份也还能恢复它。
  - 用户自己拖过的值存在新键里，不再受基数影响。
- **设置界面**：每项一个滑杆（步长 1pt，右侧显示「NN pt」），外加一个「恢复默认宽度」按钮（清掉四个新键）。边缘设成「仅左侧 / 仅右侧」时，可以隐藏另一侧的滑杆。
  页脚说明：内屏指 iPhone Duo 展开后的大屏（iPad 也用这一组），内屏左侧默认宽 40%。
- **实时预览**：拖动滑杆时，在当前 key window 最上层叠一层不拦截触摸的视图：
  - 对应一侧画一条与设置宽度相同的半透明色带（主题色 30% 不透明度），内侧边缘一条 2pt 实线；
  - 色带旁边垂直居中一个深色胶囊标签，写「内屏左侧 39 pt」；如果滑杆调的是另一块屏，追加「· 当前在外屏 / 内屏」（色带只示意大小）；
  - 按下滑杆就出现，松手后 0.6 秒淡出；不是拖动的改变（VoiceOver 调节、步进按钮、恢复默认）闪现约 1 秒；离开设置页立即隐藏。
- 宽度范围：Swift 版各自沿用原范围（PureTieba / DouDuo 12–64，LiLite 8–96），tweak 版 8–72。

### 3.1 触发距离（2026-12-04 加入）

- 设置里一个「触发距离」滑杆（单位 pt，步长 1，不分屏、不分左右）：手指向内滑多远，松手才算返回，到位震动也在这个点。
- **默认值 = 各 App 原来写死的距离 × 0.75**：

  | App | 原来 | 默认 | 范围 |
  | --- | --- | --- | --- |
  | PureTieba / LiLite | 100（窄窗格 宽/4） | 75（窄窗格 宽 × 0.1875） | 30–200 |
  | hupuX（新接入） | — | 75（同 PureTieba） | 30–200 |
  | YTKACE / NeoFreeBird | 64 | 48 | 20–160 |
  | DouDuo | 70（甩动预测 140） | 52.5（甩动预测 105） | 30–160 |

- 「恢复默认宽度和距离」按钮同时恢复四个宽度和触发距离。
- hupuX 和 LiLite 的快滑和慢滑使用相同的触发距离。保留快速甩动判定的 App 按第 1 节的规则处理。

## 4. 滑动永远不会变成点击（2026-12-04 加入）

- 只要一根手指移动超过约 14pt，这次触摸就不再触发按钮、行、卡片的点击，即使是从感应带外开始的滑动也一样。滑杆、文字、网页、视频进度条和 App 自己的拖动手势保留它们的触摸。
- 参考实现：`SwipeTapGuard`（PureTieba / LiLite / DouDuo 为 Swift，YTKACE / NeoFreeBird 为 ObjC）。
- 模拟器上踩过的坑：
  - UIKit 里被按住的触摸：切换滚动视图的 delayed-touches 识别器再加 view cancel 才能真正取消。
  - ScrollView 里的 SwiftUI 按钮走 SwiftUI 的 `UIKitResponderGestureRecognizer`；只有在滚动视图里、没滚动、且没有 DragGesture 通过 `.notingSwipeTapGuard()` 报到时才重置它。
  - SwiftUI `List` 的行是 UICollectionView cell 选中，需要 view cancel。
  - 不要取消其他 SwiftUI 视图的触摸，也不要在 SwiftUI 拖动接管这次滑动时取消，否则分页滑动后的下一次点击会被吞掉。

## 5. 其他

- 关掉 App 自己和边缘冲突的手势，例如 X 的侧边抽屉滑动（包括从屏幕中间拉出的那个）；头像仍可点开抽屉。
- 侧滑能替代的关闭按钮隐藏掉，例如分栏上的 ✕。
- 内屏分栏布局（见第 2 节第 4 步）里，放在自定义栏里的 `NavigationStack` 会继承屏幕边缘的 trailing 安全区（84pt），要单独处理。

---

## 各 App 的实现位置

触发距离的键：PureTieba / hupuX / Lun `edgeBack.trigger`，LiLite `gesture.backTrigger`（已加进备份与设置搜索），DouDuo `douyin_edge_back_trigger`，
YTKACE `YTKACE.Preference.Gestures.EdgeBackTrigger`（`YTKACEEdgeBackTriggerDistance()`），NeoFreeBird `android_back_gesture_trigger`（`NFBBackGestureTriggerDistance()`）。

| App | 手势 | 宽度 / 预览 | 设置界面 | 宽度键 | 基数 |
| --- | --- | --- | --- | --- | --- |
| PureTieba | `TiebaPure/Core/UI/EdgeBack.swift`（`WindowEdgeBack`、`EdgeBackPolicy`） | 同文件末尾：`EdgeBackScreen`、`EdgeBackWidths`、`EdgeWidthPreview`、`EdgeWidthSlider` | `Features/Settings/SettingsView.swift` | `edgeBack.width.<outer\|inner>.<left\|right>` | `edgeBack.edgeWidth`，28 |
| LiLite | `Sources/PiliNative/Settings/EdgeSwipePriority.swift` | 同文件末尾（同上四个类型）；`InteractionPolicy.swift` 的 `BackSwipe` | `Settings/InteractionScaleOptions.swift`（界面与手势 → 返回手势） | `gesture.backEdgeWidth.<outer\|inner>.<left\|right>` | `gesture.backEdgeWidth`，28 |
| DouDuo | `DouDuo/DYEdgeBack.swift`（`DYEdgeBackStrip`，仅左缘）；私信页 `DYEdgeSwipeBack` 用「宽度 + 8」；评论 / 分享 / 更多面板两侧关闭用同文件的 `DYEdgeSwipeClose`（`.dyEdgeSwipeClose`，宽度 + 8，右侧用基数） | 同文件：`DYEdgeBackWidth` + 共享块 | `DYSettingsScreen.swift` →「侧滑返回」 | `douyin_edge_back_width_<outer\|inner>_left` | 22 |
| YTKACE | `Tweak/Features/Gestures/EdgeBackGesture.mm` | `Tweak/Features/Gestures/EdgeBackWidth.mm` | `Tweak/Settings/YTKACESettingsPages.mm` → 手势 →「返回手势」 | `YTKACE.Preference.Gestures.EdgeBackWidth.<Outer\|Inner>.<Left\|Right>` | `…EdgeBackWidth`，24 |
| NeoFreeBird | `src/Hooks/BackGesture/BackGesture.m` | `src/Hooks/BackGesture/BackGestureWidth.{h,m}` | `src/Settings/Pages/GeneralSettingsViewController.m`（`ModernSettingsSliderCell`），注册表在 `src/Core/BHTSettings.m` | `android_back_gesture_width_<outer\|inner>_<left\|right>` | `android_back_gesture_width`，24 |
| Lun | `Sources/EdgeBack.swift`（从 hupuX 复制，去掉首页刷新 / 分栏）+ `Sources/LunBack.swift`（`Browser.backStep`：地址栏 → 页面菜单 / 标签菜单 / 查找 / 隐藏元素 / 预览链接 / 标签卡片 → 宽屏侧栏（手指在侧栏里）→ 阅读器 → 停止加载 → 网页后退 → 关闭由网页打开的标签页回到来源；`SidebarSwipe`：宽屏布局下屏幕中间右滑开侧栏、左滑收起，网页能横向滚动时让给网页） | 同 hupuX 共享块 | `Settings.swift` →「侧滑返回」（`BackGestureSection`） | `edgeBack.width.<outer\|inner>.<left\|right>` | `edgeBack.edgeWidth`，28 |
| hupuX | `ios/HupuX/HupuX/Navigation/EdgeBack.swift`（`WindowEdgeBack`、`EdgeBackPolicy`；根部动作在 `RootView.swift` 的 `updateEdgeBackRoot`，首页刷新在 `HomeView.refreshSelectedFeed`） | 同文件（与 PureTieba 共享块相同）；`EdgeBackScroll` 滚回顶部 | `SettingsView.swift` →「侧滑返回」卡片 | `edgeBack.width.<outer\|inner>.<left\|right>` | `edgeBack.edgeWidth`，28 |

Swift 四个 App（PureTieba / LiLite / DouDuo / hupuX）的共享块（`EdgeBackScreen` / `EdgeBackSide` / `EdgeBackWidths` / `EdgeWidthPreview` / `EdgeWidthSlider`）内容一致，可以直接从 PureTieba 的 `EdgeBack.swift` 末尾复制。ObjC 两个 tweak 的 `EdgeBackWidth.mm` / `BackGestureWidth.m` 也是同一份逻辑。

文案：tweak 要把新字符串加进所有语言的 `Localizable.strings`（中文写中文，其余语言先放英文），NeoFreeBird 用 `check_localization.py` 检查。

## 新 App 接入清单

1. 在 window 上挂一个 pan 识别器，按第 1 节的判定开始，`canBePrevented` 返回 NO，window 内其他**拖动**手势要求它先失败；点击类手势不要等它，返回步骤在滑动开始时才算（第 1 节「感应带里的点击照常生效」），并在感应带里试一下按钮能不能点。
2. 按第 2 节实现返回顺序；App 有分栏就做第 4 步的按栏规则。
3. 箭头指示 + 到位轻震 + 首页刷新重震 + 3 秒内再滑退出 + toast。
4. 设置：总开关、边缘（两侧 / 仅左 / 仅右）、四个宽度滑杆（带实时预览）、触发距离滑杆（默认取该 App 原有距离 × 0.75，新 App 参考 48–75pt）、恢复默认宽度和距离、震动开关、（可选）再滑一次退出开关。
5. 宽度按第 3 节：内外屏判定、旧宽度作基数、内屏左 × 1.4。
6. 加 `SwipeTapGuard`（第 4 节）。
7. 关掉 App 自己和边缘冲突的手势，隐藏多余的关闭按钮。
8. 在 iPhone Duo 模拟器的内屏和外屏都试一遍（模拟器有两块显示屏，`simctl io screenshot` 要加 `--display=`）。
9. 把这个 App 加进上面的「各 App 的实现位置」表。

## 变更记录

- 2026-12-23 hupuX 和 LiLite 的边缘返回改为松手时按距离判定。普通页不再跟手平移，卡片页不再跟手缩小。
- 2026-12-21 Lun 在网页内视频上也可横拖。启用的左右边缘保留侧滑返回，视频区域内的横拖优先于内屏侧栏，竖滑仍可滚动网页。拖动一个播放器宽度对应整段视频时长。
- 2026-12-20 Lun 的内外屏都先停止加载，再后退。全屏视频从画面中间横拖按总时长百分比定位，从启用的左右边缘向内滑仍退出全屏。

- 2026-12-19：Lun 接入（0.4.0-mav.2，从 hupuX 的 `EdgeBack.swift` 复制）。浏览器版的返回顺序见第 2 节第 7 步说明；WKWebView 自带的前进 / 后退滑动在侧滑开启时关闭。宽屏（Duo 内屏 / iPad）Safari 式布局下，两侧边缘仍是侧滑返回，**屏幕中间**右滑打开侧栏、左滑收起（`SidebarSwipe`，只在网页区域内、网页不能再向左横滚时触发；网页的拖动手势等它先失败）。侧栏开着时，从侧栏里的左缘侧滑先收起侧栏。

- 2026-12-09：NeoFreeBird 外屏（分栏以外）的评论 / 楼中楼左右两侧都逐级返回，撤掉「左缘一次退出整串评论页」（第 2 节第 5 步）。分栏里的规则不变。
- 2026-12-03：统一四个 fork 的返回顺序、分栏规则、首页刷新与再滑退出、震动开关。
- 2026-12-04：「滑动永远不会变成点击」（`SwipeTapGuard`）推广到所有 fork。
- 2026-12-04：侧滑区域宽度改为左右、内外屏分开设置，内屏左默认宽 40%，拖动滑杆时显示半透明预览；本文档建立。
- 2026-12-04：新增「触发距离」设置，所有 App 默认改为原来触发距离的 0.75 倍。
- 2026-12-04：hupuX 接入（从 PureTieba 的 `EdgeBack.swift` 复制）。返回顺序加了 hupuX 自己的两步：内屏竖屏的抽屉侧栏先收起；内屏横屏分栏里左边缘直接关闭右侧详情、右边缘在详情里逐级返回。带草稿的弹出页侧滑时走它的「放弃编辑？」确认。首页刷新前先清掉列表记住的滚动位置（`scrollPosition(id:)`），否则刷新后又跳回旧帖子。
- 2026-12-04：修复感应带里的按钮点不动（见第 1 节「感应带里的点击照常生效」）。2026-12-06 已同步到 PureTieba；LiLite / DouDuo 还没同步。
- 2026-12-06：「再滑一次退出」不再只看时间，必须是刷新后的下一次触摸（第 2 节第 8 步）。已改 hupuX、PureTieba、YTKACE、NeoFreeBird；LiLite、DouDuo 没有这个功能，不涉及。
- 2026-12-06：全屏视频窗口也装侧滑，侧滑关闭视频（第 1 节，hupuX；PureTieba 的视频走系统播放器，暂未发现同样问题）。
- 2026-12-06：hupuX 内屏分栏动画定为：右侧阅读区从右边缘滑入 / 滑出；左栏宽度直接到位并短暂淡入，不随分界线逐帧缩放（那样左栏文字会一路换行缩小）。
- 2026-12-05：hupuX 内屏横屏分栏改为按需展开（未点开帖子时列表/专区占满主栏，不分屏）；打开帖子后保留历史栈，左边缘直接关闭右侧阅读区，右边缘返回上一篇打开的帖子，没有上一篇时关闭阅读区（不会误退回左侧主栏的上一级专区）。
- 2026-12-05：DouDuo 评论面板左右两侧侧滑都能关闭（底部面板、横屏视频上移后的评论、内屏右侧评论栏、列表播放器；分享 / 更多面板同样），列表播放器的左缘返回在评论开着时先关评论。见第 2 节第 4 步。
