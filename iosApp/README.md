# UPCPocket SwiftUI 公开版

2026-12-08 起，校内网络接口、CAS 认证、校园地图和古镇口教学楼平面图（原卓越楼平面图）数据已按安全要求闭源抽离。公开仓库保留可编译的接口骨架和本机离线功能。

App 支持 iPhone 和 iPad，最低版本为 iOS/iPadOS 17.0。默认底栏包含首页、课表、服务、食堂、专注五个入口，可在「设置 → 应用 → 底栏显示「食堂」」切回四入口。课表可切换周网格和日列表，周网格在窗口内显示七天和第 1–12 节。外观默认使用零体积增量的系统衬线字体（可切换为系统无衬线）。共享框架保留 iOS 15.0 部署下限。

校园通讯录可按校区、单位和学院浏览办公窗口，也可搜索电话与事项。「设置 → 外观 → 字体大小」提供较小、跟随系统和较大三个选项；系统辅助功能大字号保持不变。

从首页右上角进入「设置 → 外观」，在「表面样式」中选择「液态玻璃」或「质感」。液态玻璃在 iOS/iPadOS 26 及以上为底栏、卡片、芯片与按键使用通透玻璃材质与高光边框，悬浮底栏支持按住拖动并放大液态镜头切换一级页面；较早系统使用 SwiftUI 超薄材质回退。选择质感或开启系统减弱透明度时，表面与按键统一切换为实色高对比样式。周课表和密集列表使用便于阅读的背景。

## Windows 侧载到 iPad

