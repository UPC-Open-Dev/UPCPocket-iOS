# UPCPocket-iOS

面向中国石油大学（华东）的非官方校园工具。项目使用 Kotlin Multiplatform 实现共享业务层，由 SwiftUI 宿主负责界面和系统交互。

iPhone 和 iPad 版通过悬浮底栏切换 **首页 / 课表 / 服务 / 专注** 四个入口。

- 首页可选本周日期查看课程和本机日程，提供校园账户卡片和常用服务。设置入口在校区头图右上角。
- 课表支持七列周网格、日列表和课程详情。通过校方 CAS 授权，同步后的教学周可离线查看。
- 服务广场可按分类或关键词找服务并置顶。提供两校区空闲教室、公开办公通讯录、离线校园地图和常用官方网页。
- 唐岛湾电量提供校方查询、本机读数记录和充值估算。古镇口电费从校方网页查询。
- 专注提供番茄钟、专注历史、待办和个人日程。计时状态和记录保存在本机。
- 设置支持浅色、深色和跟随系统，提供轻量玻璃、质感样式、主题强调色和课表配色。

参与开发时请先阅读 [协作指引](AGENTS.md)。

## 目录分工

- 根目录管理 Gradle Wrapper、依赖版本与 CI。
- [`shared/`](shared/) 放置 KMP 共享业务、iOS 导出和公共测试。
- [`iosApp/`](iosApp/) 放置 SwiftUI 宿主、Swift 单元测试与 XcodeGen 工程配置。App 支持 iOS/iPadOS 17.0 及以上，覆盖 iPhone 和 iPad。共享框架的部署下限为 iOS 15.0。

## Windows 开发

安装 JDK 17 或更新的 JDK，将 `JAVA_HOME` 指向 JDK。Gradle Wrapper 固定为 8.13，Kotlin 为 2.3.10。以下命令编译 common metadata 和 JVM 模块，并在 JVM 上运行 `commonTest` 与 `jvmTest`。

```powershell
.\gradlew.bat :shared:compileCommonMainKotlinMetadata :shared:jvmTest
```

测试使用合成响应、临时磁盘目录和随应用交付的公开办公通讯录。报告位于 `shared/build/reports/tests/jvmTest/index.html`。

`.\gradlew.bat :shared:build` 还会在 Windows 上编译三个 iOS target 的 Kotlin/Native 库。首次运行需要下载 Kotlin/Native 工具链。Apple framework 链接和 iOS 测试运行需要 macOS。

## CI 与 iPad 试装

KMP CI 在 Ubuntu 和 Windows 上编译 common metadata 并运行 JVM 测试。`macos-26` 使用 Xcode 26.0.1 构建 `UPCPocketKit.xcframework`，使用 Xcode 26.2 编译 App、生成真机无签名包，并在预装的 iPad（A16）模拟器上运行 Swift 测试。 [KMP CI](https://github.com/UPC-Open-Dev/UPCPocket-iOS/actions/workflows/kmp-ci.yml)

登录 GitHub，在对应成功运行的 **Artifacts** 中下载 `UPCPocket-unsigned`，解压得到 `UPCPocket-unsigned.ipa`。在 Windows 上可用个人 Apple 账号通过 Sideloadly 或 AltStore Classic 签名并安装到 iPad。 [试装步骤](iosApp/README.md#windows-侧载到-ipad)

框架联调使用 `UPCPocketKit-xcframework` Artifact。解开 ZIP 和其中的 `UPCPocketKit.xcframework.tar.gz`，再将框架放入 `iosApp/Frameworks/`。 [框架接入](docs/ios-integration.md#从-github-actions-获取框架)

## macOS 本地构建

在安装 JDK 17 或更新版本及 Xcode 26.0.1 的 macOS 上运行。

```sh
./gradlew :shared:assembleUPCPocketKitReleaseXCFramework
```

产物为 `shared/build/XCFrameworks/release/UPCPocketKit.xcframework`，包含 ARM64 真机、Apple Silicon 和 Intel 模拟器切片。 [生成 App 工程并运行测试](iosApp/README.md#macos-构建) · [KMP 与 SwiftUI 接口契约](docs/ios-integration.md)

## 许可

- **开源许可**　当前源码按 [AGPL-3.0-only](LICENSE) 开源。遵守该许可条款即可商用。
- **商业授权**　如需按其他条款在闭源软件或商业服务中使用、集成或分发本项目，请联系 [@dlam12138](https://github.com/dlam12138) 洽谈。授权范围以相关权利人的书面协议为准。

随项目使用的第三方内容保留各自的版权和许可：[头图 MIT 许可](iosApp/Sources/AndroidBannerLicense.txt)、[通讯录 MIT 许可](iosApp/Sources/DirectoryLicense.txt)、[地图来源及 MIT、ODbL 许可](iosApp/Sources/CampusMapResources/)、[Core MIT 许可](iosApp/Sources/UPCPocketCore-MIT.txt)。

## 上游参考

- Android 原项目为 [dlam12138/UPCPocket](https://github.com/dlam12138/UPCPocket)。模块、接口和本地存储的移植依据见 [Android 原版调查](docs/android-reference.md)。
- iOS 功能边界与界面交互参考了 [Salvation7/UPCPocket-iOS](https://github.com/Salvation7/UPCPocket-iOS)（仅作思路与边界参考，网络协议、业务状态与本地缓存均按本项目 KMP + SwiftUI 架构独立实现）。
