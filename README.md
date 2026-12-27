> [!IMPORTANT]
> ## 关于 UPCPocket 开源项目参赛、AGPL-3.0 协议合规及部分接口闭源的声明
>
> 我们注意到最近金山杯校园AI大赛正在举办，与此同时，我们在此严肃声明：
>
> 开源项目 UPCPocket（GitHub 仓库：[https://github.com/dlam12138/UPCPocket](https://github.com/dlam12138/UPCPocket)）的原开发团队已报名参加本次比赛，参赛方向涵盖 14（食堂个人饮食管理）、16（古镇口卓越楼智能导航）、17（校园百事通统一查询服务）等赛道。
>
> 近期我们注意到部分参赛队伍计划基于 UPCPocket 进行修改后提交参赛。本项目采用 **AGPL-3.0（GNU Affero General Public License v3.0）** 开源协议，为保障开源生态、校园数据安全及比赛公平性，现作如下声明：
>
> 1. **必须保留版权与署名**：任何基于 UPCPocket 修改或衍生的作品，必须在代码仓库、软件界面及参赛申报材料中明确标注原作者及原项目链接，严禁抹除原版权声明或将原项目核心功能申报为自研成果。
> 2. **强制同协议开源**：AGPL-3.0 具有强传染性，所有二次开发后的衍生项目必须同样以 AGPL-3.0 协议公开全部源代码；即使仅通过网页、小程序或服务器端提供远程访问，同样触发完整开源义务。
> 3. **禁止违规闭源参赛**：未履行上述署名及开源义务即直接提交参赛的行为，构成对 AGPL-3.0 协议的违约与侵权。
> 4. **部分接口闭源说明**：接学校相关部门通知，因安全因素，原团队将对本项目中的部分接口进行闭源处理。请各相关开发者与参赛队伍注意接口及代码变更，遵守校园网络安全规定，切勿违规抓取、调用或传播未经授权的校内接口。
>
> 我们欢迎大家在遵守开源协议与校园安全规范的前提下进行技术交流。对于违反协议或存在抄袭、套壳行为的参赛作品，原团队将保留提交 Git 历史记录向比赛组委会申诉及追究相关责任的权利。
>
> **UPCPocket 开发团队**  
> **2026年12月8日**

2026-12-08 起，校内网络接口、CAS 认证、校园地图和卓越楼平面图数据已按安全要求闭源抽离。公开仓库保留可编译的接口骨架和本机离线功能。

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
| 课表与学习 | 导入 V3 课表文件或文本，支持本机自建课程与组件同步，按周网格或日列表查看课程。已有校园课表缓存可以离线查看。首页「教学周」可打开 2026–2027 学年原生离线校历。随包提供 2023–2026 级共 317 条公开培养方案，已有加密成绩快照可用于估算学分进度。 |
| 通讯录 | 筛选唐岛湾、古镇口或东营科教园区，离线查找 124 个公开办公窗口与 1,860 位教师。校园地图与古镇口教学楼平面图入口显示闭源提示（支持搜索「古镇口教学楼」「卓越楼」「惟实楼」「C2」）。 |
| 校园生活 | 查看本机已有校园卡余额和趋势快照，为唐岛湾寝室与空调双表手工记录读数、查看本机趋势并估算充值度数。内置免登录「失物招领」（`lostfound.upcpocket.cn`）、「食堂评价」（`dining.upcpocket.cn`，支持竹山 2F/3F 平面图与底栏 4/5 Tab 开关）及「课程评价」（`eval.upcpocket.cn`，六维评分与跨页直达）。空闲教室可划选第 1–13 节，联网查询及全天课表显示闭源提示。图书馆预约、教务、e站通及其他校内接口显示闭源提示。 |
| 待办与专注 | 本机日程、待办与作业（「+」菜单统一入口）支持日期安排、截止时间、重要度、手动排序和一次性提醒。专注支持番茄钟、记录补录、统计及删除撤销。 |
| 桌面组件 | 六组桌面与锁屏 WidgetKit 小组件读取本机快照。桌面课表显示课程、日程和带截止时间的待办，周组件可切换前后两周。点按组件可通过 `upcpocket://` 打开对应页面。 |

学校账号保存在系统钥匙串（`WhenUnlockedThisDeviceOnly`）。切换、改密或删除账号时，应用会清理与账号相关的课表、组件、校园卡、离线成绩、培养方案目标及诊断数据。 [KMP 与 SwiftUI 接口契约](docs/ios-integration.md)

首页「校园账户」集中显示校园卡余额、电量记录与待办概览，支持数值遮罩开关；「设置 → 首页设置」可配置校区/早晚时段头图、节日诗词或自定义座右铭、首页纪念日（含字号）及模块显隐与顺序。 [首页个性化与外观](iosApp/README.md#首页个性化外观与本机诊断)

在「公开培养方案」选定年级、学院、专业及方向后，可在此处和「成绩与学分」查看基于本机已同步成绩快照的分类学分进度估算。两页均可打开已选专业与方向或清除目标。毕业审核请以学校教务系统执行计划为准。 [培养方案与成绩进度](docs/ios-integration.md#成绩与学分)

## 开始使用

1. **安装。** 通过 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 的 **Artifacts** 下载无签名构建产物 `UPCPocket-unsigned`（附带构建元数据清单 `build-manifest.json`）。解压获得 `UPCPocket-unsigned.ipa` 后，可用个人 Apple 账号通过 Sideloadly 或 AltStore Classic 签名安装到 iPhone 或 iPad。 [侧载安装步骤](iosApp/README.md#windows-侧载到-ipad)
2. **导入课表。** 在「课表 → 导入课表」选择 V3 文件或粘贴内容，预览后确认。已有校园缓存也可离线查看。
3. **按需设置。** 在「设置」选定常用校区、深浅显示模式、外观材质与主题强调色；首页「当天安排」或服务卡片支持快捷跳转与置顶，长按桌面空白处可添加 UPC Pocket 课表、校园卡、电量与待办小组件。 [试跑验收顺序](iosApp/README.md#试跑顺序)

**液态玻璃与外观。** 在「设置 → 外观 → 表面样式」选择「液态玻璃」或「质感」。在 iOS / iPadOS 26 及以上系统中，「液态玻璃」为悬浮底栏、卡片、芯片与按键提供通透玻璃材质与高光边框，并支持按住底栏横向拖动放大液态镜头切换一级页面；较早系统自动回退为超薄材质。选择「质感」或开启系统「减弱透明度」时统一切换为高对比实色样式。另提供 8 种预设强调色（含石油大学蓝）、取色卡、背景自动取色及全局与校园卡自定义背景图（不申请额外相册权限）。

**首次引导、更新亮点与使用说明书。** 首次安装提供三步全屏引导（可即时配置常用校区、表面样式与显示模式），版本升级后弹出本版更新亮点；「设置 → 关于 UPC Pocket → 使用指南」内置离线可搜索的使用说明书。

**关于与本机脱敏诊断。** 「设置 → 关于 UPC Pocket」汇总使用指南、数据边界与随包开源许可证；提供默认关闭的「本机脱敏诊断」，开启后仅记录固定枚举状态码与耗时/计数（最多保留 24 小时 / 1 MiB），不含学号、密码、URL、Cookie、正文或报错原文，可在应用内预览或导出文本报告。

## Android 版

Android 原版应用（Kotlin、Jetpack Compose、Room、WorkManager）请前往主仓库 [**UPCPocket**](https://github.com/dlam12138/UPCPocket)；Android 9–11 设备可关注社区维护的 [**UPCPocket-LowAndroid-Compat**](https://github.com/SPV233e6/UPCPocket-LowAndroid-Compat)。跨端离线模块移植详情见 [Android 原版调查](docs/android-reference.md)。

## 开发

项目采用 **Kotlin Multiplatform** 编写共享业务接口与本地存储（Kotlin `2.3.10`、`UPCPocketCore 0.4.1`、Gradle `8.13`），由 **SwiftUI**、**Observation** 与 **WidgetKit** 构建 iOS / iPadOS 17.0+ 通用宿主。参与开发时请先阅读 [协作指引](AGENTS.md)。

[接入与数据契约](docs/ios-integration.md) · [App 构建与侧载](iosApp/README.md) · [KMP CI 工作流](.github/workflows/kmp-ci.yml) · [版本目录](gradle/libs.versions.toml)

### 目录分工

- 根目录管理 Gradle Wrapper、依赖版本、工程准备脚本（[`scripts/`](scripts/)）与 CI。
- [`shared/`](shared/) 放置 KMP 共享业务接口、离线导入与原子存储（含 iOS 备份排除与文件保护）、XCFramework 导出与公共测试。
- [`iosApp/`](iosApp/) 放置 SwiftUI 宿主、WidgetKit 扩展（`WidgetShared/`、`Widgets/`）、Swift 单元测试与 XcodeGen 配置（[`project.yml`](iosApp/project.yml)），覆盖 iPhone / iPad（App 最低系统为 iOS 17.0，共享框架部署下限为 iOS 15.0）。

### Windows 开发

安装 JDK 17 或更新的 JDK，并将 `JAVA_HOME` 指向 JDK。以下命令编译 Common 元数据并在 JVM 上运行全部 `commonTest` 与 `jvmTest`：

```powershell
.\gradlew.bat :shared:compileCommonMainKotlinMetadata :shared:jvmTest
```

测试覆盖闭源失败契约、临时目录中的本机存储与随包公开办公通讯录，报告位于 `shared/build/reports/tests/jvmTest/index.html`。执行 `.\gradlew.bat :shared:build` 还可在 Windows 校验三个 iOS Target 的 Kotlin/Native 编译；Apple Framework 链接与 Swift 单元测试需在 macOS 运行。

### macOS 本地构建

在安装 JDK 17+、Xcode（CI 使用 Xcode 26.0.1 编译 KMP 框架、Xcode 26.2 编译宿主与运行测试）及 XcodeGen（`brew install xcodegen`）的 macOS 上运行：

```sh
./scripts/prepare-ios.sh --build
open iosApp/UPCPocket.xcodeproj
```

公开版默认独立构建，版本专属实现与共享界面分开维护。

[`scripts/prepare-ios.sh`](scripts/prepare-ios.sh) 会自动编译并校验 `UPCPocketKit.xcframework`（含 ARM64 真机、Apple Silicon 与 Intel 模拟器切片）、写入 `shared/` 源码 SHA-256 戳记并生成 `iosApp/UPCPocket.xcodeproj`。如需使用 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml) 下载的 `UPCPocketKit-xcframework` 产物，解包至 `iosApp/Frameworks/` 后运行 `./scripts/prepare-ios.sh --allow-prebuilt` 即可完成切片校验与工程生成。 [更多构建与测试说明](iosApp/README.md#macos-构建) · [KMP 与 SwiftUI 接口契约](docs/ios-integration.md)

## 安全性说明

本项目代码开源，直接运行在用户本机，不设开发团队自建的账号或个人业务数据中转服务器；当前公开仓库已闭源停用校内在线接口与专有地图/平面图数据，仅独立社区服务按用户主动操作直连 `lostfound.upcpocket.cn`（失物招领，免登录）、`dining.upcpocket.cn`（统一校园评价账号与食堂评价）和 `eval.upcpocket.cn`（课程评价），均不发送学校 CAS 账号、Cookie 或设备标识，本机凭证与缓存均排除备份且与学校账号隔离。账号凭据（如在历史版本中使用）保存在系统钥匙串（`WhenUnlockedThisDeviceOnly`），本地存储启用了备份排除与文件保护，脱敏诊断默认关闭且排除敏感字段。在正常、未越狱且未受干扰的 iOS / iPadOS 设备环境下，软件本身安全风险较低。

尽管如此，任何软件都无法承诺绝对“零风险”。开发团队会尽最大努力通过开源透明、最小权限设计、数据隔离与构件校验清单（`build-manifest.json`）等措施避免安全事故发生，并在发现安全问题后及时修补。

同时，应用的实际安全性高度依赖用户的设备状态、系统环境与安装来源。**如遇到以下超出本项目自身控制范围的情况，开发团队无法防御或阻止相关安全事故，也无法对此承担责任：**

- **设备已越狱（Jailbreak）**：越狱会破坏 iOS 应用沙箱与系统安全边界，恶意插件或高权限程序可能绕过钥匙串与文件保护机制读取应用数据。
- **木马病毒或恶意注入劫持**：例如安装恶意 tweak / dylib 动态库注入、进程或 WebView 劫持、恶意配置描述文件或窃密工具等。
- **网络与安装包渠道劫持**：包括恶意 Wi-Fi、DNS/代理劫持、中间人攻击，或从非官方、不可信渠道获取被篡改重签名的 IPA 安装包（以及 Apple ID 泄露导致侧载环节风险）。
- **其他外部攻击**：包括操作系统自身漏洞、外部网页或第三方服务被攻击等情形。

**安全使用建议**：请保持设备处于未越狱的官方系统状态，仅通过官方仓库源码自行构建或从官方 GitHub Actions 下载产物并核对 `build-manifest.json`，避免在不安全设备或网络环境中保存个人敏感信息。

## 许可与致谢

- **开源许可**　Copyright © UPCPocket 开发团队。分发基于本项目的衍生作品时，须保留版权、署名和原项目链接，按 AGPL-3.0 提供完整对应源码。修改版通过网页、小程序或服务器提供远程交互时，须向远程用户显著提供免费获取完整对应源码的途径。具体条款见许可证第 4–6、13 节。 [AGPL-3.0-only](LICENSE) · [UPCPocket 原项目](https://github.com/dlam12138/UPCPocket) · [UPCPocket-iOS](https://github.com/UPC-Open-Dev/UPCPocket-iOS)
- **商业授权**　如需按其他条款在闭源软件或商业服务中使用、集成或分发本项目，请联系 [@dlam12138](https://github.com/dlam12138) 洽谈。授权范围以相关权利人的书面协议为准。

随包 `LICENSE` 提供本项目与 UPCPocketCore 0.4.1 共用的 AGPL-3.0 许可正文。各上游内容的署名与许可随包保留。 [Core 0.4.1 对应源码](https://github.com/dlam12138/UPCPocketCore/tree/d99f85177e849d02fa8b92d3f00f0637e805d3aa) · [Core 上游 MIT 许可](iosApp/Sources/UPCPocketCore-MIT.txt) · [图标与头图 MIT 许可](iosApp/Sources/AndroidBannerLicense.txt) · [通讯录 MIT 许可](iosApp/Sources/DirectoryLicense.txt)

- Android 原项目与核心库：[dlam12138/UPCPocket](https://github.com/dlam12138/UPCPocket) · [dlam12138/UPCPocketCore](https://github.com/dlam12138/UPCPocketCore)（模块、接口与本地存储的移植依据见 [Android 原版调查](docs/android-reference.md)）。
- 上游参考：[3beuml/ZZUPocket](https://github.com/3beuml/ZZUPocket)（MIT）、[Salvation7/UPCPocket-iOS](https://github.com/Salvation7/UPCPocket-iOS)（仅作功能边界与交互思路参考）。
