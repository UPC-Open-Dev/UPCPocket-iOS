# UPCPocketKit 接入 SwiftUI

`shared/` 使用根目录的 Gradle Wrapper 和版本目录构建 `UPCPocketKit`。`iosApp/` 用 XcodeGen 生成 App 工程，通过 `SchoolKitService` 适配 SwiftUI 需要的状态和页面数据。 [App 构建与侧载](../iosApp/README.md) · [Swift 适配层](../iosApp/Sources/SchoolService.swift)

## 从 GitHub Actions 获取框架

1. 登录 GitHub，在 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 中选中对应提交的成功运行。工作流在 `main` 推送、面向 `main` 的 PR 或手动触发时运行。
2. 在运行概要的 **Artifacts** 中下载 `UPCPocketKit-xcframework`。产物保存 30 天。解开下载的 ZIP，得到保留框架目录结构和文件权限的 `UPCPocketKit.xcframework.tar.gz`。 [GitHub 下载步骤](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)
3. 在仓库根目录解包，将 `UPCPocketKit.xcframework` 放入 `iosApp/Frameworks/`。更新产物时，先将上一个框架目录移出 `Frameworks/`，再解包新版本。

```sh
mkdir -p iosApp/Frameworks
tar -xzf ~/Downloads/UPCPocketKit-xcframework/UPCPocketKit.xcframework.tar.gz -C iosApp/Frameworks
```

归档中的 `LICENSE` 提供本项目与 UPCPocketCore 0.4.1 共用的 AGPL-3.0 正文。`UPCPocketCore-MIT.txt` 和 `AndroidBannerLicense.txt` 保留对应上游的 MIT 署名与许可。分发框架时保留这些文件。

如解压到其他目录，将命令中的归档路径改为实际位置。CI 的 Release 框架可用于宿主联调，包含 ARM64 真机切片和 ARM64、x86_64 模拟器切片。

## macOS 本地构建

