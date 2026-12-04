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

- [团队 PR #1](https://github.com/UPC-Open-Dev/UPCPocket-iOS/pull/1) 继续跟进校园功能和唐岛湾图书馆的独立试点。在线功能以实际获批范围和真机验收结果为准。
- 首页定制与 WidgetKit 需继续对照 Android 的数据和交互。查成绩、教务、校园卡、古镇口选座、石光和 e 站通需要逐项确认认证来源、会话归属与测试环境。

## 试装核对

开启飞行模式，搜索「薄迎春」并切换到控制学院，确认教师条目仍可查。打开卓越楼平面图搜索 `B545`，确认定位到 B 栋五层，切换到共用线稿的 A 栋三层并试用缩放。恢复网络后，从场馆引导打开微信，核对公众号名称和菜单。

## 公开培养方案

「服务 → 学习与空间 → 公开培养方案」离线浏览 Android 的 [2024、2025、2026 级数据快照](https://github.com/dlam12138/UPCPocket/tree/115212b1db21e46baba1edc57d92f5f2e745af41/feature/curriculum/src/main/assets/curriculum)。可跨年级查专业、按学院筛选、看毕业学分和课程明细、查通识选修；2024、2025 级为学校汇编，2026 级为部分学院分册，荟萃学院理科实验班提供官网入口。官方原文需要联网，覆盖范围及冲突以随包资料和学校原文为准。第二课堂及实践的重叠统计不重复加到毕业学分。不接入个人成绩、个人执行计划或进度追踪。


## 离线课表导入与本地提醒

- 课表 → 导入课表：读取 V3 UTF-8 文件或用户主动粘贴的文本，KMP 校验完整教学周、日期和课程节次，预览确认后按学期原子写入 App 沙盒。失败不替换旧课表。本机导入与校园课表分开，可在课表来源中切换。网络会话、校园缓存和空闲教室不变。格式与事务参考上游 [ADR 009](https://github.com/dlam12138/UPCPocket/blob/ce564b460f7e662c41a5ba3a1a816b02310ecbf6/docs/adr/009-web-semester-timetable-import.md)。
- 在原有日程与待办编辑器设置一次性提醒；使用 iOS 本地通知，保留已有事项和专注数据。改时、完成或删除会清理旧通知，重新打开 App 时根据本机事项恢复尚未触发的提醒。既往时间不重发。参考 Android 的 [待办提醒调度](https://github.com/dlam12138/UPCPocket/blob/ce564b460f7e662c41a5ba3a1a816b02310ecbf6/feature/todo/src/main/kotlin/com/upcpocket/app/todo/reminder/TodoReminderPlanner.kt)，并沿用 [团队 PR #1](https://github.com/UPC-Open-Dev/UPCPocket-iOS/pull/1) 中用于 #17 验收的 iOS 文件/粘贴入口和通知系统交互，未移入其分支历史或其他功能。
- 真机回归：分别导入文件和粘贴，确认坏文件不覆盖、断网重启可切周；切回校园课表，确认仍能登录和同步；检查待办锁屏提醒、改时及完成后取消，再验证离线培养方案和原空闲教室入口。
