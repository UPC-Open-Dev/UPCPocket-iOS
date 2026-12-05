# UPCPocket-iOS 协作指引

本文件适用于整个仓库。开始改动前，沿目标路径读取适用的局部 `AGENTS.md` 和任务相关文档。局部指引只记录该目录独有的长期要求。

## 远端协作

1. **任务前同步远端。** 确认本轮的远端和目标分支。用户指定时按指定目标执行，否则使用当前工作分支的上游。运行 `git status --short --branch` 和 `git fetch <远端>`，比较本地与远端提交及拟改文件。本地仅落后时，用 `git merge --ff-only <远端>/<分支>` 快进。遇到分叉或同一文件的远端更新，先整合并保留当前工作树和协作者的改动，再开始编辑。没有上游的新分支从确认的远端基线开始。
2. **任务后提交并推送。** 有实际改动时先完成必要验证，再按路径暂存并检查 `git diff --cached`。只提交本轮相关文件和改动，随后用 `git push` 推送到已确认的远端分支。目标分支受保护时，按仓库的工作分支与 PR 流程交付。若远端先有更新，重新同步、整合和验证后正常推送，保留协作者提交。
3. **确认交付结果。** 推送后刷新远端目标分支，核对本轮提交已包含在分支中。交付说明远端分支、提交号和实跑验证。只读任务、无变更任务以及用户明确要求仅在本地交付的任务，以本轮约定的交付范围为准。

## 按任务查阅

| 任务 | 从这里开始 |
| --- | --- |
| Gradle、依赖、目标和构建 | [README](README.md)、[模块配置](shared/build.gradle.kts)、[版本目录](gradle/libs.versions.toml) |
| KMP 业务、网络、认证或缓存 | [共享实现](shared/src/commonMain/kotlin/com/upcpocket/shared)、[公共测试](shared/src/commonTest)、[Android 原版调查](docs/android-reference.md) |
| SwiftUI 和 iOS 导出 | [App 构建与侧载](iosApp/README.md)、[XcodeGen 配置](iosApp/project.yml)、[Swift 测试](iosApp/Tests)、[iOS 接入契约](docs/ios-integration.md)、[iOS 平台实现](shared/src/iosMain) |
| CI 与产物交付 | [KMP CI 工作流](.github/workflows/kmp-ci.yml)、[框架获取](docs/ios-integration.md#从-github-actions-获取框架)、[IPA 侧载](iosApp/README.md#windows-侧载到-ipad) |

`shared/` 负责可复用的业务、网络、会话和存储逻辑。`iosApp/` 放置 SwiftUI 宿主工程，负责视图和 WebKit 等系统交互。变更共享公开接口、错误或缓存语义时，核对调用方并更新接入契约。Android 参考仓库只读查阅，凭据、业务 Cookie、个人响应以及本机配置留在仓库外。

## Android 与 UPCPocketCore 复用

- 新接入或调整校园模块前，对照 Android 固定版本的入口、请求、认证、数据解析、错误与回退。可移植的既有实现和测试夹具直接复用，记录来源版本和许可。两端用相同的操作路径和业务结果验收。
- 已确认能直接请求的校方服务优先沿用原生请求和业务会话。学校账号统一在设置保存。用户在模块中主动同步时，普通密码登录直接使用已保存的账号。按模块核对登录范围、账号切换与数据归属。校方要求验证码、二次验证或浏览器交互时，用官方页面继续，再接回原业务。
- 优先使用已发布的 [UPCPocketCore](https://github.com/dlam12138/UPCPocketCore) 接口。跨端共享且属于 Core 模块职责的改动同步更新 Core，核对接口、发布工件和许可，并跑 Core 和实际调用方的回归。涉及两个仓库时分别核对远端基线和交付结果。

## 设计与验证

- 涉及界面或使用文档时，用打开离线课表、授权后同步一周、选择校区查教室等典型任务核对入口和结果。让用户能看出缓存缺失、成功空结果、需要登录或请求失败时可以采取的操作。
- KMP 改动按 [Windows 构建与测试](README.md#windows-开发) 运行适用检查。iOS 改动用 macOS CI 核对框架编译与链接、模拟器测试及真机包。调整布局时检查紧凑和宽窗口，App 保持 iPhone/iPad 通用及 iOS 17.0 下限。校园真实环境的验证使用当次已授权的本人账号和数据。
- 纯文档改动检查差异、链接与指令作用域，并以现有配置、源码和调用方核对事实。交付记录实际查阅的依据、已运行的检查及待验证事项。

流程参考 [Agent-Native Delivery](https://github.com/dlam12138/agent-native-delivery/tree/b4b9a7bc0d3fad758db615413ac4884936fc451b/skills/agent-native-delivery)。