1. 登录 GitHub，在对应提交成功的 Actions 运行（`main` 推送、手动 `workflow_dispatch` 或带 `run-full-ci` 标签的 PR）中打开 **Artifacts**，下载 `UPCPocket-unsigned`，解压外层 ZIP 得到 `UPCPocket-unsigned.ipa`。安装前需要使用个人 Apple 账号为设备签名。 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml)
2. 使用 **Sideloadly** 时，按官网说明安装 Windows 依赖，通过 USB 连接并解锁 iPad，在设备上信任电脑。在 Sideloadly 中选中设备，添加 IPA，使用本人 Apple 账号启动签名和安装。 [Sideloadly 官网](https://sideloadly.io/)
3. 使用 **AltStore Classic** 时，先用 Windows 的 AltServer 给 iPad 安装 AltStore Classic，将 IPA 传到 iPad「文件」。保持设备通过 USB 连接电脑或与 AltServer 同处一个局域网，在 **My Apps** 点 **+** 并选择该 IPA。 [AltStore Windows 安装](https://faq.altstore.io/altstore-classic/how-to-install-altstore-windows) · [AltServer 连接](https://faq.altstore.io/altstore-classic/altserver)

设备提示启用开发者模式时，打开「设置 → 隐私与安全性 → 开发者模式」，按提示重启并确认。若提示开发者未受信任，在「设置 → 通用 → VPN 与设备管理」中信任对应的个人签名。免费账号签名有效期通常为 7 天，可使用所选工具刷新。 [Apple 开发者模式说明](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) · [AltStore 刷新说明](https://faq.altstore.io/altstore-classic/your-altstore)


### 试跑顺序

1. 在「课表 → 导入课表」导入 V3 文件或粘贴合成课表，预览后确认。切换周网格和日列表，核对日期、节次和课程详情。再次导入损坏文件，确认原有课表可继续查看。
2. 断网并重启 App，从首页当天安排和课表读取本机课程。在服务中打开公开培养方案，按校区、单位或号码查通讯录。
3. 打开空闲教室，选择唐岛湾或古镇口，点击或横向划选第 1–13 节，确认界面显示闭源提示。打开校园地图、古镇口教学楼平面图、图书馆预约和教务系统，核对各入口的闭源说明。
4. 添加日程、待办和提醒，重启确认保存。试跑专注的暂停与恢复，并核对专注记录。
5. 在唐岛湾寝室表和空调表分别保存一笔手工记录，切换表计查看各自的趋势，从首页核对最新读数并试算充值度数。在设置中切换外观和校区，打开小组件设置并同步本机快照。

### 学校账号

设置仍可在系统钥匙串保存本人账号、修改密码或删除本机凭据，用于管理已有账号相关的本机快照。课表在线同步及校方登录在公开版返回闭源失败。锁屏组件、本机成绩、培养方案进度和校园课表缓存可按各自的数据边界读取。 [账号与课表接入](../docs/ios-integration.md#学校账号)

## macOS 构建

构建共享框架使用 Xcode 26.0.1 和 JDK 17 或更新版本。首次使用可通过 `brew install xcodegen` 安装 XcodeGen。CI 使用 Xcode 26.2 和 iOS 26.2 平台构建宿主及运行模拟器测试。 [XcodeGen 安装说明](https://github.com/yonaskolb/XcodeGen#installing)

```sh
./scripts/prepare-ios.sh --build
open iosApp/UPCPocket.xcodeproj
```

如使用 CI 构建的框架，将 `UPCPocketKit.xcframework` 解包至 `iosApp/Frameworks/` 后运行 `./scripts/prepare-ios.sh --allow-prebuilt` 验证切片并生成工程；`scripts/prepare-ios.sh` 默认校验 staged 框架的源码 SHA-256 戳记，若检测到 `shared/` 已改动但未重编则会明确报错阻止使用过期二进制。公开工程由 `project.yml` 引入 `project.shared.yml`，版本专属视图与测试分别位于 `Sources/PublicEdition/` 和 `Tests/PublicEdition/`；修改目标配置后再次生成。 [准备脚本](../scripts/prepare-ios.sh) · [框架下载说明](../docs/ios-integration.md#从-github-actions-获取框架)

在 Xcode 选择 `UPCPocket` Scheme 和一个 iPad 或 iPhone 模拟器，执行 **Product → Test**。命令行可用 `xcodebuild -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket -showdestinations` 列出设备，再使用相应的模拟器 ID。

```sh
xcodebuild -project iosApp/UPCPocket.xcodeproj -scheme UPCPocket \
  -destination 'platform=iOS Simulator,id=<模拟器 ID>' test
```

Swift 单元测试覆盖闭源失败契约、课表缓存、节次和配色、服务置顶、通讯录、本机事项及专注计时。签名安装按本页侧载步骤执行。

离线端到端测试使用新建的空白模拟器和合成数据。测试通过 App 的课表粘贴入口导入两周数据，验证错误 JSON 不会替换原课表，并检查离线课表与已完成待办在重启后仍可读。Release 启动测试记录三次启动到响应的耗时，可在 Xcode 测试结果或 CI 的 `UPCPocket-test-diagnostics` 中查看。测试不设耗时达标阈值。测试流程改编自内测分支，成绩授权恢复回归用例来自成绩与 e站通 Draft。 [离线内测测试](https://github.com/UPC-Open-Dev/UPCPocket-iOS/pull/1/files) · [授权恢复来源](https://github.com/UPC-Open-Dev/UPCPocket-iOS/pull/22/files) · [Apple 启动指标](https://developer.apple.com/documentation/xctest/xctapplicationlaunchmetric)

```sh
xcodebuild test -project iosApp/UPCPocket.xcodeproj -scheme UPCPocketOfflineUI \
  -configuration Release -destination 'platform=iOS Simulator,id=<空白模拟器 ID>' \
  -parallel-testing-enabled NO
```

App 图标复用 Android UPCPocket v2.2.0 的启动图案与配色，采用自适应图标中央的可见范围。 [Android 启动图标](https://github.com/dlam12138/UPCPocket/blob/cbb8216271f7259c7f239e6f4b9839acb6cb9107/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml) · [MIT 许可](Sources/AndroidBannerLicense.txt)

首页校区头图复用 Android UPCPocket 的四张日夜插图。 [授权说明](Sources/AndroidBannerLicense.txt) · [Android 头图实现](https://github.com/dlam12138/UPCPocket/blob/93c4bb709599a5e97e7b0434f4148e1a4a343df9/app/src/main/java/com/upcpocket/app/ui/home/HomeHeroHeader.kt)


## 失物招领（独立免登录社区服务）

「服务 → 校园生活 → 失物招领」由公开版与完整版共享（`Sources/LostFound/`），直连独立 HTTPS 服务 `https://lostfound.upcpocket.cn`（禁用重定向、Cookie 与 URL 缓存，不耦合学校账号）。支持寻物/招领、校区与分类筛选、关键词搜索、0–3 张免权限 `PhotosPicker` 图片压缩上传（自动去 EXIF/GPS 并重编码 JPEG）、PoW 防刷、举报，以及独立排除备份的本机管理凭证（`Application Support/lost-found/my-posts-v1.json`，7 天自动过期）。

## 图书馆预约

服务页保留唐岛湾、古镇口东区和求是馆入口，进入后显示闭源提示。 [图书馆接入契约](../docs/ios-integration.md#唐岛湾图书馆预约)

## 本机日程、待办与专注

从首页或课表打开「个人日程与待办」，切到「全部待办」可查看完整清单。点按「已完成」展开该组，可编辑或恢复事项。日程的开始和结束时间使用上海时间，跨日时在覆盖的每一天显示，结束时间选在 00:00 时当天不显示该日程。待办的截止时间用于日期排序，一次性提醒用于系统通知，可在提示中重试尚未到期的提醒。

列表可切换「日期」「重要度」和「手动」。手动模式可在同组相邻事项之间上移或下移，切换模式、完成后恢复或重开 App 都会保留手动位次。新建和旧版事项默认使用「普通」重要度。旧版事项的原有排期与提醒会保留，可以通过编辑补填截止时间。 [Android 待办排序](https://github.com/dlam12138/UPCPocket/blob/c6d3d350c2bfdcdd03101ef9270dd65948b0215c/feature/todo/src/main/kotlin/com/upcpocket/app/todo/data/TodoOrdering.kt)

允许通知后，番茄钟在后台结束专注或休息时可收到系统提醒。暂停或结束会取消待触发的通知，继续计时会按新的结束时间安排。关闭通知权限时仍可正常计时。 [本机日程与专注契约](../docs/ios-integration.md#本机日程与专注)

## 桌面与锁屏小组件

iOS 版包含独立 WidgetKit 扩展 `UPCPocketWidgets`（`com.upcpocket.ios.widgets`，显示名称 `UPC Pocket 小组件`），提供六组小组件，不在扩展内发起网络请求或保存账号凭据：

- **今日课表**：支持桌面小/中号与锁屏矩形/行内组件，按上海时间与当前 App 课表来源（校园课表或导入课表）自动区分正在上课（显示剩余分钟）、即将开课、今日课程已结束、今日无课及未同步状态。
- **今明课表**：支持桌面中/大号组件，同屏对比今天与明天的课程节次与名称。
- **本周课表**：支持桌面大号和 iPad 超大号组件，展示本周日至周六七天课程概览。
- **校园卡余额**：支持桌面小/中号与锁屏矩形/行内组件，展示总余额、主账户/过渡余额构成与比例条、近期变化与更新时间（快照不含学号）。
- **宿舍电量**：支持桌面小/中号与锁屏矩形/行内组件，独立展示楼栋与房号、剩余度数（< 20 kWh 提示偏低）、数据来源（校方查询/手工记录）与更新时间。
- **待办清单**：支持桌面小/中/大号与锁屏矩形组件，按 `LocalPlanner` 的日期/重要度/手动排序展示未完成待办、逾期/截止时间与 `+` 快捷新建。

三个桌面课表组件会同时显示本机日程和带截止时间的未完成待办。今天无课或课程结束时，今日组件优先显示首条个人安排。「本周课表」顶栏可在已缓存的前后两周间切换，周日按上海时间回到本周。所有本周课表实例共享周偏移。海洋、暖色和经典配色各含 20 色。

在「设置 → 桌面与锁屏小组件」可查看系统添加步骤、支持尺寸和 App Group 快照状态。「立即同步」使用已有的本机数据重写快照并请求系统刷新。 [iOS 小组件契约](../docs/ios-integration.md#桌面与锁屏小组件)

主 App 在启动、前后台切换以及相关数据变化时，将只读快照分别写入 App Group 容器（`group.com.upcpocket.ios`，或按 `UPCPocketAppGroupIdentifier` / 主包 Bundle ID 推导）中的 `Library/Application Support/UPCPocketWidget/` 目录（`timetable-widget-v1.json`、`card-balance-widget-v1.json`、`power-widget-v1.json`、`todo-widget-v1.json`）；无 App Group 授权侧载或改用其他 Bundle ID 时会跳过容器写入并保留缺省引导提示。点按组件通过 `upcpocket://timetable?day=YYYY-MM-DD`、`upcpocket://card`、`upcpocket://power`、`upcpocket://todo`（支持 `?action=create` 与 `?id=<UUID>`）或 `upcpocket://account` 拉起主应用对应页面。换号、改密或删除保存账号时会同步清除校园课表和校园卡余额组件快照。 [课表组件桥接](Sources/TimetableWidgetBridge.swift) · [校园数据组件桥接](Sources/CompanionWidgetBridges.swift) · [Widget 扩展入口](Widgets/UPCPocketWidgets.swift)

## 首页个性化、外观与本机诊断

- **首页设置**（设置 → 首页设置）：支持控制「时段横幅」开关（启用全局背景图时自动隐藏插画头图）、「座右铭」开关及模式切换（随农历/公历节日与早晚时段变化的每日诗句，或最多 60 字的自定义座右铭）、「首页纪念日」（上海日历日期与倒计时/正计时显示），以及四个首页模块（今日日程、校园账户、常用服务、教学周）的显隐开关、顺序调整和首页顶部快速排序模式。 [首页偏好模型](Sources/HomePreferences.swift) · [节日诗词表](Sources/HomeHeroPoems.swift)
- **自定义外观与背景**（设置 → 外观）：除浅/深色、液态玻璃/质感与 8 组强调色外，支持「取色卡」模式（系统色板、HEX 输入、12 色快捷色卡与从背景图自动提取配色），以及通过系统 `PhotosPicker` 免权限选取「全局背景」与「校园卡背景」（下采样存放在应用私有目录、排除系统备份并支持 15%–90% 可见度调节）。 [外观模型](Sources/AppearanceModel.swift) · [背景存储](Sources/CustomBackgroundStore.swift)
- **关于、首次引导与本机脱敏诊断**（设置 → 关于 UPC Pocket）：内置三步新手引导重放、本版更新亮点弹窗与可搜索离线使用说明书；汇总数据边界与随包开源许可全文查看；提供默认关闭的本机诊断记录开关，仅存储固定枚举状态码与耗时/计数（最多 24 小时 / 1 MiB），不含 URL、Cookie、账号、正文或报错原文，可在应用内预览或导出文本报告，换号/删号或关闭开关时立即清空。 [诊断模型](Sources/Diagnostics/DiagnosticSettingsModel.swift) · [关于页](Sources/AboutSettingsView.swift)
