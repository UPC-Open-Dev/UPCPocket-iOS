<div align="center">

<img src="docs/images/app-icon.svg" width="80" height="80" alt="UPC Pocket 图标" />

# UPC Pocket

面向中国石油大学（华东）的非官方校园工具，支持 iOS / iPadOS 17.0 及以上（iPhone / iPad 通用）。

[**获取无签名 IPA（Actions 产物）**](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) · [**侧载安装说明**](iosApp/README.md#windows-侧载到-ipad) · [获取共享框架](docs/ios-integration.md#从-github-actions-获取框架)

Android 端请看原项目 [**UPCPocket**](https://github.com/dlam12138/UPCPocket)；跨端共享核心库见 [**UPCPocketCore**](https://github.com/dlam12138/UPCPocketCore)。

[试跑与使用指南](iosApp/README.md#试跑顺序) · [接入与数据契约](docs/ios-integration.md) · [Android 对齐说明](docs/android-reference.md) · [反馈问题](https://github.com/UPC-Open-Dev/UPCPocket-iOS/issues)

</div>

## 主要功能

| 功能 | 可以做什么 |
| --- | --- |
| 课表与学习 | 在首页查看当天安排与教学周，课表支持七列周网格、日列表、课程详情与离线 V3 课表导入；已同步的教学周可离线查看。服务页集中提供学习平台、免登录「公开培养方案」（收录 2024–2026 级 247 个专业条目与官方 PDF 原文）、AES-GCM 加密的离线「成绩与学分」快照，以及覆盖考试、成绩、培养方案、课表、选课、排课、学籍与通知的只读「教务系统」。 |
| 地图与通讯录 | 在唐岛湾和古镇口搜索地点，预览步行与骑行路线（支持按地点或前台 `WhenInUse` 持续定位+罗盘朝向、转向/下车引导、偏航自动重算与楼内出口衔接；古镇口西区路网待补），并支持从课程详情或通讯录一键跳转地图定位。古镇口卓越楼平面图支持离线按楼层与房间检索。通讯录可离线查询 111 个公开办公窗口（含 72 处地图点位）及 1860 位教师名录。 |
| 校园生活 | 校园卡直连查询实时主余额、过渡余额与基于真实快照的趋势曲线（7 天 / 30 天 / 90 天 / 全部），并保留官网流水入口；宿舍电量支持唐岛湾实时楼栋与房间查询（多候选防误存）、手工读数记录与充值估算，古镇口西区在明文风险提示后跳转官方网页查询；支持两校区「空闲教室」与三馆区图书馆座位预约。 |
| 校园办事 | e站通采用「办事指南」「待处理」「在办」三标签页一体化呈现，匿名查询公开指南，个人办件按需接入校方授权并支持官方页面交接与离页/换号清理。 |
| 待办与专注 | 本机日程与待办支持日期安排、截止时间、重要度与手动排序及一次性系统提醒；专注页提供番茄钟计时、状态恢复、记录补录与统计。 |
| 桌面组件 | 基于 WidgetKit 扩展提供锁屏（矩形/行内）与桌面多尺寸的「今日课表」「今明课表」「本周课表」「校园卡余额」「唐岛湾电量」「待办清单」，按上海时间渲染并支持 `upcpocket://` 深链直达（校园卡快照不含学号且随换号清理）。 |

> 课表优先读取本机缓存，点刷新或选周后再按需联网；学校账号保存在系统钥匙串（`WhenUnlockedThisDeviceOnly`），切换、改密或删除账号前会同步清除课表、桌面组件快照、校园卡余额、离线成绩、培养方案目标及本机诊断缓存。 [KMP 与 SwiftUI 接口契约](docs/ios-integration.md)

首页「校园账户」集中显示校园卡余额、电量记录与待办概览，支持数值遮罩开关；「设置 → 首页设置」可配置校区/早晚时段头图、节日诗词或自定义座右铭、首页纪念日及模块显隐与顺序。 [首页个性化与外观](iosApp/README.md#首页个性化外观与本机诊断)

在「公开培养方案」选定年级、学院、专业及方向后，可在此处和「成绩与学分」查看基于本机已同步成绩快照的分类学分进度估算；毕业审核请以学校教务系统执行计划为准。 [培养方案与成绩进度](docs/ios-integration.md#成绩与学分)

## 开始使用

1. **安装。** 通过 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 的 **Artifacts** 下载无签名构建产物 `UPCPocket-unsigned`（附带构建元数据清单 `build-manifest.json`）。解压获得 `UPCPocket-unsigned.ipa` 后，可用个人 Apple 账号通过 Sideloadly 或 AltStore Classic 签名安装到 iPhone 或 iPad。 [侧载安装步骤](iosApp/README.md#windows-侧载到-ipad)
2. **同步课表。** 在「设置 → 学校账号」保存本人学号与密码，返回课表页点右上角「刷新课表」；学校要求验证时，可按提示打开独立网页完成登录（支持填入已保存账号）并由系统自动接续完成课表同步。
3. **按需设置。** 在「设置」选定常用校区、深浅显示模式、外观材质与主题强调色；首页「当天安排」或服务卡片支持快捷跳转与置顶，长按桌面空白处可添加 UPC Pocket 课表、校园卡、电量与待办小组件。 [试跑验收顺序](iosApp/README.md#试跑顺序)

**液态玻璃与外观。** 在「设置 → 外观 → 表面样式」选择「液态玻璃」或「质感」。在 iOS / iPadOS 26 及以上系统中，「液态玻璃」为悬浮底栏、卡片、芯片与按键提供通透玻璃材质与高光边框，并支持按住底栏横向拖动放大液态镜头切换一级页面；较早系统自动回退为超薄材质。选择「质感」或开启系统「减弱透明度」时统一切换为高对比实色样式。另提供 8 组强调色、取色卡/背景自动取色及全局与校园卡自定义背景图（不申请额外相册权限）。

**关于与本机脱敏诊断。** 「设置 → 关于 UPC Pocket」汇总使用指南、数据边界与随包开源许可证；提供默认关闭的「本机脱敏诊断」，开启后仅记录固定枚举状态码与耗时/计数（最多保留 24 小时 / 1 MiB），不含学号、密码、URL、Cookie、正文或报错原文，可在应用内预览或导出文本报告。

## Android 版

Android 原版应用（Kotlin、Jetpack Compose、Room、WorkManager）请前往主仓库 [**UPCPocket**](https://github.com/dlam12138/UPCPocket)；Android 9–11 设备可关注社区维护的 [**UPCPocket-LowAndroid-Compat**](https://github.com/SPV233e6/UPCPocket-LowAndroid-Compat)。跨端协议与模块移植详情见 [Android 原版调查](docs/android-reference.md)。

## 开发

项目采用 **Kotlin Multiplatform** 编写共享网络、协议与本地存储（Kotlin `2.3.10`、Ktor `3.4.4`、`UPCPocketCore 0.4.0`、Gradle `8.13`），由 **SwiftUI**、**Observation** 与 **WidgetKit** 构建 iOS / iPadOS 17.0+ 通用宿主。参与开发时请先阅读 [协作指引](AGENTS.md)。

[接入与数据契约](docs/ios-integration.md) · [App 构建与侧载](iosApp/README.md) · [KMP CI 工作流](.github/workflows/kmp-ci.yml) · [版本目录](gradle/libs.versions.toml)

### 目录分工

- 根目录管理 Gradle Wrapper、依赖版本、工程准备脚本（[`scripts/`](scripts/)）与 CI。
- [`shared/`](shared/) 放置 KMP 共享业务、网络协议、原子存储（含 iOS 备份排除与文件保护）、XCFramework 导出与公共测试。
- [`iosApp/`](iosApp/) 放置 SwiftUI 宿主、WidgetKit 扩展（`WidgetShared/`、`Widgets/`）、Swift 单元测试与 XcodeGen 配置（[`project.yml`](iosApp/project.yml)），覆盖 iPhone / iPad（App 最低系统为 iOS 17.0，共享框架部署下限为 iOS 15.0）。

### Windows 开发

安装 JDK 17 或更新的 JDK，并将 `JAVA_HOME` 指向 JDK。以下命令编译 Common 元数据并在 JVM 上运行全部 `commonTest` 与 `jvmTest`：

```powershell
.\gradlew.bat :shared:compileCommonMainKotlinMetadata :shared:jvmTest
```

测试基于合成响应、临时目录与随包公开办公通讯录，报告位于 `shared/build/reports/tests/jvmTest/index.html`。执行 `.\gradlew.bat :shared:build` 还可在 Windows 校验三个 iOS Target 的 Kotlin/Native 编译；Apple Framework 链接与 Swift 单元测试需在 macOS 运行。

### macOS 本地构建

在安装 JDK 17+、Xcode（CI 使用 Xcode 26.0.1 编译 KMP 框架、Xcode 26.2 编译宿主与运行测试）及 XcodeGen（`brew install xcodegen`）的 macOS 上运行：

```sh
./scripts/prepare-ios.sh --build
open iosApp/UPCPocket.xcodeproj
```

[`scripts/prepare-ios.sh`](scripts/prepare-ios.sh) 会自动编译并校验 `UPCPocketKit.xcframework`（含 ARM64 真机、Apple Silicon 与 Intel 模拟器切片）、写入 `shared/` 源码 SHA-256 戳记并生成 `iosApp/UPCPocket.xcodeproj`。如需使用 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 下载的 `UPCPocketKit-xcframework` 产物，解包至 `iosApp/Frameworks/` 后运行 `./scripts/prepare-ios.sh --allow-prebuilt` 即可完成切片校验与工程生成。 [更多构建与测试说明](iosApp/README.md#macos-构建) · [KMP 与 SwiftUI 接口契约](docs/ios-integration.md)

## 许可与致谢

- **开源许可**　当前源码按 [AGPL-3.0-only](LICENSE) 开源。
- **商业授权**　如需按其他条款在闭源软件或商业服务中使用、集成或分发本项目，请联系 [@dlam12138](https://github.com/dlam12138) 洽谈。授权范围以相关权利人的书面协议为准。

随项目分发的第三方内容保留各自的版权与许可：[图标与头图 MIT 许可](iosApp/Sources/AndroidBannerLicense.txt)、[通讯录 MIT 许可](iosApp/Sources/DirectoryLicense.txt)、[地图来源及 MIT、ODbL 许可](iosApp/Sources/CampusMapResources/)、[Core MIT 许可](iosApp/Sources/UPCPocketCore-MIT.txt)。校园地图及派生路网使用 © OpenStreetMap contributors 数据，按 ODbL 1.0 分发。

- Android 原项目与核心库：[dlam12138/UPCPocket](https://github.com/dlam12138/UPCPocket) · [dlam12138/UPCPocketCore](https://github.com/dlam12138/UPCPocketCore)（模块、接口与本地存储的移植依据见 [Android 原版调查](docs/android-reference.md)）。
- 上游参考：[3beuml/ZZUPocket](https://github.com/3beuml/ZZUPocket)（MIT）、[Salvation7/UPCPocket-iOS](https://github.com/Salvation7/UPCPocket-iOS)（仅作功能边界与交互思路参考，网络协议、业务状态与本地缓存均按本项目 KMP + SwiftUI 架构独立实现）。
