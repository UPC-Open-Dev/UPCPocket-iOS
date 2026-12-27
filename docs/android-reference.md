# Android 原版调查

2026-12-08，公开 iOS 仓库已按安全要求抽离校内网络接口、CAS 认证、校园地图和古镇口教学楼平面图（原卓越楼平面图）数据。本文记录仍可公开复用的资源与交互，并标记受影响功能。 [iOS 接入契约](ios-integration.md) · [公开版声明](../README.md)

当前对齐基线参考 Android `dlam12138/UPCPocket@e0a5203`（2.2.4-preview.7–12）及私有侧 `UPC-Open-Dev/UPCPocket-Android-Private@4403721`；已纳入免登录**失物招领**（`lost-found`，ADR 012）、**统一校园评价账号与食堂评价**（`community-auth` / `dining`，ADR 013/015）、**课程评价 v1.1**（`course-eval`，ADR 015）、作业与自定义日程联动、系统衬线字体开关，以及完整版的超星预约验证保护与教务读路由恢复。按约定**排除** Go 后端（`services/*`）、APK PQC 更新验签（`MlDsa65Verifier`）、小石子（`campus-assistant`）与 `kubai-icons` SVG（iOS 保持原生 SF Symbols）。早期移植以 Android `6001b5b`、`c6d3d35` 和 `bdcf3e9` 等固定版本为对照。目录表、培养方案、部分图像和交互在这些版本中核对。KMP 使用 UPCPocketCore 0.4.1 的离线课表规则和目录搜索。 [Android 对照版本](https://github.com/dlam12138/UPCPocket/tree/bdcf3e98104c93fa21cae6e55f24c1aacd4a6866) · [Core 版本和许可](ios-integration.md#链接与最低系统版本)

## 模块与数据所有权

| 功能 | 公开 iOS 版 |
| --- | --- |
| 学校账号 | 设备钥匙串储存，换号、改密或删号清理账号关联缓存。校内 CAS 登录实现已抽离。 |
| 课表 | 可离线打开已有缓存或由用户导入 V3 学期课表，支持本机自建课程、冲突分组与桌面课表组件同步。学期选周、周网格和日列表保留。 |
| 成绩与学分 | 读取与当前账号绑定的已有 AES-GCM 加密成绩快照，可结合公开培养方案估算学分进度。 |
| 办公通讯录与教师名录 | 124 个公开办公窗口、202 个电话条目及 1,860 位教师资料可离线查找。支持筛选东营科教园区。 |
| 公开培养方案 | 2023–2026 级共 317 个专业条目（2025 级新增电子信息材料，同步自 Android `80b41dc`）。培养方案与成绩页可直达已选专业和方向，并清除同一个本机目标。 |
| 校历 | 服务与首页「教学周」可打开 2026–2027 学年离线月历，查看五个学年阶段、关键节点及作息节次。 |
| 宿舍电量与校园卡 | 唐岛湾手工记录、充值估算及已有电量和余额快照留在本机，在线查询入口显示闭源说明。 |
| 失物招领 | 公开版与完整版共享免登录实现，直连独立服务 `https://lostfound.upcpocket.cn`（不发学校账号/Cookie），支持 0–3 张去 EXIF/GPS 压缩图片、PoW 防刷、举报与本机 `my-posts-v1.json` 凭证（7 天自动过期）。 |
| 食堂评价与统一评价账号 | 公开版与完整版共享实现，直连 `https://dining.upcpocket.cn`（独立 Keychain 账号与学校 CAS 完全隔离），支持竹山餐厅 2F/3F 垂直平面图、列表图览、跨楼层搜索、收藏同步、带图食评及底栏 4/5 Tab 开关（默认开启）。 |
| 课程评价 v1.1 | 公开版与完整版共享实现，直连 `https://eval.upcpocket.cn`（共用统一校园评价账号），支持六维 4.0–5.0 评分（`X-Rating-Version: 2`）、六维雷达图、多学期课程折叠、考核方式统计、资料纠错工单及培养方案/通讯录/课表直达。 |
| 作业、待办、日程与专注 | 支持本机跨日日程、待办排序、一次性系统提醒和学习作业管理（「+」菜单统一入口并联动首页/课表时间线）；自定义日程面板自动解析当前学期；番茄钟保留暂停、补录、统计及记录删除撤销。 |
| 首次引导与使用说明书 | 首次安装支持三步轻引导（常用校区与外观材质实时生效），升级后弹出本版更新亮点，「关于」内置离线可搜索使用说明书。 |
| 首页、外观及组件 | 外观默认采用零体积增量的系统衬线字体（可切换为系统无衬线）；保留本机偏好、隐私遮罩、桌面及锁屏快照深链，以及默认关闭的本机脱敏诊断。 |

离线校历、办公通讯录、培养方案和首页诗词对照 Android 2.2.2 的固定提交 `7b8fe97`（AGPL-3.0），已有 MIT 许可文本继续随包保留。通讯录保留三条唐岛湾和古镇口的通用记录。培养方案的 118 份 JSON 与该版本逐字节一致，2023 级来源记录保留官网 754 页版的页码、选修学分差异和核对说明。 [Android 校历数据](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/feature/campus-assistant/src/main/assets/academic-calendar-2026-2027.json) · [Android 通讯录数据](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/feature/directory/src/main/assets/campus_directory.json) · [培养方案来源和许可](../iosApp/Sources/CurriculumResources/PROVENANCE.txt)

本次核对的官网 754 页版与随包索引的 SHA-256 一致。电子信息工程的选修要求为 30 学分，软件工程为 32.5 学分，化工安全工程的专业培养计划要求为 171.5 学分。 [电子信息工程 PDF 第 488 页](https://geori.upc.edu.cn/_upload/article/files/a8/88/d8e146c74a7b9439163b389101bc/3503096a-78b6-444e-870c-8c7d310f4195.pdf#page=488) · [软件工程 PDF 第 559 页](https://geori.upc.edu.cn/_upload/article/files/a8/88/d8e146c74a7b9439163b389101bc/3503096a-78b6-444e-870c-8c7d310f4195.pdf#page=559) · [化工安全工程 PDF 第 196 页](https://geori.upc.edu.cn/_upload/article/files/a8/88/d8e146c74a7b9439163b389101bc/3503096a-78b6-444e-870c-8c7d310f4195.pdf#page=196)

## 已接入的离线功能

V3 是早期 Web/PWA 课表导出的离线文件格式。文件或粘贴文本先通过学期和教学周校验，再由用户预览和确认写入。失败时保留上次保存的课表。 [离线导入契约](ios-integration.md#离线-v3-课表导入) · [上游 V3 文件约定](https://github.com/dlam12138/UPCPocket/blob/6001b5bd4834d70c4fae4611298e0f7656f48ed4/docs/adr/009-web-semester-timetable-import.md)

## 导航与界面

- 首页、课表、服务、专注沿用 Android 的一级组织，iPhone 和 iPad 通过可拖拽的透明液态玻璃悬浮底栏切换（支持轻点或按住拖动放大镜头滑选一级入口，且页面滚动内容可透过胶囊底栏）。首页使用校区日夜头图、周日期条、校园账户卡片和常用服务。从选定的课表来源读取本周各日课程，与本机当天日程按时间排列。 [Android 导航](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/nav/AppNav.kt) · [iOS 悬浮底栏](../iosApp/Sources/CampusTabBar.swift) · [iOS 首页](../iosApp/Sources/HomeView.swift)
- 周网格以校方周日期和节次排列。相同课程名经过稳定哈希获得同一色调；有重叠的课程合为可点开的一组，保留每门课程详情。 [Android 配色](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableCourseColors.kt) · [iOS 网格](../iosApp/Sources/TimetableGrid.swift)
- 服务目录统一处理分类、搜索和置顶。保留学校公开官网和学习平台，网页使用系统提供的内置浏览界面。 [官方网页](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/official/OfficialWebLinks.kt) · [学习平台](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/learning/LearningPlatforms.kt)
- 外观设置支持跟随系统、浅色和深色，以及「液态玻璃」与「质感」两套表面与按钮体系（含背景氛围渐变、高光描边、通透玻璃圆形/胶囊按键与实色高对比模式）。SwiftUI 通过环境将设置传给各页面，开启系统减弱透明度时采用实色背景。 [Android 设计系统](https://github.com/dlam12138/UPCPocket/tree/ac232ff3d7308f30d180b3cc60e80db6108bad4d/core/designsystem) · [iOS 样式系统](../iosApp/Sources/PocketStyle.swift)
- 首页教学周以中国标准时间计算，校历覆盖范围外使用已同步或导入的课表。纪念日可调整字号，外观提供石油大学蓝（`#133F62`）。节日诗词优先于包含季节与时段权重的日常诗词池。 [Android 首页诗词](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/app/src/main/java/com/upcpocket/app/ui/home/HomeHeroPoems.kt)
- 校园账户区分缓存读取中、暂无记录和读取失败。完整版在首页前台、账号授权有效且缓存超过 30 分钟时，可刷新当前校园卡余额或已查询过的唐岛湾宿舍电量。公开版的校内接口继续返回闭源状态。 [Android 首页缓存](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/app/src/main/java/com/upcpocket/app/ui/home/HomeOverview.kt)

## 离线地图数据

校园地图、路网和古镇口教学楼平面图（原卓越楼平面图，含卓越 A/B 与惟实楼 C2）数据已抽离。课表、通讯录和服务目录仍可打开地图或平面图的闭源说明，服务搜索仍支持「古镇口教学楼」「卓越楼」「惟实楼」「C2」。 [地图接入契约](ios-integration.md#校园地图)

## 空闲教室与宿舍电量

空闲教室可点按和横向划选第 1–13 节，使用紧凑房间网格。完整版可在清空节次后从已加载的本校区目录浏览房间，并打开所选日期的全天课表。公开版提示校方查询与全天课表接口已闭源。 [Android 教室交互](https://github.com/dlam12138/UPCPocket/pull/70)

唐岛湾按楼栋名称中的「空调」区分两块表，同一楼栋与房间保留最近 60 点，8 小时内更新最新点。配对优先使用已读取的楼栋目录，离线时也可匹配 Android 2.2.2 公开测试中的三对楼栋。完整版可用古镇口西区的楼栋、楼层与房间查电量，首页与组件按常用校区显示已保存的读数。 [Android 双表与历史](https://github.com/dlam12138/UPCPocket/pull/72) · [楼栋配对夹具](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/feature/power/src/test/kotlin/com/upcpocket/app/data/power/TangdaowanMeterHistoryTest.kt) · [Android 古镇口电量](https://github.com/dlam12138/UPCPocket/pull/74)

## 桌面课表组件

桌面课表接入本机安排，三个课表组件共用 20 色日间与夜间课块。iOS 按课程名称计算稳定槽位，采用 Android 的 SHA-256 哈希回退算法与公开色值（AGPL-3.0）。本周组件可在已保存的 35 天内翻周，周日起点和跨周复位按上海时间计算。 [Android 课程色值](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableCourseColors.kt) · [Android 周组件](https://github.com/dlam12138/UPCPocket/blob/7b8fe97/feature/timetable/src/main/kotlin/com/upcpocket/app/timetable/TimetableWeekWidgetRenderer.kt)

## 校内服务接口与对齐说明

课表同步、教务、成绩、空闲教室、校园卡、宿舍电量在线查询、e站通、图书馆座位和石光活动的在线实现已抽离。公开共享层的兼容签名返回 `CLOSED_SOURCE`，界面显示闭源说明。图书馆座位展示/状态筛选/隐藏座位及石光活动已结束筛选与详情格式化（`ShiguangPresentation.swift`）保留为公开纯逻辑与测试。 [共享结果契约](ios-integration.md#仓库与状态)

### 2.2.4 批次对齐范围与明确排除项

- **已对齐：** 2025 级电子信息材料培养方案、专注记录删除撤销、服务图标 SF Symbols 去重、本机自建课程与组件同步、图书馆选座网格密度/筛选/隐藏座位与预约前验证保护（完整版 `enc` 按字典序修复 + 教务读路由瞬态重试）、古镇口教学楼平面图更名与完整版惟实楼 C2 描边矢量图、石光/e站通层级打磨与石光/教务只读登录修复、首次引导 Onboarding / What's New / 可搜索使用说明书、免登录失物招领（`lostfound.upcpocket.cn`）、统一校园评价账号与食堂评价（`dining.upcpocket.cn` + 4/5 底栏开关）、课程评价 v1.1（`eval.upcpocket.cn` + 跨页直达 + 通讯录搜索栏打磨）、作业日程联动与自定义日程面板、系统衬线字体切换。
- **未纳入：** Go 后端（`services/*`）、Android APK PQC 更新验签（`MlDsa65Verifier`）、小石子（`campus-assistant`）、`kubai-icons` SVG（保持原生 SF Symbols）。