在 macOS 上使用 JDK 17 或更新的 JDK，并通过 `xcodebuild -version` 核对 Xcode。CI 用 Xcode 26.0.1 的 SDK 编译框架，与 Kotlin 2.3.10 的 Xcode 兼容版本一致。宿主编译、iPad 模拟器测试和真机打包使用 `macos-26` 预装的 Xcode 26.2 与 iOS 26.2 平台。 [CI 镜像](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md#xcode) · [KMP 版本兼容表](https://kotlinlang.org/docs/multiplatform/multiplatform-compatibility-guide.html#version-compatibility)

```sh
./gradlew :shared:assembleUPCPocketKitDebugXCFramework
./gradlew :shared:assembleUPCPocketKitReleaseXCFramework
```

产物位于 `shared/build/XCFrameworks/debug/` 或 `shared/build/XCFrameworks/release/`。

## 链接与最低系统版本

在 Xcode 的应用 target 中加入 `iosApp/Frameworks/UPCPocketKit.xcframework` 或本地构建的框架。静态链接时选择 **Do Not Embed**，在 Swift 中使用 `import UPCPocketKit`。同一次构建链接一种配置。导出通过 Kotlin/Native 的 Objective-C 桥接。 [XCFramework 构建](https://kotlinlang.org/docs/multiplatform/multiplatform-build-native-binaries.html) · [Swift 互操作](https://kotlinlang.org/docs/native-objc-interop.html)

当前固定 Kotlin 2.3.10 和 UPCPocketCore 0.4.1。 公开版默认使用独立的公开源码集，SwiftUI 工程由共享配置和公开版入口组合生成。`shared/build.gradle.kts` 将框架下限显式设为 **iOS 15.0**。`iosApp` 使用 Observation 和 SwiftUI，应用 target 的部署下限为 **iOS/iPadOS 17.0**，`TARGETED_DEVICE_FAMILY` 为 `1,2`。 [App 工程配置](../iosApp/project.yml) · [准备脚本](../scripts/prepare-ios.sh) · [Xcode 系统要求](https://developer.apple.com/xcode/system-requirements/)

`schedule` 和 `campus` 通过版本目录的 `upcpocket-core` 固定为 `0.4.1`，Maven 地址固定在分发提交 `5eaf49d67d4d463144094b24e5321ea8f69c41f9`。Core 保留课表日期、教学周、节次、作息、通讯录搜索及公开学习平台入口。校内操作继续由公开版共享层返回 `CLOSED_SOURCE`。 [Core 发布记录](https://github.com/dlam12138/UPCPocketCore/releases/tag/v0.4.1) · [对应源码](https://github.com/dlam12138/UPCPocketCore/tree/d99f85177e849d02fa8b92d3f00f0637e805d3aa) · [Maven 分发来源](https://raw.githubusercontent.com/dlam12138/UPCPocketCore/5eaf49d67d4d463144094b24e5321ea8f69c41f9/SOURCE.txt)

回退到 `0.3.0` 时，同时恢复模块版本、Maven 工件提交，并恢复通讯录匹配和网页、场馆指引适配器，重跑共享测试、Swift 导入和 App CI。撤回单个模块时，其他 Core 依赖仍使用同一仓库与完整许可。

```mermaid
flowchart LR
    UI[SwiftUI / @MainActor] --> Kit[UPCPocketKit]
    UI --> Web[独立 WKWebView]
    Web --> CAS[校方 CAS]
    Kit -->|普通密码表单| CAS
    Web -->|课表业务 Cookie| Kit
    Kit -->|Darwin HTTP| App[校方课表和空闲教室]
    Kit --> Cache[iOS Application Support 课表快照]
```


Xcode 在 App 资源复制后将培养方案、通讯录和校历 JSON 无损压缩成 LZMA，并逐文件校验解压字节与源码一致。Git 里的 JSON 和许可继续作为原始输入。App 优先读取压缩资源，测试夹具可用原始 JSON。Kotlin/Native 的 `smallBinary` 只用于 Release 框架。 [构建压缩脚本](../scripts/pack-bundled-json.swift) · [Kotlin/Native 编译参数](https://kotlinlang.org/docs/native-binary-options.html)

## 学校账号

2026-12-08 起，校内网络接口、CAS 认证、校园地图和古镇口教学楼平面图（原卓越楼平面图）数据已按安全要求闭源抽离。公开仓库保留可编译的接口骨架和本机离线功能。

账号保存在禁止同步、仅设备解锁时可读的 Keychain 项；账号和密码写入前会校验格式。首次保存、改密、换号或删除前，宿主先持久化待清理标记，再清理课表会话及账号关联缓存。清理成功后才提交凭据变更；若中途被打断，重启或回到前台后继续阻止凭据读取与授权，直到自动恢复或账号页重试完成。导入课表和本机日程仍可使用。公开版登录入口报告接口闭源。 [学校账号使用](../iosApp/README.md#学校账号) · [账号状态](../iosApp/Sources/SchoolAccountModel.swift)

## 课表登录

`beginLogin()` 保留原有兼容句柄，入口地址为空，所有导航判定均为 `false`。`completeLogin()`、`completeAuthorizedLogin()` 和 `completeSavedLogin()` 返回 `CLOSED_SOURCE`。Swift 的 `SchoolKitService.beginLogin()` 返回 `.closedSource`。

## 仓库与状态

`PocketResult<T>` 保留可空的 `value` 与 `error`。公开版在线认证、同步和查询返回 `value == nil`、`error == CLOSED_SOURCE`。Swift 通过 `PocketIssue.closedSource` 显示闭源提示。旧签名中无法携带错误的地址与导航方法返回空地址、`nil` 或 `false`。教务旧版解析状态包含 `CLOSED_SOURCE`，与成功但没有数据的 `EMPTY` 有明确区别。

课表的 `cachedIndex()`、`cachedWeek()` 和 `cachedWeekForDate()` 保留离线读取。缺失快照时返回 `CACHE_MISSING`。`refreshIndex()` 和 `syncWeek()` 直接失败，已有缓存可继续使用。`signOut()` 清除校园课表缓存。完整版中，通过已保存学校账号重新登录验证同一账号时，会保留同一所属账号且仍属于当前有效学期的已同步周缓存；手动网页登录、切换账号或退出登录仍清空旧缓存。界面默认按需同步所选教学周，并在「设置」与课表空周提示提供手动逐周「同步整学期课表」及「刷新课表时默认同步整学期」开关（默认关闭）。空闲教室查询接受校区、日期、楼栋和第 1–13 节。全天安排的 `schedule(roomCode:date:)` 接受教室代码及日期，成功结果含 13 节状态。公开版的两种查询均返回 `CLOSED_SOURCE`。

## 成绩与学分

成绩快照使用 AES-GCM 和本机钥匙串密钥保护，按账号版本读取。公开版在串行文件队列解密和解码，提交结果时再次确认账号版本。KMP 的 `GradesReport.select(...)` 兼容原有筛选，`overview(year:term:)` 一次返回总览和分段统计。成绩页保留学分和分数统计、缓存清理，以及与随包培养方案联动的学分进度估算。公开版无法刷新在线成绩。

## 离线 V3 课表导入

课表页可选择 UTF-8 V3 文件或粘贴文本。KMP 验证学期、连续教学周、日期和课程节次，Swift 预览确认后按学期原子写入应用私有目录。错误文件会显示具体失败状态并保留旧记录。导入课表与校园缓存分开保存。 [导入接入](../iosApp/Sources/ImportedTimetableStore.swift)

## 校园通讯录与服务入口

随包保留公开办公通讯录、教师名录和培养方案。通讯录按校区及单位分组，`CampusDirectory` 保留原有搜索并提供单位和办公窗口查询；校区 `all` 返回全部窗口，`tdw` 和 `gzk` 包含两校区通用记录，`dy` 返回东营科教园区窗口。解析器可读取旧版 iOS 字段和 Android 2.2.2 的单位介绍、咨询事项、地区和邮箱。服务目录的 `calendar` 进入离线原生校历，`calendar-official` 打开教务处校历列表。Core 0.4.1 将石大云课堂和校外访问帮助的地址置空，服务目录会跳过这两个网页入口。通讯录和课表发出的校园地图请求仍可打开占位页并显示请求地点。

## e站通公开目录与指南

目录、指南和个人办件均返回闭源错误。公开版入口直接显示提示。

## 唐岛湾图书馆预约

原有选馆入口保留三个馆区。唐岛湾、古镇口东区和求是馆的登录、查询、预约与取消在公开版返回闭源错误。共享层 `ChaoxingSeatSummary` 与 `ChaoxingModel` 保留预检验证守卫字段（`guardKnown`、`needVerify`、`verifyReason`）；当 `needVerify` 为 `true` 时，禁止直连确认预约并引导用户在官方页面继续。完整版按字典序计算提交签名 `enc`，并对 `403/404/500` 配置探测失败回退为 `guardKnown = false` 而不误登出。

## 独立社区服务（失物招领、食堂评价、课程评价）与 4/5 底栏

- **统一校园评价账号（`CommunityAuth`）**：直连 `https://dining.upcpocket.cn`，禁用重定向、Cookie 与 `URLCache`，PoW 请求使用 `X-PoW-Token` / `X-PoW-Solution` 请求头。会话仅存于独立 Keychain 项（`kSecAttrService = "com.upcpocket.ios.community-auth"`、`kSecAttrAccount = "session-v1"`、`WhenUnlockedThisDeviceOnly`），**不纳入**学校 CAS `AccountCleanupCoordinator`。
- **食堂评价（`Dining`）**：直连 `https://dining.upcpocket.cn`（点赞为 `POST`/`DELETE`，目录支持 `If-None-Match` / `304`），收藏与目录缓存分别原子写入 `Library/Application Support/UPCPocketDining/favorites-v1.json` 与 `catalog-cache-v1.json`（均启用 `CompleteUntilFirstUserAuthentication` 与 `isExcludedFromBackup`），图片复用 `LostFoundImageProcessor` 去 EXIF/GPS 压缩。
- **课程评价 v1.1（`CourseEval`）**：直连 `https://eval.upcpocket.cn`（写评价附带 `X-Rating-Version: 2`，点赞为 `PUT`/`DELETE`），元数据与首页教师缓存原子写入 `Library/Application Support/UPCPocketCourseEval/meta-cache-v1.json`（启用备份排除与文件保护），复用统一 `CommunityAuth` 会话与 `CommunityPoW`。
- **学习作业（`Homework`）**：原子写入 `Library/Application Support/UPCPocketHomework/learning-assignments-v1.json`（启用备份排除与文件保护），不随学校账号清理。
- **4/5 底栏切换**：`CampusRootTabs` 通过 `UserDefaults` 键 `ui.diningBottomTabEnabled`（默认 `true`）控制一级底栏是否包含「食堂」（5 Tab：`home, timetable, services, dining, focus`；关闭时为 4 Tab：`home, timetable, services, focus`），关闭时自动卸载「食堂」分页宿主并在当前选中时回退到首页，服务页仍可打开 pushed `DiningView`。

## 本科教务考试安排

考试及教务只读查询保留共享结果模型和 Swift 可链接的仓库签名，包含受限网页验证查询（`JwxtLogin.loginUrl`、`canContinueOfficial()`、`isWebCallback(...)`、`allowsWebNavigation(...)`）及 `JwxtExamsRepository.completeWebCallback(...)`。线上查询、直连认证及网页回调在公开版均返回闭源错误或 `false` / 空字符串。`JwxtExamsModel` 接入 `DiagnosticModule.jwxt` 记录脱敏枚举事件（默认关闭）。

## 石光活动

活动列表、详情和认证返回闭源错误。普通服务目录没有石光入口。

## 校园卡流水

流水的在线认证和查询返回闭源错误。余额可读取匹配当前账号的本机旧快照和趋势，刷新返回闭源错误。账号变更继续清理相关数据。

## 宿舍电量

唐岛湾保留既有单读数缓存供首页和组件使用。宿舍表、空调表、各表已选楼号/房间号与趋势另存于本机 `tangdaowan-power-history-v1.json`，文件原子写入，排除备份并使用首次解锁后可访问的文件保护。每个楼栋与房间保留最近 60 点，间隔不足 8 小时的读数替换最新点。在线查询使用来自学校页面楼号下拉的模态列表选择器（按「空调」区分寝室与空调楼栋），避免手输短号与学校全称不一致。唐岛湾线上查询和古镇口原生查询在公开版显示闭源提示。

## 校园地图

地图数据、路线与定位实现、古镇口教学楼平面图（含 `ZhuoyueFloorA`/`B`/`Page5` 与 `WeishiFloorC2`）和房号检索均已抽离，两个原生入口显示闭源提示。`CampusMap.parse` 返回 `CLOSED_SOURCE`，`FloorPlanCatalog.load` 抛出 `PocketIssue.closedSource`。公开 App 不请求地图定位权限。

## 本机日程与专注

- `LocalPlanner` 默认以原子 JSON 写入 `Library/Application Support/UPCPocketPlanner/local-planner-v1.json`（开启 `CompleteUntilFirstUserAuthentication` 与 `isExcludedFromBackup`，并在升级后首次读取时从旧版 `UserDefaults` `localPlanner.v1` 迁移并移除旧键）。宿主在串行文件队列恢复和保存快照。冷启动收到的待办链接会等恢复完成再解析目标。事项更改写入成功后才发布提醒和组件快照。写入失败时保留当前进程中的更改，可点「重试保存」。读取损坏时禁止覆盖原文件。日程待办与专注状态使用各自的观察入口。已有 `scheduledAt` 仍表示一个本机排期时间点，可选的 `scheduledEndAt` 表示结束。旧数据直接读取，原事项 ID、完成状态、待办截止、排序、提醒和专注记录随快照保留。时段按上海时间录入和显示，结束必须晚于开始。 [本机模型](../iosApp/Sources/PlannerModel.swift)
- 首页当天安排和周日期标记、课表个人日程和日程待办按所选上海日期读取。时段和日窗口均用半开区间，开始早于日窗口结束且结束晚于日窗口开始时显示，结束于 00:00 的时段在其结束日不显示。跨日列表显示两端日期和时间，首页将延续到当天的日程排在当天开始处。待办截止排序和一次性提醒独立使用各自字段。 [日程编辑与列表](../iosApp/Sources/PlannerAgenda.swift)
- 番茄钟持久化截止时间或暂停余量，恢复前台时以原截止时间归档专注记录。开始和继续可请求系统通知权限，运行中延长或切换阶段会更新一次性请求。暂停、结束、取消和完成只清理 `upcpocket.focus.phase-complete` 的待触发请求；重新启动时可恢复仍有效的请求。系统拒绝授权、通知队列已满或调度失败时，计时和记录照常。番茄钟与待办共用通知系统配额，已有待办请求会保留。 [番茄钟通知](../iosApp/Sources/FocusNotifications.swift) · [待办提醒](../iosApp/Sources/TaskReminders.swift) · [Apple 本地通知](https://developer.apple.com/documentation/UserNotifications/scheduling-a-notification-locally-from-your-app)

## 持久化与验收


已有校园课表快照位于 `Library/Application Support/UPCPocketKit`（启用 `CompleteUntilFirstUserAuthentication` 与 `isExcludedFromBackup`），并兼容只读读取与迁移/清理旧版 `Library/Caches/UPCPocketKit` 快照。`cachedWeekForDate()` 只读取缓存。导入课表使用单独的本机存储。JVM 运行基于临时目录和合成数据的回归。

SwiftUI 使用本机持久化保存置顶服务、外观、首页偏好、引导状态（`GuidePreferencesStore` 的 `guide.onboardingCompleted` 与 `guide.lastSeenRelease`，独立于学校账号清理）、视图偏好、导入课表、本机自建课程、个人日程和专注记录：导入课表存放在 `Library/Application Support/ImportedTimetableV3/`，个人日程/待办与专注快照明文存储在 `Library/Application Support/UPCPocketPlanner/local-planner-v1.json`，两者均启用 `CompleteUntilFirstUserAuthentication` 与 `isExcludedFromBackup`；`AppearanceModel` 通过 SwiftUI 环境传播显示模式、材质、字体（`appearance.fontFamily`，默认系统衬线 `.serif`，零体积增量，可切为 `.system`）、配色及自定义背景（`CustomBackgroundStore` 使用系统 `PhotosPicker` 选取图片并在 `Library/Application Support/UPCPocketAppearance/` 下采样保存 JPEG，自动排除备份并从全局背景提取推荐主题色，不新增相册权限）。`HomePreferencesModel` 保存头图开关、节日诗词/自定义座右铭、纪念日与模块显隐顺序。`DiagnosticSettingsModel` 默认关闭；启用后仅记录固定枚举状态码至 `Library/Application Support/UPCPocketDiagnostics/events.jsonl`（24 小时 / 1 MiB 滚动清理，排除备份），换号/删号或停用时立即清空并在清理未完成前阻止导出。课程、日程和专注均使用上海校园日期。退出课表账号只清理课表会话与课程缓存。 [导入课表存储](../iosApp/Sources/ImportedTimetableStore.swift) · [外观设置](../iosApp/Sources/AppearanceModel.swift) · [首页偏好](../iosApp/Sources/HomePreferences.swift) · [诊断模型](../iosApp/Sources/Diagnostics/DiagnosticSettingsModel.swift) · [本机日程与专注](../iosApp/Sources/PlannerModel.swift)

## 桌面与锁屏小组件

桌面与锁屏小组件通过嵌入式 WidgetKit 扩展 `UPCPocketWidgets`（`com.upcpocket.ios.widgets`，支持 iPhone/iPad `1,2` 与 iOS 17.0 下限）与主应用共享只读快照。[WidgetShared](../iosApp/WidgetShared/) 与 [Widgets](../iosApp/Widgets/) 以 `APPLICATION_EXTENSION_API_ONLY=YES` 编译，不链接 `UPCPocketKit`。主应用内的 [TimetableWidgetBridge](../iosApp/Sources/TimetableWidgetBridge.swift) 与 [CompanionWidgetBridges](../iosApp/Sources/CompanionWidgetBridges.swift) 在启动（等待各缓存/存储就绪后）、场景前后台切换及对应数据变化时，经 [WidgetSnapshotFileStore](../iosApp/WidgetShared/WidgetSnapshotStore.swift) 将只读快照原子写入 App Group 容器的 `Library/Application Support/UPCPocketWidget/` 目录（包括 `timetable-widget-v1.json`、`card-balance-widget-v1.json`、`power-widget-v1.json` 与 `todo-widget-v1.json`，优先读取 `UPCPocketAppGroupIdentifier`，其次推导 `group.<hostBundleId>`，并在无 App Group 侧载场景安全降级不写盘）。自动写入仅在内容变更时请求 `WidgetCenter` 刷新。点按组件通过 `upcpocket://timetable?day=YYYY-MM-DD`、`upcpocket://card`、`upcpocket://power`、`upcpocket://todo`（含 `?action=create` / `?id=<UUID>`）或 `upcpocket://account` 拉起主应用对应页面；换号或删号时 `AccountCleanupCoordinator` 会立即清理校园课表与校园卡余额组件快照（校园卡组件快照不保存学号）。

「设置 → 桌面与锁屏小组件」列出今日课表、今明课表、本周课表、校园卡余额、宿舍电量及待办清单的桌面和锁屏尺寸。组件扩展与设置页共用尺寸清单。状态页读取四份磁盘快照，显示上海时间写入时间、数据可用状态及 App Group 不可用、无文件或读取失败。「立即同步」使用当前本机数据强制重写可用快照，遵循现有缓存恢复、账号切换和清理约束。写入后请求 WidgetKit 刷新，显示时机由系统决定。 [尺寸清单](../iosApp/WidgetShared/PocketWidget.swift) · [设置与诊断](../iosApp/Sources/WidgetSettingsView.swift) · [Apple 组件刷新说明](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/) · [Apple 组件交互说明](https://developer.apple.com/documentation/widgetkit/adding-interactivity-to-widgets-and-live-activities)

课表组件快照 v3 覆盖上海时间当前周前后各两周，共 35 天，包含课程展示字段、本机日程和带截止时间的未完成待办。主应用启动或同步组件时重建旧 v2 快照。换号时清除校园课程快照，按实际保存的课表来源保留已导入的快照，后续同步重新写入本机安排。周组件使用 App Group 的 `timetable-week-offset-v1.json` 记录自然周起点与 −2 至 +2 的偏移，进入新一周时使用零偏移。按键通过 WidgetKit 的 App Intent 刷新。课表、余额、电量和待办组件内容标记为隐私敏感，WidgetKit 按系统的锁定访问设置遮盖内容。 [Android 组件数据边界](https://github.com/dlam12138/UPCPocket/blob/7106abb3614d5208e6f3f3e44cb6edb1d7c83781/docs/PRIVACY.md#小组件与刷新) · [Apple WidgetKit 隐私遮盖](https://developer.apple.com/documentation/widgetkit/creating-a-widget-extension#Hide-sensitive-content)

## CI 与真机验收

向目标为 `main` 的 PR 补加 `run-full-ci` 后，[独立的标签工作流](../.github/workflows/full-ci-label.yml) 会调用同一份 KMP CI 完整检查。其他新增标签只会跳过独立入口，不申请运行器。原有三项必填检查仍由 `KMP CI` 的打开、推送和重新打开事件提供。标签补跑使用独立名称与并发组，不替代必填检查。保留标签时，后续提交也会在常规 CI 中运行完整检查。

Ubuntu 和 Windows CI 运行 common metadata 编译和 JVM 测试。macOS CI 按 `shared/` 与 Gradle 关键文件指纹缓存 Release `UPCPocketKit.xcframework`（`workflow_dispatch` 可勾选 `rebuild_xcframework` 强制重编），并在所有触发中校验架构切片、iOS 15.0 Swift 导入、公开版 XcodeGen 配置边界与 iPad 模拟器 Swift 单元测试。`main` 推送、手动 `workflow_dispatch` 以及带有 `run-full-ci` 标签的 PR 还会额外构建并校验无签名 Release IPA（`UPCPocket-unsigned`，同时检查主应用 `UPCPocket.app` 与嵌入式组件扩展 `UPCPocket.app/PlugIns/UPCPocketWidgets.appex` 的 `arm64` 切片、`Info.plist` 约束（包括 `NSExtensionPointIdentifier`、ATS 例外域名和 `upcpocket` URL Scheme）及无签名状态）和运行 Release `UPCPocketOfflineUI`（UI 测试启动参数传入 `-upcpocket.skipAutoGuide` 跳过首屏引导）及启动耗时测量；普通 PR 默认跳过这两项重任务并通过 `concurrency` 取消同一 PR 的过期运行。用本人账号签名安装后，在校园网络中核验登录、验证码、Cookie 交接、单周同步及退出。 [iPad 试跑](../iosApp/README.md#windows-侧载到-ipad)
