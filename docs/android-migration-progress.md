# Android 功能迁移到 iOS

功能和数据以 [UPCPocket Android](https://github.com/dlam12138/UPCPocket/tree/e4a54fa8c7d72d8b0c8ca2f222432b85a7bfadeb) 为参考。iOS 继续使用 SwiftUI 和 KMP，支持 iPhone、iPad 与 iOS/iPadOS 17.0 及以上。

| 功能 | iOS 实现 |
| --- | --- |
| 教师名录 | 在「服务 → 校园通讯录 → 教师名录」按学院、姓名、拼音、部门或职称检索。随包包含 18 个学院入口和 1,860 条教师资料，提供学院名录和已有教师主页链接。 |
| 卓越楼平面图 | 在「服务 → 学习与空间」离线切换 A、B 栋的 10 个矢量图层、缩放和拖动。用完整房号定位，多个匹配可逐一选择。A 栋三层与 B 栋五层共享教务处第 5 页线稿，未核实的楼层使用原图图注。 |
| 体育馆与游泳馆 | 在「服务 → 校园生活」看对应的微信菜单、复制公众号名并尝试打开微信。预约过程由学校公众号完成。 |

## 数据来源

- `FacultyData.json` 合并 [Android 教师名录索引与分片](https://github.com/dlam12138/UPCPocket/tree/e4a54fa8c7d72d8b0c8ca2f222432b85a7bfadeb/feature/directory/src/main/assets/faculty)，保留公开姓名、检索字段、院系、职称及学校官网链接。资料核对日期沿用上游数据。应用内只搜索随包资料。
- `ZhuoyueFloorA.json`、`ZhuoyueFloorB.json` 和 `ZhuoyueFloorPage5.json` 来自 [Android 平面图资源](https://github.com/dlam12138/UPCPocket/tree/e4a54fa8c7d72d8b0c8ca2f222432b85a7bfadeb/feature/floorplan/src/main/assets/zhuoyue-floor-plans)，可查阅[教务处原图](https://jwc.upc.edu.cn/2026/0830/c23036a498711/page.htm)。图上成组打印的房号按明确标出的编号检索。
- 场馆菜单与公众号参考 [Android 使用手册](https://github.com/dlam12138/UPCPocket/blob/e4a54fa8c7d72d8b0c8ca2f222432b85a7bfadeb/docs/USER-GUIDE.md#体育馆和游泳馆预约)。
- 上游许可保存在 [DirectoryLicense.txt](../iosApp/Sources/DirectoryLicense.txt)，同时作为 App 资源随包分发。

## 后续迁移

- [团队 PR #1](https://github.com/UPC-Open-Dev/UPCPocket-iOS/pull/1) 持有 V3 文件和剪贴板导入、待办提醒、校园课表试点及唐岛湾图书馆试点。在线功能以实际获批范围和真机验收结果为准。
- 公开培养方案、首页定制与 WidgetKit 需继续对照 Android 的数据和交互。查成绩、教务、校园卡、古镇口选座、石光和 e 站通需要逐项确认认证来源、会话归属与测试环境。

## 试装核对

开启飞行模式，搜索「薄迎春」并切换到控制学院，确认教师条目仍可查。打开卓越楼平面图搜索 `B545`，确认定位到 B 栋五层，切换到共用线稿的 A 栋三层并试用缩放。恢复网络后，从场馆引导打开微信，核对公众号名称和菜单。

## 公开培养方案

「服务 → 学习与空间 → 公开培养方案」离线浏览 Android 的 [2025、2026 级数据快照](https://github.com/dlam12138/UPCPocket/tree/ce564b460f7e662c41a5ba3a1a816b02310ecbf6/feature/curriculum/src/main/assets/curriculum)。可跨年级查专业、按学院筛选、看毕业学分和课程明细、查通识选修；官方原文需要联网。第二课堂及实践的重叠统计不重复加到毕业学分。不接入个人成绩、个人执行计划或进度追踪。
