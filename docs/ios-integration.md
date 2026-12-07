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

归档包含项目的 `LICENSE` 及上游 MIT 许可 `CampusMap-MIT.txt`、`UPCPocketCore-MIT.txt` 和 `AndroidBannerLicense.txt`，分发框架时须一并保留。App bundle 也包含这些许可，地图许可位于 `CampusMapResources/`。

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

当前固定 Kotlin 2.3.10 和 Ktor Darwin 3.4.4。`shared/build.gradle.kts` 将框架下限显式设为 **iOS 15.0**。`iosApp` 使用 Observation 和 SwiftUI，应用 target 的部署下限为 **iOS/iPadOS 17.0**，`TARGETED_DEVICE_FAMILY` 为 `1,2`。 [App 工程配置](../iosApp/project.yml) · [准备脚本](../scripts/prepare-ios.sh) · [Xcode 系统要求](https://developer.apple.com/xcode/system-requirements/)

`classroom`、`schedule` 与 `campus` 通过版本目录的 `upcpocket-core` 统一锁为 `0.4.0`。`settings.gradle.kts` 按工件提交固定可匿名读取的公开 Maven 地址。课表日期词法、教学周对齐、周标签展开和作息表使用 Core，日历有效性及端侧协议行为由共享层处理。 [Core 发布记录](https://github.com/dlam12138/UPCPocketCore/releases/tag/v0.4.0)

回退到 `0.3.0` 时，同时恢复模块版本、Maven 工件提交，并恢复通讯录匹配和网页、场馆指引适配器，重跑共享测试、Swift 导入和 App CI。撤回单个模块时，其他 Core 依赖仍使用同一仓库与完整许可。

```mermaid
flowchart LR
    UI[SwiftUI / @MainActor] --> Kit[UPCPocketKit]
    UI --> Web[独立 WKWebView]
    Web --> CAS[校方 CAS]
    Kit -->|普通密码表单| CAS
    Web -->|课表业务 Cookie| Kit
    Kit -->|Darwin HTTP| App[校方课表和空闲教室]
    Kit --> Cache[iOS Caches 课表快照]
```

## 学校账号

设置首项显示「学校账号」及保存状态。课表右上角的账号按钮和初次使用时的「设置学校账号」打开同一页面。Swift 宿主用单条、禁止同步的 Keychain 项保存账密，设备解锁时可读；登录名与密码在写入前统一校验格式（账号 1–128 字符且不含空白与控制字符，密码 1–512 字符且不含空字符）。「已保存」表示已写入钥匙串。已保存账号可将账号留空，只填写并确认新密码。需要校方认证时，由业务页面开启自己的登录尝试。 [Apple 钥匙串访问级别](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly)

首次保存、改密、换号和删除前，宿主会先在 `Library/Application Support/UPCPocketAccount/cleanup-pending.v1`（排除备份、`CompleteUntilFirstUserAuthentication`）落盘待清理标记，再关闭课表会话并触发 [AccountCleanupCoordinator](../iosApp/Sources/AccountCleanupCoordinator.swift) 清理校园卡余额、成绩快照、培养方案目标、桌面组件与本机诊断等个人缓存；全部清理成功后移除标记并提交钥匙串变更。若清理中途被故障或杀进程打断，重启或回到前台后会继续阻止个人凭据读取与授权令牌签发，直到启动/前台自动恢复或账号页手动重试完成清理。单独退出课表会话后仍可使用已保存账号。导入课表及本机日程继续可用。 [账号状态](../iosApp/Sources/SchoolAccountModel.swift)

## 课表登录

1. 初次使用校园课表时，界面引导保存学校账号。返回课表后点「刷新课表」，需要授权时调用 `UpcPocket.shared.timetable.beginLogin()`。有已保存账号时读取一次凭据，用同一 `TimetableLogin` 调用 `completeSavedLogin(login:username:password:authorization:)`。共享层先核对固定的 CAS HTTPS 地址和普通密码表单。页面引用脚本或样式时，须匹配已核对的校方资源版本。每次尝试最多提交一次密码，随后核对课表回跳和业务 Cookie。校方要求交互、页面结构变化或资源校验失败时，`AUTH_REQUIRED` 保留该尝试并转到校方网页。无法读取凭据时使用校方网页，也可在「课表说明」直接打开。其他失败保留仍合法的旧缓存并提供重试。新会话确认索引后替换原快照，宿主撤下旧课程并同步所选周。
2. 网页流程为每次尝试创建独立的 `WKWebViewConfiguration`，设置 `websiteDataStore = .nonPersistent()`，加载 `loginUrl`。
3. 在 `WKNavigationDelegate` 中用 `attempt.allowsNavigation(url:)` 判断文档导航，拒绝空 target frame、弹窗及不匹配的 URL，并使用系统默认 TLS 校验。用户可点「填入已保存账号」，将账号密码填入与本次业务匹配的校方 CAS 主文档。填入后核对页面上的实际值，再提示本人点校方页面的登录按钮并按校方要求完成验证。 [WebKit 临时存储](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent())
4. 主文档加载完成后，用 `attempt.isLandingPage(url:)` 检查课表落地页。从本次 WebView 的 Cookie store 读取 Cookie，向 `completeAuthorizedLogin(login:landingUrl:cookies:authorization:)` 传入精确属于 `app.upc.edu.cn` 的项和本次授权对象。每次尝试只开启一个交接请求。 [读取 WebKit Cookie](https://developer.apple.com/documentation/webkit/wkhttpcookiestore/getallcookies(_:))
5. KMP 以已校验的 Cookie 请求课表索引，只有索引读取且新快照落盘成功时才返回 `TimetableIndex`。收起登录视图并释放独立 WebView。网页交接前关闭时调用 `cancelLogin(login:)`，已有课表缓存可再次读取。交接开始后等待验证结果，失败时结束尝试并提供重试。 [登录页面](../iosApp/Sources/SchoolLoginView.swift) · [会话状态](../iosApp/Sources/TimetableModel.swift)

同一次课表尝试的密码表单和网页交接复用同一个 `TimetableAuthorization`。宿主用同一把锁保护账号令牌的失效和授权回调。回调在令牌有效时同步登记请求或执行缓存替换，锁在回调返回时释放。账号令牌失效时调用 `revoke()` 取消已登记请求。退出课表、取消授权和替换尝试会取消对应请求。已在途的响应在处理和提交前复核授权。

接入片段使用 Swift async 导入。导航代理应先持有 `TimetableLogin`，再调用 `webView.load`。

```swift
import UPCPocketKit
import WebKit

@MainActor
func completeTimetableLogin(
    attempt: TimetableLogin, webView: WKWebView, authorization: TimetableAuthorization
) async throws -> PocketResult<TimetableIndex>? {
    guard let landing = webView.url?.absoluteString,
          attempt.isLandingPage(url: landing) else { return nil }

    let webCookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
    guard webView.url?.absoluteString == landing, !Task.isCancelled else { return nil }

    let cookies = webCookies.compactMap { cookie -> TimetableWebCookie? in
        let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
        guard domain.lowercased() == "app.upc.edu.cn" else { return nil }
        return TimetableWebCookie(
            name: cookie.name, value: cookie.value, domain: cookie.domain, path: cookie.path,
            expiresAtEpochMillis: cookie.expiresDate.map {
                Int64($0.timeIntervalSince1970 * 1000)
            } ?? Int64.max
        )
    }
    return try await UpcPocket.shared.timetable.completeAuthorizedLogin(
        login: attempt, landingUrl: landing, cookies: cookies, authorization: authorization
    )
}
```

## 仓库与状态

`PocketResult<T>` 的 `value` 和 `error` 只有一个有值。业务错误使用 `PocketError`，界面可据此呈现状态。Kotlin 枚举通过 Objective-C 以类导入，Swift `switch` 保留 `default`。可在 `@MainActor` 上调用 suspend 方法的 `async throws` 导入或使用生成的 `completionHandler`。Swift Task 取消与 Kotlin 协程取消应分别处理。视图切换时可以忽略已过期的任务结果，身份切换时调用下列明确的会话操作。 [Swift suspend 导入](https://kotlinlang.org/docs/native-objc-interop.html#suspending-functions)

| 仓库方法 | 行为 |
| --- | --- |
| `timetable.cachedIndex()`、`cachedWeek(year:term:week:)` | 首屏可直接读取本地快照。`CACHE_MISSING` 表示没有匹配的缓存。 |
| `timetable.cachedWeekForDate(date:)` | 读取覆盖所选上海校园日期的完整缓存周。多个学期都覆盖该日时，按学期日期范围及当前学期判定。选定学期同一教学周有多份时取最新一份。覆盖冲突无法消解时返回 `PROTOCOL`。 |
| `timetable.refreshIndex()` | 使用当前会话查询学期索引，保留学期信息一致的已同步周。 |
| `timetable.syncWeek(year:term:week:)` | 用索引中的学年和学期标识查询所选教学周。成功空周的 `meetings` 为空，且仍有七天 `dates`。 |
| `timetable.signOut()` | 使当前会话和未完成的登录失效并清除课表缓存。返回 `nil` 表示清除成功。返回 `STORAGE` 时提示重试清除，当前进程会阻止读取此前的课表。 |
| `classrooms.query(query:)` | 接受 `FreeClassroomQuery`，包含 `Campus`、上海日期、教学楼（全部传 `全部`）和 `1...13` 范围内的节次。返回选楼项、目录和 `availableRooms`。 |
| `UpcPocket.shared.power.cached()`、`save(building:room:kwh:)`、`clear()` | 读取、提交或清除手工记录。楼号、房间号、读数和 Unix 毫秒记录时间一起原子保存，`CACHE_MISSING` 表示尚无记录。 |
| `UpcPocket.shared.power.estimate(amount:unitPrice:)` | 以元和元/度的十进制字符串计算预计电量，分别支持两位和四位小数，结果按四舍五入保留两位小数。无效金额或无效、为零的单价返回 `INVALID_INPUT`。 |
| `CampusDirectory.companion.parse(raw:)` | 校验办公通讯录的 UTF-8 JSON，成功返回可查询的目录，资源损坏或不符合格式时返回 `nil`。 |
| `directory.search(campus:keyword:)` | 校区使用 `tdw` 或 `gzk`。支持 111 条离线办公窗口检索：兼容 `"all"` 全校通用条目（在 `tdw` 与 `gzk` 中均命中）、`400` 服务热线、`duties`/`category` 字段及无电话但具地址或职责的窗口。 |

`AUTH_REQUIRED` 表示需要建立新的业务会话，`LOGIN_IN_PROGRESS` 表示登录交接未结束。`SUPERSEDED` 表示该调用所属的会话或尝试已被替换，界面丢弃对应结果。`TIMEOUT`、`NETWORK`、`UPSTREAM` 可提示稍后重试。`PROTOCOL`、`RESPONSE_TOO_LARGE` 表示学校返回无法使用。`INVALID_INPUT` 表示调用参数越界，`STORAGE` 表示本地读写失败。换号或退出时，宿主也应清空页面已持有的个人数据。

课表日期使用上海校园日期的 `yyyy-MM-dd`。`isoWeekday` 周一为 1、周日为 7。`fetchedAtEpochMillis` 是 Unix 毫秒时间戳，缓存里的 `currentWeek` 是当时学校报告的周次。可用 `TimetableBellSchedule.shared.timeForPeriod(period:)` 取得第 1 至 12 节的学校作息。第 13 和 14 节返回 `nil`。Kotlin `Int` 在函数参数中通常导入为 `Int32`，可空 `Int` 和列表中的 `Int` 使用 `KotlinInt`。

## 成绩与学分

在「服务 → 学习与空间 → 成绩与学分」点「教务同步」开始授权。普通登录使用已保存的学校账号，直接校验成绩学期索引并逐学期读取。需要校方交互时，同一授权尝试进入临时网页登录，完成后接续成绩读取。成绩页提供「学校成绩网页」入口。 [Android 成绩认证](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcGradesAuthenticator.kt)

宿主用 `UpcPocket.shared.createGradesRepository()` 和 `beginLogin()` 创建本轮尝试。`completeSavedLogin` 接收本次账号凭据及授权对象。网页登录由 `completeAuthorizedLogin` 在同一授权尝试下接收成绩业务 Cookie。索引校验成功后，`syncTermsWhileCurrent` 逐学期报告成功、失败和未请求。成功空学期仍保留学期状态。某学期授权失效后停止后续请求，已经取得的学期保留在本轮报告内。离页时先取消本尝试的请求，再调用 `end(login:)`，迟到结果由界面代次丢弃。 [Android 成绩统计](https://github.com/dlam12138/UPCPocket/blob/c6d3d350c2bfdcdd03101ef9270dd65948b0215c/feature/grades/src/main/kotlin/com/upcpocket/app/grades/ui/GradesStatistics.kt)

- **加密离线成绩快照**仅在已保存账号完成原生 CAS 登录、同步后仍匹配 `accountVersion` 时写入。使用 `CryptoKit.AES.GCM` 和设备钥匙串中独立的 256-bit 密钥原子写入 `Library/Application Support/UPCPocketKit/grades/grades-snapshot-v1.json`。密钥仅在本机解锁时可读，禁用钥匙串同步。文件排除系统备份，并使用 `completeFileProtectionUntilFirstUserAuthentication`。部分学期失败时保留同账号此前完整加载的学期，切换或删除学校账号时清理快照。网页授权结果仅在成绩页本次查看期间保留，离页即清除。培养方案读账号绑定的成绩。旧版快照缺少授权来源，从升级后首次原生同步开始重建。 [iOS 快照实现](../iosApp/Sources/GradesSnapshotStore.swift) · [Android 成绩服务](https://github.com/dlam12138/UPCPocket/blob/7106abb3614d5208e6f3f3e44cb6edb1d7c83781/feature/grades/src/main/kotlin/com/upcpocket/app/grades/GradesService.kt)
- **培养方案个人分类学分进度**：[CurriculumCreditProgress](../iosApp/Sources/CurriculumCreditProgress.swift) 与 [CurriculumTargetStore](../iosApp/Sources/CurriculumTargetStore.swift) 按 Android `CurriculumCreditProgress` 规则（NFKC 规范化、`Decimal` 精确加减、专业方向过滤、通识选修与冲突模块保守待核对、重修/补考/同名归入「未归类 / 待核对」）基于随包 89 份 JSON（含 2024/2025 学院归属同步后的最新 17 份文件）与本机已同步成绩估算各模块学分进度。目标选定（年级/学院/专业/可选方向）按 `accountVersion` 隔离持久化并在换号/删号时清理；页面持续标注「仅基于本机已同步成绩缓存与公开培养方案估算，非教务系统官方毕业审核结论，请以教务系统执行计划为准」。 [进度卡片](../iosApp/Sources/CurriculumProgressSummaryView.swift) · [培养方案目录](../iosApp/Sources/CurriculumView.swift)

## 离线 V3 课表导入

- `TimetableV3Importer.shared.parse(raw:importedAtEpochMillis:)` 同步解析用户提供的 V3 UTF-8 JSON；时间参数为 Unix 毫秒。它不需要校园登录，不发网络请求，也不读写在线课表缓存。
- 成功的 `ImportedTimetable` 包含学期 `term`、按教学周排序的完整 `weeks`，以及解析后课程时段数 `courseCount`。计数包含数据中的第 13–14 节。iOS 周网格按第 1–12 节范围内的课程判断是否有课。跨界课程在网格中显示可见部分，详情保留原始节次。
- `TimetableMeeting.importedClock` 保存导入时验证过的可选时段文本（`HH:mm–HH:mm`）；缺失、无效或分成多个节次区间时为 `nil`，在线课表也为 `nil`。Swift 端缺失时按学校作息回退。
- 文件头、学期或周结构不符合 V3 约定时返回 `INVALID_INPUT`；共享单周解析器拒绝周内容时可返回 `PROTOCOL`。超过 16 MiB 或 10,000 个解析后课程时段返回 `RESPONSE_TOO_LARGE`。校验失败不会写入或替换已有导入。
- 宿主在用户确认预览后，将原文按学期原子写入 App 沙盒，并与在线缓存分开。选择导入来源时，首页在导入学期之外显示无匹配日期，不回退到在线数据。 [Swift 导入与存储](../iosApp/Sources/ImportedTimetableStore.swift) · [KMP 解析器](../shared/src/commonMain/kotlin/com/upcpocket/shared/timetable/TimetableV3Importer.kt)

## 校园通讯录与服务入口

XcodeGen 将 `DirectoryData.json` 加入 App bundle。SwiftUI 从 bundle 加载该资源，KMP 负责解析、校验和筛选，跨字段词匹配委托 Core；公开入口和场馆指引通过窄桥读取 Core 固定字符串，URL 构造和打开行为仍由 Swift 处理。资料只收录学校公开的办公电话、办事地点和官网来源，离线可用。空闲教室、校园通讯录和地图使用原生页面，官网条目通过系统内置浏览页交接。 [SwiftUI 通讯录](../iosApp/Sources/DirectoryView.swift) · [KMP 目录](../shared/src/commonMain/kotlin/com/upcpocket/shared/directory/CampusDirectory.kt) · [资料许可](../iosApp/Sources/DirectoryLicense.txt)

## e站通公开目录与指南

从「服务 → 校务与成长 → e站通」可按事项名称和部门搜索、翻页和查看公开办事指南。指南按校方提供的信息展示说明、所需材料、办理时间地点和收费。实际办理使用系统浏览页打开固定校方门户。 [学校 e站通](https://service.upc.edu.cn/) · [Android 公开协议](https://github.com/dlam12138/UPCPocket/blob/c6d3d350c2bfdcdd03101ef9270dd65948b0215c/feature/service-portal/src/main/kotlin/com/upcpocket/app/serviceportal/ServicePortalHttp.kt#L89-L144)

- `UpcPocket.shared.eStation.loadCatalog()` 返回 `PocketResult<EStationCatalog>`。页内搜索使用快照的 `search(keyword:page:)`，按名称和部门匹配，每页 20 项。搜索和翻页读取当前内存目录。空目录与请求失败各有结果，刷新失败时可继续浏览上次成功加载的目录。
- `eStation.loadGuide(catalog:rowKey:)` 按所选快照行读取指南。共享层校验返回的事项编号，并将重号或名称不一致标作可能歧义。指南里的外部主机只供参考，办理按钮使用 `eStation.officialPortalUrl`。
- 目录和指南均使用匿名 HTTPS 请求，数据只保留在当次页面。需要校方授权或交互时，用户可在学校网页继续。Swift 在请求过期后丢弃对应结果。 [原生页面](../iosApp/Sources/EStationView.swift) · [共享协议测试](../shared/src/commonTest/kotlin/com/upcpocket/shared/estation/EStationRepositoryTest.kt)

### e站通 3-Tab 一体化与个人办件

[EStationView](../iosApp/Sources/EStationView.swift) 将公开办事指南与个人办件收拢为统一三标签页（「办事指南」「待处理」「在办」），顶部工具栏提供当前分类刷新与「学校账号」快捷入口，并在标签下方统一展示个人办件登录状态、学校网页入口与「结束授权」。切换至「待处理」或「在办」且已保存学校账号时自动使用当前账号调用 `EStationPersonalRepository` 完成同步，校方需要交互时由临时网页接续验证。个人记录按当次校方会话归属，仅保存在页面内存并在离开页面或变更学校账号时清理。本人实际办事和提交通过校方门户。 [个人办件状态机](../iosApp/Sources/EStationPersonalModel.swift) · [iOS 个人办件实现](../shared/src/commonMain/kotlin/com/upcpocket/shared/estation/EStationPersonal.kt) · [Android 个人办件认证](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcServicePortalAuthenticator.kt)

## 唐岛湾图书馆预约

从「图书馆座位预约 → 唐岛湾图书馆」点「同步图书馆」。`TangdaowanLoginRepository` 使用已保存的学校账号，经校方 CAS 回跳取得应用令牌。校方要求交互时，由非持久网页继续。Swift 交换座位系统令牌，并在查询前核对服务器返回的登录名。离页、切换账号或业务会话失效时清空本次结果，丢弃迟到响应。 [Android 唐岛湾认证](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcLibraryAuthenticator.kt) · [iOS 会话与预约](../iosApp/Sources/Library/LibraryModel.swift)

按馆舍、日期和房间选择座位，可按座号搜索或按座位图浏览。预约和取消均需确认。预约提交前重新读取座位、时段和验证码要求，提交后通过当前预约与历史核对结果。网络中断或结果不明确时，请在「我的预约」核对，未确认的相同预约会阻止重复提交。需要校方预约验证码时，可通过「打开官方预约网页」继续。 [Android 唐岛湾座位协议](https://github.com/dlam12138/UPCPocket/tree/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/library/src/main/kotlin/com/upcpocket/app/data/library) · [Android 超星座位协议](https://github.com/dlam12138/UPCPocket/tree/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/library/src/main/kotlin/com/upcpocket/app/data/chaoxing)

### 古镇口东区与求是馆超星座位

从「图书馆座位预约 → 古镇口东区图书馆 / 求是馆」可直接使用应用内原生超星选座，同时保留各自官方网页入口：

- `UpcPocket.shared.createChaoxingLoginRepository()` 提供 `ChaoxingLoginRepository`：使用已保存学校账号走 `office → tyrzfw/auth3/upc/cas/init → cas.upc.edu.cn → tyrzfw/cas/index → passport2-api/casreceive → office` SSO 链路（请求附带移动端 `User-Agent` 与 `Accept-Language: zh-CN,zh;q=0.9`），合并/拆分 `Set-Cookie` 后签发单次可用的 `ChaoxingSessionToken`。需要验证码或校方交互时回退到 [非持久 WebKit 登录页](../iosApp/Sources/Library/ChaoxingLoginView.swift)，仅在同时取得 `oa_uid` 与 `oa_deptid` 后采纳内存 Cookie。
- [ChaoxingModel](../iosApp/Sources/Library/ChaoxingModel.swift) 在激活会话前读取座位入口页 `userLoginInfo.userInfo.sno` 并核对与本机保存账号一致（不在界面展示）；换号或退出登录时立即清空内存会话并拒绝迟到回调。
- [ChaoxingRepository](../iosApp/Sources/Library/ChaoxingRepository.swift) 与 [ChaoxingSeatView](../iosApp/Sources/Library/ChaoxingSeatView.swift) 支持古镇口东区（`seat`）与求是馆（`seatengine`）：今明两日区域列表与余座统计、房间开放规则与时长约束、「按座位选」（支持浮点坐标+旋转角的缩放平移 `Canvas` 座位图与列表切换）及「按时段找」、选中座位 `getusedtimes` 占用时段展示。
- 预约提交先拉取官方选座页取得 `submit_enc`、`wfwEngineEnc` 与 `riskCheckOpen` 标记，再按 `submitVerify` 规则计算小写 MD5 `enc`，经过二次状态与时间 rules 复核后单次 `POST submit`；`riskCheckOpen=true` 或返回验证码要求时引导用户到官方页完成；网络异常或非严格布尔响应标记为「提交结果未知」并锁定重复提交。

## 本科教务考试安排

从「服务 → 教务系统」点「同步教务」，使用已保存的学校账号。独立的 `JwxtExamsRepository` 通过 HTTPS 接续学校认证，核对学籍卡片中的完整学号后加载考试安排选项。随堂考试与缓考各用自己的查询选项，等级考试直接读取成绩表。「缓考记录」可单独读取补考报名状态，办理请打开教务官网。

`completeSavedLogin` 和 `query` 继续提供考试安排选项和结果。`loadInClassOptions` 与 `queryInClass` 按学期和考试类别查询随堂考试，`queryLevel` 读取等级考试，`loadDeferredOptions` 与 `queryDeferred` 按学期查询缓考记录，`queryMakeupStatus` 读取补考报名状态。筛选值来自对应的学校选项，包含服务器提供的空值「全部」。有业务表头的空表返回 `EMPTY`，无法识别的内容返回协议错误；会话 Cookie 变化时重新核对本人身份。校方要求交互时，可到教务官网查询，返回 App 后主动重试。离页或账号变化时清除本次会话和考试结果。

端点、表单和字段映射对照 Android 主线 `bdcf3e9`，与 MIT 版本 `cbb8216` 的本次考试协议和合成测试夹具一致。iOS 经现有 KMP HTTPS 会话访问这些只读端点，并适配 SwiftUI。 [Android 主线教务](https://github.com/dlam12138/UPCPocket/tree/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/jwxt) · [MIT 版 Android 教务服务](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/feature/jwxt/src/main/kotlin/com/upcpocket/app/jwxt/JwxtService.kt)

学校可能在一次响应中设置多个 Cookie。共享认证层会拆分 iOS 网络层合并后的 `Set-Cookie`，保留日期中的逗号，并继续按服务域名、路径和有效期筛选。Cookie 仅用于当前业务会话。

## 本科教务其他只读查询

「服务 → 教务系统」的模块菜单提供教务成绩、培养方案、课表、选课、教室排课、学籍和通知。完成一次本人核验后可在各模块间切换，页面按需读取；切换学校账号、会话失效或离开教务会清除会话内的个人结果。

- 成绩按校方学期和显示方式查询。学校提供明细时，课程卡片可打开平时、期中、期末成绩及比例。明细参数由 KMP 保存在当前本人会话，仅接收该会话最近一次成绩查询返回的课程。
- 培养方案分为本人学业完成情况和执行计划。教务课表可按学期和教学周查询。移动课表沿用原入口与缓存。选课结果、预选结果和教学进度分别采用其校方学期选项。
- 教室排课使用校方提供的校区、楼栋、节次模式及节次上限；周次、星期和节次均可设置范围。排课表展示课程占用，空闲教室查询继续使用独立入口。
- 学籍模块提供本人学籍卡片、毕业课程、学业预警和学籍异动。通知展示公告、消息和留言，校方提供分页时可切换页面。选课办理、消息回复等操作从教务官网进入。

`queryAcademic` 接受固定页种类及当前页面提供的筛选项和页码，`queryGradeDetail` 接受当前成绩列表里的课程，教室排课由 `loadClassroomOptions` 和 `queryClassroom` 两步读取。筛选表单、明细及分页端点对照 Android `bdcf3e9`，协议和合成夹具沿用 MIT 版本 `cbb8216`。 [Android 教务模块](https://github.com/dlam12138/UPCPocket/tree/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/jwxt) · [iOS 共享仓库](../shared/src/commonMain/kotlin/com/upcpocket/shared/jwxt/JwxtExamsRepository.kt)

## 石光活动

石光入口暂时从服务目录移除；相关读取实现仍保留，当前不作为普通版功能入口。 [Android 石光读取](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/feature/shiguang/src/main/kotlin/com/upcpocket/app/shiguang/ShiguangHttp.kt) · [UPC-MCP 协议来源与许可](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/docs/third-party/UPC-MCP.md)

## 校园卡流水

> 现有校园卡流水网关已失效；仓库保留 `CardHistoryRepository` 与 `CardHistoryTests` 以维持兼容性，但普通版「服务 → 校园卡」已切换至下方直连余额页。

原流水链路中，`CardHistoryRepository` 使用已保存的学校账号接续校园卡网关并核对学号读取第一页流水。 [Android 校园卡本人流水](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/feature/card/src/main/kotlin/com/upcpocket/app/data/cardhistory/CardHistoryClient.kt)

### 校园卡直连余额与趋势

从「服务 → 校园卡」或首页「校园账户 → 校园卡余额」打开 [CardBalanceView](../iosApp/Sources/CardBalance/CardBalanceView.swift)：

- KMP 公开 `UpcPocket.shared.cardBalance`（[CardBalanceRepository](../shared/src/commonMain/kotlin/com/upcpocket/shared/cardbalance/CardBalanceRepository.kt)），通过 `http://jhzf.upc.edu.cn:20081/wechat/callinterface/getCardInfo.html` `POST`（携带 `Accept: */*`、`X-Requested-With: XMLHttpRequest`、不附带 Cookie）按本人学号直连查询主余额、过渡余额与总余额（整数分）。响应必须严格校验返回学号与当前保存账号一致。
- [CardBalanceStore](../shared/src/commonMain/kotlin/com/upcpocket/shared/cardbalance/CardBalanceStore.kt) 使用单文件原子 v2 格式（`card-balance-state-v2.json`）保存最新快照及最多 500 条真实历史采样（30 分钟内同账号合并去重），落盘仅存 `accountVersion` 与加盐 SHA-256 `ownerDigest`（不持久化明文学号，并自动迁移清理旧版 v1 文件）；iOS 端同时对 `UPCPocketKit` 存储目录及文件启用 `NSURLIsExcludedFromBackupKey` 与 `NSFileProtectionCompleteUntilFirstUserAuthentication`，清除失败时保留清除标记并在下次清理成功前阻止读取旧缓存。
- [SchoolAccountModel](../iosApp/Sources/SchoolAccountModel.swift) 通过 `onAccountCleanup` 在更换、删除或清理损坏账号提交钥匙串前清除 `cardBalance` 缓存，清理失败返回 `.cleanup` 并中止钥匙串变更。首页「校园账户」展示已同步余额与「校园卡官网」官方流水入口，余额页提供主/过渡余额比例条和基于 `Charts` 框架的 7 天 / 30 天 / 90 天 / 全部真实快照曲线。

教务 HTML 读取、石光活动解析与校园卡流水沿用固定版 Android 的约定，并保留其 MIT 声明。随包的 MIT 许可正文与该版 Android 和 UPC-MCP 的 MIT 许可相同。 [随包许可](../iosApp/Sources/AndroidBannerLicense.txt) · [固定版 Android 许可](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/LICENSE)

## 宿舍电量

- **唐岛湾校区**：[PowerRepository](../shared/src/commonMain/kotlin/com/upcpocket/shared/power/PowerRepository.kt) 的 `fetchBuildings()` 与 `queryTangdaowan(building:room:)` 经 `http://dfcz.upc.edu.cn/ShiYou/Default.aspx` Web Forms 拉取楼栋列表并提交精确房间查询；存在多条模糊候选时返回 `ElectricityCandidate` 列表供用户点选，绝不把错房读数写入本机。精确匹配结果以 `source = "query"`（`isManual = false`）保存在 `Library/Application Support/UPCPocketKit`；同时保留原有手工记录保存、充值金额/单价估算和官方网页/微信分享工具栏。
- **古镇口校区（西区本科生）**：`PowerRepository.guzhenkouUrl(studentId:)` 在本机按 [StudentIdFormat](../shared/src/commonMain/kotlin/com/upcpocket/shared/network/StudentIdFormat.kt) 校验学号并构造 `http://shny.upc.edu.cn/ydd/sydxPay/payMobile?openId=...`；[PowerView](../iosApp/Sources/PowerView.swift) 明确提示 HTTP 明文传输风险、不持久化该临时输入并在离页时清空，随后调用系统 Safari 打开。 [SwiftUI 电量页](../iosApp/Sources/PowerView.swift) · [KMP 电量协议](../shared/src/commonMain/kotlin/com/upcpocket/shared/power/ElectricityProtocol.kt)

XcodeGen 从 `project.yml` 生成 `Info.plist`。ATS 的 `NSExceptionDomains` 例外严格限定为 `dfcz.upc.edu.cn` 与 `jhzf.upc.edu.cn`，不包含古镇口域名或通配例外；CI 检查 Release IPA 中实际生成的 `NSExceptionDomains`。 [App 工程配置](../iosApp/project.yml) · [Apple ATS 域名例外](https://developer.apple.com/documentation/bundleresources/information-property-list/nsapptransportsecurity/nsexceptiondomains)

## 校园地图

XcodeGen 将 `CampusMapResources/` 加入 App bundle。SwiftUI 加载其中的 `campus_map.json`，绘制底图、步骑路线、实时定位蓝点与罗盘朝向，并在用户发起预览/定位/导航时请求严格限定前台的 `WhenInUse` 系统位置与罗盘更新（退后台或离开页面立即停止更新，绝不声明后台定位权限）。从首页/课表的课程详情点按「在校园地图查看」或从通讯录点击已核实的 `mapTarget` 可携带目标直接进入地图；导航中支持楼内出口衔接、3 次 / 4 秒迟滞偏航重算与双次确认到达。地点解析、检索和路线规划均在 KMP 本机完成，地点检索键及距离计算使用 Core。 [SwiftUI 地图与导航](../iosApp/Sources/CampusMap/) · [KMP 地图](../shared/src/commonMain/kotlin/com/upcpocket/shared/campusmap/CampusMap.kt) · [定位用途配置](../iosApp/project.yml)

| 方法 | 行为 |
| --- | --- |
| `CampusMap.companion.parse(raw:)` | 校验两校区的地图资源。无效 JSON 或无效路网返回 `PROTOCOL`。 |
| `map.search(campus:query:)` | 校区为 `tdw` 或 `gzk`。按名称、别名、类别和片区排序检索非入口地点，空关键词返回空列表。 |
| `map.resolvePlace(campus:placeId:)` | 按校区和地点 ID 精确解析可导航的非入口地点（供通讯录 `DirectoryOffice.mapTarget` 跳转使用）。 |
| `map.resolveTimetablePlace(raw:)` | 兼容全角数字/括号与尾部备注，在两校区间解析课表地点缩写或楼栋+房号并返回唯一匹配，校区/地点冲突则返回 `nil`。 |
| `map.routePlaces(campus:startPlaceId:startPoint:endPlaceId:bike:)` | 起点传地点 ID 或 `MapPoint(lon:lat:)`，二选一。终点传地点 ID。坐标使用经纬度，路线优先采用可接路的已核对入口。 |
| `map.routePlacesWithPreference(...preferredEntranceId:)` | 在 `routePlaces` 基础上支持偏航重算优先沿用原终点入口，以及唐岛湾楼内出发自动匹配就近楼门（标记 `startFromEntrance`）。 |
| `map.route(campus:start:end:bike:)` | 起点与终点均传经纬度，返回有向路网中的步行或骑行路线。 |

`MapRoute` 提供路径坐标、距离（米）、预计耗时（秒）、可用终点入口名称与 ID（`destinationEntranceId`）以及是否从楼内出口衔接（`startFromEntrance`）。骑行路线可沿已有步道走到可骑路段，`bikeFromIndex` 标记上车位置，`walkFromIndex` 标记下车转步行的位置。索引从零开始，`-1` 表示该段不存在。路由参数无效返回 `INVALID_INPUT`，地点缺少接路或路网不连通返回 `CACHE_MISSING`，骑行失败时界面提供步行选项。

地图数据以 ODbL 1.0 分发。随包数据、来源记录和完整许可在同一目录，地图页显示 OpenStreetMap 署名。唐岛湾楼门实际开放情况、偏航/转向实地体感与古镇口西区路网覆盖仍按现场情况判断。 [地图数据与许可](../iosApp/Sources/CampusMapResources/) · [OpenStreetMap 许可](https://www.openstreetmap.org/copyright)

## 本机日程与专注

- `LocalPlanner` 默认以原子 JSON 写入 `Library/Application Support/UPCPocketPlanner/local-planner-v1.json`（开启 `CompleteUntilFirstUserAuthentication` 与 `isExcludedFromBackup`，并在升级后首次读取时从旧版 `UserDefaults` `localPlanner.v1` 迁移并移除旧键）。已有 `scheduledAt` 仍表示一个本机排期时间点，可选的 `scheduledEndAt` 表示结束。旧数据直接读取，原事项 ID、完成状态、待办截止、排序、提醒和专注记录随快照保留。时段按上海时间录入和显示，结束必须晚于开始。 [本机模型](../iosApp/Sources/PlannerModel.swift)
- 首页当天安排和周日期标记、课表个人日程和日程待办按所选上海日期读取。时段和日窗口均用半开区间，开始早于日窗口结束且结束晚于日窗口开始时显示，结束于 00:00 的时段在其结束日不显示。跨日列表显示两端日期和时间，首页将延续到当天的日程排在当天开始处。待办截止排序和一次性提醒独立使用各自字段。 [日程编辑与列表](../iosApp/Sources/PlannerAgenda.swift)
- 番茄钟持久化截止时间或暂停余量，恢复前台时以原截止时间归档专注记录。开始和继续可请求系统通知权限，运行中延长或切换阶段会更新一次性请求。暂停、结束、取消和完成只清理 `upcpocket.focus.phase-complete` 的待触发请求；重新启动时可恢复仍有效的请求。系统拒绝授权、通知队列已满或调度失败时，计时和记录照常。番茄钟与待办共用通知系统配额，已有待办请求会保留。 [番茄钟通知](../iosApp/Sources/FocusNotifications.swift) · [待办提醒](../iosApp/Sources/TaskReminders.swift) · [Apple 本地通知](https://developer.apple.com/documentation/UserNotifications/scheduling-a-notification-locally-from-your-app)

## 持久化与验收

iOS 将课表索引和成功周以版本化 JSON 原子写入应用的 `Library/Caches/UPCPocketKit`。缓存可能由系统清理。Cookie 只存在进程内。用户可以在校方页面输入密码，或将学校账号保存在本机钥匙串，由课表同步按需使用。结束进程后可离线读取已缓存课表。原版课表接口缺少用户标识，每次新会话成功时用新索引替换旧快照。JVM 默认使用内存缓存，磁盘缓存测试复用 iOS 使用的共享文件实现。 [Apple 文件目录约定](https://developer.apple.com/documentation/foundation/using-the-file-system-effectively)

SwiftUI 使用本机持久化保存置顶服务、外观、首页偏好、视图偏好、导入课表、个人日程和专注记录：导入课表存放在 `Library/Application Support/ImportedTimetableV3/`，个人日程/待办与专注快照明文存储在 `Library/Application Support/UPCPocketPlanner/local-planner-v1.json`，两者均启用 `CompleteUntilFirstUserAuthentication` 与 `isExcludedFromBackup`；`AppearanceModel` 通过 SwiftUI 环境传播显示模式、材质、配色及自定义背景（`CustomBackgroundStore` 使用系统 `PhotosPicker` 选取图片并在 `Library/Application Support/UPCPocketAppearance/` 下采样保存 JPEG，自动排除备份并从全局背景提取推荐主题色，不新增相册权限）。`HomePreferencesModel` 保存头图开关、节日诗词/自定义座右铭、纪念日与模块显隐顺序。`DiagnosticSettingsModel` 默认关闭；启用后仅记录固定枚举状态码至 `Library/Application Support/UPCPocketDiagnostics/events.jsonl`（24 小时 / 1 MiB 滚动清理，排除备份），换号/删号或停用时立即清空并在清理未完成前阻止导出。课程、日程和专注均使用上海校园日期。退出课表账号只清理课表会话与课程缓存。 [导入课表存储](../iosApp/Sources/ImportedTimetableStore.swift) · [外观设置](../iosApp/Sources/AppearanceModel.swift) · [首页偏好](../iosApp/Sources/HomePreferences.swift) · [诊断模型](../iosApp/Sources/Diagnostics/DiagnosticSettingsModel.swift) · [本机日程与专注](../iosApp/Sources/PlannerModel.swift)

## 桌面与锁屏小组件

桌面与锁屏小组件通过嵌入式 WidgetKit 扩展 `UPCPocketWidgets`（`com.upcpocket.ios.widgets`，支持 iPhone/iPad `1,2` 与 iOS 17.0 下限）与主应用共享只读快照。[WidgetShared](../iosApp/WidgetShared/) 与 [Widgets](../iosApp/Widgets/) 以 `APPLICATION_EXTENSION_API_ONLY=YES` 编译，不链接 `UPCPocketKit`。主应用内的 [TimetableWidgetBridge](../iosApp/Sources/TimetableWidgetBridge.swift) 与 [CompanionWidgetBridges](../iosApp/Sources/CompanionWidgetBridges.swift) 在启动（等待各缓存/存储就绪后）、场景前后台切换及对应数据变化时，经 [WidgetSnapshotFileStore](../iosApp/WidgetShared/WidgetSnapshotStore.swift) 将只读快照原子写入 App Group 容器的 `Library/Application Support/UPCPocketWidget/` 目录（包括 `timetable-widget-v1.json`、`card-balance-widget-v1.json`、`power-widget-v1.json` 与 `todo-widget-v1.json`，优先读取 `UPCPocketAppGroupIdentifier`，其次推导 `group.<hostBundleId>`，并在无 App Group 侧载场景安全降级不写盘）。自动写入仅在内容变更时请求 `WidgetCenter` 刷新。点按组件通过 `upcpocket://timetable?day=YYYY-MM-DD`、`upcpocket://card`、`upcpocket://power`、`upcpocket://todo`（含 `?action=create` / `?id=<UUID>`）或 `upcpocket://account` 拉起主应用对应页面；换号或删号时 `AccountCleanupCoordinator` 会立即清理校园课表与校园卡余额组件快照（校园卡组件快照不保存学号）。

「设置 → 桌面与锁屏小组件」列出今日课表、今明课表、本周课表、校园卡余额、唐岛湾电量及待办清单的桌面和锁屏尺寸。组件扩展与设置页共用尺寸清单。状态页读取四份磁盘快照，显示上海时间写入时间、数据可用状态及 App Group 不可用、无文件或读取失败。「立即同步」使用当前本机数据强制重写可用快照，遵循现有缓存恢复、账号切换和清理约束。写入后请求 WidgetKit 刷新，显示时机由系统决定。 [尺寸清单](../iosApp/WidgetShared/PocketWidget.swift) · [设置与诊断](../iosApp/Sources/WidgetSettingsView.swift) · [Apple 组件刷新说明](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/)

课表组件快照 v2 只提供课程名称、地点、日期和时间等展示字段。主应用启动或同步组件时重建旧快照，换号清理以 App Group 中实际保存的课表来源为准。课表、余额、电量和待办组件内容标记为隐私敏感，WidgetKit 按系统的锁定访问设置遮盖内容。 [Android 组件数据边界](https://github.com/dlam12138/UPCPocket/blob/7106abb3614d5208e6f3f3e44cb6edb1d7c83781/docs/PRIVACY.md#小组件与刷新) · [Apple WidgetKit 隐私遮盖](https://developer.apple.com/documentation/widgetkit/creating-a-widget-extension#Hide-sensitive-content)

## CI 与真机验收

Ubuntu 和 Windows CI 运行 common metadata 编译和 JVM 测试。macOS CI 构建框架，检查架构切片和 iOS 15.0 的 Swift 导入，生成 App 工程并在 iPad 模拟器上运行 Swift 单元测试。真机由 CI 生成无签名 Release IPA，并同时校验主应用 `UPCPocket.app` 与嵌入式组件扩展 `UPCPocket.app/PlugIns/UPCPocketWidgets.appex` 的 `arm64` 切片、`Info.plist` 约束（包括 `NSExtensionPointIdentifier`、ATS 例外域名和 `upcpocket` URL Scheme）及无签名状态。用本人账号签名安装后，在校园网络中核验登录、验证码、Cookie 交接、单周同步及退出。 [iPad 试跑](../iosApp/README.md#windows-侧载到-ipad)
