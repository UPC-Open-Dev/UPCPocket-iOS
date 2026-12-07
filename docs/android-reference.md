# Android 原版调查

2026-12-03 对照了 [Android `main@6001b5b`](https://github.com/dlam12138/UPCPocket/tree/6001b5bd4834d70c4fae4611298e0f7656f48ed4) 和 [iOS `main@b295dc9`](https://github.com/UPC-Open-Dev/UPCPocket-iOS/tree/b295dc9cd2e45fe410b538e5134b117159ed5ff4)。Android 主线含 2.1.2 开发项。iOS 状态以普通构建为准，表中注明了模拟器试点。

2026-12-04 按 Android 主线复核首页周日期、课表显示范围、培养方案资源和专注操作。 [Android 对照提交](https://github.com/dlam12138/UPCPocket/tree/c6d3d350c2bfdcdd03101ef9270dd65948b0215c)

2026-12-07 按 Android `main@bdcf3e9` 复核跨日日程、番茄钟通知、小组件设置与关于页。iOS 使用原有 SwiftUI 和系统接口实现交互，QQ 群号来自 Android 公开关于页。 [Android 许可](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/LICENSE) · [社区入口原文](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/app/src/main/java/com/upcpocket/app/ui/about/CommunitySupportSection.kt)

课表与空闲教室协议以 Android `d17cfdf8d2c928619925f74af273cd45850a30a0` 为首轮调查基准。导航、视觉与第二批模块复核了 `93c4bb709599a5e97e7b0434f4148e1a4a343df9` 的实现。 [接口契约](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/API.md) · [架构](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/ARCHITECTURE.md) · [协议来源与许可](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/third-party/UPC-MCP.md)

宿舍电量、校园地图与外观复核了 Android `ac232ff3d7308f30d180b3cc60e80db6108bad4d`。Salvation7 的 iOS 版用于核对功能覆盖，其仓库未声明可复用源码的许可证。 [Android 许可](https://github.com/dlam12138/UPCPocket/blob/ac232ff3d7308f30d180b3cc60e80db6108bad4d/LICENSE) · [iOS 功能对照](https://github.com/Salvation7/UPCPocket-iOS/blob/main/ANDROID_PARITY.md)

详见原版的业务链路、持久化和隐私说明。 [业务会话](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/adr/002-account-generation-and-business-sessions.md) · [数据所有权](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/adr/003-data-ownership-and-schema-compatibility.md) · [隐私说明](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/PRIVACY.md) · [官方入口](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/docs/upc/%E5%AE%98%E6%96%B9%E5%85%A5%E5%8F%A3.md)

## 模块与数据所有权

| Android 功能 | iOS 现状与待接入事项 | 可复用的接口、实现或数据 |
| --- | --- | --- |
| 学校账号与业务会话 | 设置首项和课表账号按钮打开同一账号页。钥匙串保存学校账号，改密时可沿用原账号。课表主动刷新使用已保存的账号，校方交互在临时 WebKit 中完成。KMP 管理本次课表会话与离线快照。 | 设置首项、账号表单和首次课表引导参考 Android 2.2.0。新增个人业务接入各自授权，按业务响应核验数据归属。 [Android 设置](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/app/src/main/java/com/upcpocket/app/ui/settings/SettingsScreen.kt#L89-L105) · [iOS 学校账号](ios-integration.md#学校账号) |
| 移动课表 | 已支持学期索引、选周同步、周网格和日列表。首页按上海时间选本周日期，查看已缓存或导入的课程与本机日程。课表页可保存「全部 / 仅看课程」偏好。 | 直接用 `UpcPocket.shared.timetable` 的 `cachedIndex()`、`cachedWeek()`、`cachedWeekForDate()` 和 `syncWeek()`。选日与显示切换均在本机完成。 [KMP 契约](ios-integration.md#仓库与状态) · [Android 课表实现](https://github.com/dlam12138/UPCPocket/blob/c6d3d350c2bfdcdd03101ef9270dd65948b0215c/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableScreen.kt) |
| 空闲教室 | 已对齐 Android 原版交互与视觉呈现：支持进入自动查询、校区芯片与中文上海日期切换（含前/后一天微调）、上午/下午/晚上快捷时段芯片（含部分选中标记）、「详细筛选」浮层（教学楼 radio 选择器、古镇口卓越 A/B 分区、1–13 自选节次）、结果环形空闲率仪表与分段比例条、「仅看空闲」开关、同时展示空闲（绿）/占用（灰）教室卡片及点击查看教室详情弹窗。 | 直接用 `UpcPocket.shared.classrooms.query()` 获取全部房间 `rooms` 与 `available` 交集标记。 [iOS 教室展示](../iosApp/Sources/ClassroomPresentation.swift) · [KMP 仓库](../shared/src/commonMain/kotlin/com/upcpocket/shared/classroom/FreeClassrooms.kt) |
| 成绩与学分 | 「教务同步」优先使用已保存学校账号，原生读取各学期成绩、GPA/均分与分段统计；已保存账号通过 `CryptoKit.AES.GCM` + 钥匙串密钥持久化与 `accountVersion` 绑定的加密离线快照，支持部分学期故障保留与换/删号强清理；「培养方案学分进度」卡片直接联动公开方案估算个人学分进度。 | 沿用 Android 移动成绩的独立授权、回跳、查询、解析、统计及 `GradesFiles` 加密快照与清理规则。 [iOS 成绩接入](ios-integration.md#成绩与学分) · [Android 成绩认证](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcGradesAuthenticator.kt) |
| 本科教务 | 从「教务系统」用已保存账号查询考试、成绩明细、培养方案、教务课表、选课进度、教室排课、学籍和教务通知。办理操作由学校官网提供。 | 沿用 `JwxtService` 的只读查询、表格解析、独立 SSO 及本人学号核验。 [iOS 考试安排](ios-integration.md#本科教务考试安排) · [iOS 其他教务查询](ios-integration.md#本科教务其他只读查询) · [Android 教务契约](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/API.md#业务能力与系统消费者) |
| 校园卡 | 已接入本人直连余额快照、主余额/过渡余额比例条与基于真实快照的 30 分钟去重趋势曲线（7 天/30 天/90 天/全部），换号/删号前强清理。首页展示缓存余额与校园卡官网入口。失效流水网关保留兼容代码不作 UI 入口。 | 使用 `UpcPocket.shared.cardBalance` 对接 `jhzf.upc.edu.cn:20081`，按 Android `DirectCardBalance` 校验本人学号、去重与清理。 [iOS 校园卡余额](ios-integration.md#校园卡直连余额与趋势) · [Android 直连余额](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/card/src/main/kotlin/com/upcpocket/app/data/card/DirectCardBalance.kt) |
| 宿舍电量 | 唐岛湾已接入 Web Forms 实时楼栋搜索选择、电量查询与模糊候选防错保存，并保留手工记录、充值估算及官网分享；古镇口西区本科生支持校验学号后显式明文提示并通过系统 Safari 打开。 | 使用 `PowerRepository.fetchBuildings()`、`queryTangdaowan()` 与 `guzhenkouUrl()`。ATS 例外仅限 `dfcz.upc.edu.cn` 与 `jhzf.upc.edu.cn`。 [iOS 电量契约](ios-integration.md#宿舍电量) · [Android 电量服务](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/power/src/main/kotlin/com/upcpocket/app/data/power/TangdaowanElectricityClient.kt) |
| 图书馆座位 | 普通版三个馆区均已接入应用内原生体验：唐岛湾使用 libseat，古镇口东区（`seat`）与求是馆（`seatengine`）使用超星已保存账号 CAS SSO 与非持久 WebKit 回退，支持 `Canvas` 旋转缩放座位图、列表/按时段找座、已占时段及预检 MD5 预约，均保留官方页。 | KMP `ChaoxingLoginRepository` 处理超星 CAS SSO 与学号前置验证，SwiftUI 处理业务查询与界面。 [iOS 超星契约](ios-integration.md#古镇口东区与求是馆超星座位) · [Android 超星认证](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcChaoxingAuthenticator.kt) |
| 石光 | 普通版服务入口暂时移除，相关代码保留。 | 沿用 Android 只读数据协议、解析和独立授权。 [iOS 石光活动](ios-integration.md#石光活动) · [Android 石光服务](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/feature/shiguang/src/main/kotlin/com/upcpocket/app/shiguang/ShiguangService.kt) |
| e站通 | 原生 3-Tab 一体化界面（「办事指南」「待处理」「在办」）：匿名读取公开目录与指南，切换个人标签时自动触发已保存账号授权或非持久网页登录，顶部统一状态栏、刷新与「学校账号」快捷入口，离页及换号自动清理会话。 | 复用校方匿名协议及原版个人办件的授权与 `ServicePortalScreen` 交互约定。 [iOS 接入契约](ios-integration.md#e站通-3-tab-一体化与个人办件) · [Android e站通认证](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcServicePortalAuthenticator.kt) |
| 通讯录与教师名录 | 办公通讯录已同步至 Android `main@bdcf3e9` 全部 111 条记录（兼容 `all` 两校区通用、`400` 热线及无电话含职责/地址窗口）与 72 处已核实地图目标点位，支持一键跳转校园地图定位；教师名录保持 1860 位教师离线检索。 | 直接用 KMP 的 `CampusDirectory.search()`、`DirectoryOffice.mapTarget`、`FacultyDirectory.search()` 及随包资源。 [SwiftUI 通讯录](../iosApp/Sources/DirectoryView.swift) · [教师名录资源](android-migration-progress.md#数据来源) |
| 校园地图 | 已支持两校区离线检索、步骑路线预览、前台持续定位与罗盘朝向、转向/下车引导、偏航自动重算、楼内出发衔接、到达确认，以及从课表详情与通讯录办公地点一键跳转地图。 | 直接复用 KMP `CampusMap.resolveTimetablePlace()`、`resolvePlace()`、`routePlacesWithPreference()` 与 SwiftUI 实时定位引导模块，严格限定前台 `WhenInUse` 定位。 [KMP 地图](ios-integration.md#校园地图) · [SwiftUI 地图与导航](../iosApp/Sources/CampusMap/) |
| 卓越楼平面图 | 已接入古镇口 A、B 栋的十个离线图层和房号搜索。 | 继续用 Swift 的 `FloorPlanCatalog` 和随包矢量资源。 [资源与试装步骤](android-migration-progress.md#试装核对) |
| 公开培养方案 | 已同步至 Android `main@bdcf3e9` 89 份 JSON（含 17 份 2024/2025 学院归属变更与 247 个方案）；支持专业目标设定（含专业方向）、结合本机加密成绩快照估算各分类学分进度及展示「未归类 / 待核对」课程，同时持续提示非官方毕业审核免责声明。 | 沿用 Android 随包 JSON 与 `CurriculumCreditProgress` 算法。 [公开方案数据与覆盖](android-migration-progress.md#公开培养方案) · [本机学分算法](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/curriculum/src/main/kotlin/com/upcpocket/app/curriculum/CurriculumCreditProgress.kt) |
| 待办、个人日程和专注 | 本机日程兼容原有时间点，并支持按上海日期显示跨日时段。跨日时段采用半开区间，零点整结束的日程不进入次日。待办保留截止时间、重要度、三种排序和一次性提醒。番茄钟保留标签、补录和统计，支持后台到点本地通知。 | 延续 `LocalPlanner` 的本机数据，以 SwiftUI 和 UserNotifications 接入。 [iOS 日程与专注](ios-integration.md#本机日程与专注) · [Android 个人日程](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/todo/src/main/kotlin/com/upcpocket/app/todo/PersonalSchedule.kt) · [Android 番茄钟通知](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/feature/focus/src/main/kotlin/com/upcpocket/app/focus/PomodoroNotifications.kt) |
| 首页、外观和桌面组件 | 已有按日查看本周安排、校园账户汇总与数值遮罩、服务置顶、校区/时段头图、节日诗词与自定义座右铭、纪念日正倒计时、模块显隐与顺序、自定义全局与校园卡背景、脱敏本机诊断与关于页。六组 WidgetKit 小组件支持 `upcpocket://` 深链。设置页提供支持尺寸、系统添加方式、App Group 快照诊断和立即同步。 | 布局、首页与外观使用本机偏好与私有目录。扩展读取只读快照，换/删号即时清理校园课表与校园卡余额组件。无 App Group 授权时显示缺省引导。 [Android 组件设置](https://github.com/dlam12138/UPCPocket/blob/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866/app/src/main/java/com/upcpocket/app/ui/settings/WidgetSettingsScreen.kt) · [iOS 个性化与诊断](ios-integration.md#持久化与验收) · [iOS 小组件](ios-integration.md#桌面与锁屏小组件) |

各业务可以沿用已有校方请求与返回约定。iOS 在 `shared/` 中适配请求、解析和会话，在 SwiftUI 中接入页面及系统交互。个人业务各自确认授权、身份归属和退出后的清理。 [iOS 目录分工](../README.md#目录分工) · [Android 业务契约](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/API.md)

## 已接入的离线功能

iOS 支持 V3 学期课表的文件与粘贴导入、一次性待办提醒和 2024–2026 级公开培养方案。V3 是原静态 Web/PWA 的离线文件约定，Android 当前主线已移除该静态站点。导入无需新增远程课表接口。 [V3 文件约定](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/docs/adr/009-web-semester-timetable-import.md) · [移除 PWA 的提交](https://github.com/dlam12138/UPCPocket/commit/be14c6561e10d6bc4bca003cfd94cee8d4cb6a1e)

## 独立账号后端

Android 仓库的 `backend/` 有账号绑定、凭据更新、设备列表、撤销和退出的 OpenAPI 与控制器。CAS 验证器目前仍为占位，固定返回 `UpstreamUnavailable`。Android APK 的校园业务仍由客户端直连校方或交给官方页面。iOS 接入成绩、教务与校园卡时可复用 Android 客户端的业务协议。 [后端 OpenAPI](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/backend/openapi.yaml) · [CAS 实现](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/backend/src/main/kotlin/com/upcpocket/backend/cas/ConfiguredUpcCasVerifier.kt) · [Android 应用装配](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/app/src/main/java/com/upcpocket/app/core/AppGraph.kt)

本轮核对固定提交的源码、资源、契约和 PR 状态。校园服务的当前联通、本人授权、预约或支付结果，以及地图现场通行待实测。

## 导航与界面

- 首页、课表、服务、专注沿用 Android 的一级组织，iPhone 和 iPad 通过可拖拽的透明液态玻璃悬浮底栏切换（支持轻点或按住拖动放大镜头滑选一级入口，且页面滚动内容可透过胶囊底栏）。首页使用校区日夜头图、周日期条、校园账户卡片和常用服务。从选定的课表来源读取本周各日课程，与本机当天日程按时间排列。 [Android 导航](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/nav/AppNav.kt) · [iOS 悬浮底栏](../iosApp/Sources/CampusTabBar.swift) · [iOS 首页](../iosApp/Sources/HomeView.swift)
- 周网格以校方周日期和节次排列。相同课程名经过稳定哈希获得同一色调；有重叠的课程合为可点开的一组，保留每门课程详情。 [Android 配色](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableCourseColors.kt) · [iOS 网格](../iosApp/Sources/TimetableGrid.swift)
- 服务目录统一处理分类、搜索和置顶。常用校方与学习平台地址参考 Android 目录，网页使用系统提供的内置浏览界面。 [官方网页](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/official/OfficialWebLinks.kt) · [学习平台](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/learning/LearningPlatforms.kt)
- 外观设置支持跟随系统、浅色和深色，以及「液态玻璃」与「质感」两套表面与按钮体系（含背景氛围渐变、高光描边、通透玻璃圆形/胶囊按键与实色高对比模式）。SwiftUI 通过环境将设置传给各页面，开启系统减弱透明度时采用实色背景。 [Android 设计系统](https://github.com/dlam12138/UPCPocket/tree/ac232ff3d7308f30d180b3cc60e80db6108bad4d/core/designsystem) · [iOS 样式系统](../iosApp/Sources/PocketStyle.swift)

## 离线地图数据

两校区地点、道路、建筑轮廓和入口来自原版 `campus_map.json`。该资源内记录 OpenStreetMap 请求范围与唐岛湾补充点位来源。App 和仓库同包分发数据及 ODbL 1.0 许可，地图页显示 © OpenStreetMap contributors。入口开放情况和实际通行待现场核实。 [原版数据](https://github.com/dlam12138/UPCPocket/blob/ac232ff3d7308f30d180b3cc60e80db6108bad4d/feature/campusmap/src/main/assets/campus_map.json) · [导航设计](https://github.com/dlam12138/UPCPocket/blob/ac232ff3d7308f30d180b3cc60e80db6108bad4d/docs/adr/007-offline-campus-navigation.md) · [OpenStreetMap 许可](https://www.openstreetmap.org/copyright)

## 校方协议

| 操作 | 学校接口 | 主要输入与返回 |
| --- | --- | --- |
| 课表登录 | `cas.upc.edu.cn/cas/login` → `app.upc.edu.cn/a_upc/api/cas/login` → `/site/weekschedule/index` | `service` 绑定课表回调。仅在确认普通密码表单时尝试一次已保存账号。需要交互时由本人在校方页面完成。KMP 仅采纳业务域 Cookie，以学期索引读取确认会话可用。 |
| 学期索引 | `GET /timetable/wap/default/get-index` | `d.termInfo` 提供学年标识、学期、开学日和周数，`d.params` 提供学校报告的学期与周次。 |
| 指定周课表 | `POST /timetable/wap/default/get-datatmp` | 表单字段 `year`、`term`、`week`、`type=2`。返回 `d.weekdays` 和 `d.classes`，分别决定日期和课程项目。课程节次取自 `lessArr`，非连续节次拆开展示。 |
| 空闲教室 | `POST /freeclass/wap/default/search-all` | 表单字段 `xq`、`date`、`lh`，每一节提交一个 `jc[]`。返回 `d.listLh`、`d.all`、`d.js`。 |

业务请求走学校 HTTPS。课表遇到校方登录跳转、登录表单或业务码 `10013` 时请求重新授权。学校课表索引没有可核对的学号，新会话成功时会替换上一次的缓存，避免把上一会话的课程归给本次登录。失败的按周查询保留旧快照，完整七天均无课程才表示该周已同步且无课。 [课表认证源码](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/core/upc-auth/src/main/kotlin/com/upcpocket/app/upcauth/UpcTimetableAuthenticator.kt) · [课表解析源码](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableProtocol.kt) · [空闲教室源码](https://github.com/dlam12138/UPCPocket/blob/d17cfdf8d2c928619925f74af273cd45850a30a0/feature/classroom/src/main/kotlin/com/upcpocket/app/data/classroom/FreeClassroomRepository.kt)

唐岛湾电量直查通过 KMP 对接旧校方站点 `dfcz.upc.edu.cn` Web Forms（获取楼栋与房间读数，仅精确匹配写入本机）；古镇口西区使用 `shny.upc.edu.cn` 学号拼接入口并在系统 Safari 打开（不触发 App 内 TLS 降级）。App 的 ATS 例外严格限定为 `dfcz.upc.edu.cn` 与 `jhzf.upc.edu.cn`。 [iOS 电量契约](ios-integration.md#宿舍电量) · [iOS 校园卡余额](ios-integration.md#校园卡直连余额与趋势)
