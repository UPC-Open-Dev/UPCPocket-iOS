import Foundation

enum GuideEdition {
    static let currentRelease = ReleaseGuide(
        releaseId: "2.2.4",
        versionLabel: "1.2 · 2.2.4 对齐",
        headline: "2.2.4 对齐更新亮点",
        subtitle: "公开版新增失物招领、课表自建课程、专注记录删除与内置使用说明书",
        highlights: [
            ReleaseHighlight(
                id: "lost_found",
                title: "新增失物招领",
                summary: "无需登录学校账号即可浏览与发布校园寻物、拾物信息（最多 3 张压缩图片），记录保留 7 天。",
                icon: "shippingbox",
                action: GuideAction(label: "去看看", target: .lostFound)
            ),
            ReleaseHighlight(
                id: "custom_timetable",
                title: "课表本机自建课程与组件同步",
                summary: "支持在课表页添加、编辑与删除本机自建课程，并同步展示到桌面课表组件。",
                icon: "calendar",
                action: GuideAction(label: "去课表页", target: .tab(.timetable))
            ),
            ReleaseHighlight(
                id: "curriculum_focus_icons",
                title: "2025 培养方案、专注删除与图标去重",
                summary: "补齐 2025 级电子信息材料培养方案（共 317 条），支持专注记录删除撤销并去重服务图标。",
                icon: "books.vertical",
                action: GuideAction(label: "去服务页", target: .tab(.services))
            ),
            ReleaseHighlight(
                id: "guide_manual",
                title: "首次引导与内置使用说明书",
                summary: "首次安装可一步配置常用校区与外观风格；更新亮点与可搜索说明书收进「关于」。",
                icon: "book.pages"
            ),
        ]
    )

    static let onboardingWelcomeHighlights: [OnboardingPoint] = [
        OnboardingPoint(
            id: "offline_docs",
            title: "免登录校园工具与公开资料",
            subtitle: "无需学校账号即可使用失物招领，并离线查阅 317 条培养方案、校历、通讯录与学习平台。",
            icon: "books.vertical"
        ),
        OnboardingPoint(
            id: "local_tools",
            title: "本机课表、待办与专注",
            subtitle: "支持 V3 课表导入、自建课程、个人日程、一次性提醒与番茄钟。",
            icon: "timer"
        ),
        OnboardingPoint(
            id: "privacy_boundary",
            title: "隐私与公开边界",
            subtitle: "当前公开构建已停用校内在线接口与定位权限；失物招领连接独立免登录社区服务。",
            icon: "lock.shield"
        ),
    ]

    static let onboardingReadySummary = "常用校区与外观材质已即时生效，后续可在「首页 → 设置」随时调整。"
    static let onboardingAccountHint = "当前公开版已停用校内在线认证接口，无需保存学校账号即可直接使用全部公开与本机功能。"
    static let showAccountShortcut = false

    static let manualCategories: [GuideCategory] = [
        GuideCategory(
            id: "quickstart",
            title: "快速上手",
            subtitle: "安装、公开版范围与常用校区",
            icon: "graduationcap.fill",
            entries: [
                GuideEntry(
                    id: "install_upgrade",
                    title: "安装与覆盖升级",
                    summary: "支持 iOS / iPadOS 17.0 及以上，使用个人 Apple 账号签名侧载。",
                    steps: [
                        "从 GitHub Actions 的 Artifacts 下载 UPCPocket-unsigned.ipa。",
                        "使用 Sideloadly 或 AltStore Classic 按个人签名安装到 iPhone 或 iPad。",
                        "需要重看新手引导或更新亮点时，前往「设置 → 关于 UPC Pocket → 使用指南」。",
                    ],
                    note: "重新签名覆盖安装时保持相同 Bundle ID 可保留本机数据。",
                    keywords: "安装 升级 侧载 Sideloadly AltStore iOS iPad",
                    action: GuideAction(label: "打开关于页", target: .about)
                ),
                GuideEntry(
                    id: "preferred_campus",
                    title: "设置常用校区",
                    summary: "统一控制服务页与空闲教室的默认校区范围。",
                    steps: [
                        "进入首页右上角「设置 → 校园 → 常用校区」。",
                        "在唐岛湾与古镇口之间选择默认校区，更改立即生效。",
                    ],
                    keywords: "校区 唐岛湾 古镇口 默认",
                    action: GuideAction(label: "打开设置", target: .settings)
                ),
            ]
        ),
        GuideCategory(
            id: "home_appearance",
            title: "首页与外观",
            subtitle: "模块管理、液态玻璃与自定义背景",
            icon: "paintpalette",
            entries: [
                GuideEntry(
                    id: "ui_styles",
                    title: "切换表面样式与配色",
                    summary: "支持液态玻璃与质感表面、浅深模式、取色卡与自定义背景。",
                    steps: [
                        "进入「设置 → 应用 → 外观」。",
                        "选择「液态玻璃」或「质感」，并按需切换显示模式、强调色与字体大小。",
                        "可通过系统 PhotosPicker 选取全局或校园卡背景图并调节可见度。",
                    ],
                    note: "开启系统「减弱透明度」时自动切换为高对比实色样式。",
                    keywords: "外观 主题 液态玻璃 质感 深色 浅色 背景 字体",
                    action: GuideAction(label: "打开外观设置", target: .appearance)
                ),
                GuideEntry(
                    id: "home_modules",
                    title: "管理首页模块与纪念日",
                    summary: "自定义首页卡片显隐、排序、节日诗词与纪念日。",
                    steps: [
                        "进入「设置 → 应用 → 首页设置」。",
                        "控制今日日程、校园账户、常用服务、教学周四个模块的显示与顺序。",
                        "设置时段横幅、自定义座右铭或纪念日正/倒计时。",
                    ],
                    keywords: "首页 排序 隐藏 座右铭 诗词 纪念日 教学周 遮罩",
                    action: GuideAction(label: "打开首页设置", target: .homeSettings)
                ),
            ]
        ),
        GuideCategory(
            id: "study_life_local",
            title: "课表、待办与专注",
            subtitle: "V3 导入、自建课程、提醒与番茄钟",
            icon: "calendar",
            entries: [
                GuideEntry(
                    id: "timetable_local",
                    title: "导入 V3 课表与自建课程",
                    summary: "离线查看已有课表缓存、导入 V3 文件，并支持添加本机自建课程。",
                    steps: [
                        "打开底部「课表 → 导入课表」，选择 UTF-8 V3 文件或粘贴文本，预览后确认写入。",
                        "在周网格或日列表中添加本机自建课程，冲突时段会自动合组并保留各自详情。",
                        "自建课程会同步出现在桌面课表小组件中。",
                    ],
                    note: "公开构建不包含学校在线课表同步接口；导入失败时会保留原有课表。",
                    keywords: "课表 导入 V3 自建课程 离线 冲突 组件",
                    action: GuideAction(label: "去课表页", target: .tab(.timetable))
                ),
                GuideEntry(
                    id: "todo_focus",
                    title: "日程待办与专注记录",
                    summary: "本机日程、待办排序、一次性提醒以及番茄钟记录删除撤销。",
                    steps: [
                        "在首页或课表打开「个人日程与待办」，可按日期、重要度或手动顺序整理待办。",
                        "在底部「专注」开始番茄钟，后台结束时可接收系统通知提醒。",
                        "在专注记录列表中可删除单条记录，误删后可立即撤销恢复。",
                    ],
                    keywords: "待办 日程 提醒 排序 专注 番茄钟 删除 撤销 统计",
                    action: GuideAction(label: "去专注页", target: .tab(.focus))
                ),
            ]
        ),
        GuideCategory(
            id: "public_study",
            title: "公开与学习资料",
            subtitle: "免登录培养方案、校历与学习平台",
            icon: "books.vertical",
            entries: [
                GuideEntry(
                    id: "curriculum",
                    title: "公开培养方案",
                    summary: "离线查阅 2023–2026 级共 317 个专业条目与毕业学分要求。",
                    steps: [
                        "进入「服务 → 学习与空间 → 公开培养方案」。",
                        "按年级、学院、专业查阅课程目录与通识选修要求，含 2025 级电子信息材料。",
                        "选定目标方案后，可与本机已有加密成绩快照联动估算分类学分进度。",
                    ],
                    keywords: "培养方案 学分 课程 毕业要求 电子信息材料 2025",
                    action: GuideAction(label: "打开培养方案", target: .curriculum)
                ),
                GuideEntry(
                    id: "calendar_platforms",
                    title: "原生校历与学习平台",
                    summary: "离线查阅 2026–2027 学年校历，集中打开公开学习平台。",
                    steps: [
                        "在「服务 → 校历」或首页「教学周」查看官方周次、关键节点与作息。",
                        "在「服务 → 学习平台」打开知到、惟真学堂、雨课堂与课堂派入口。",
                    ],
                    keywords: "校历 教学周 学习平台 知到 惟真 雨课堂 课堂派",
                    action: GuideAction(label: "打开校历", target: .academicCalendar)
                ),
            ]
        ),
        GuideCategory(
            id: "tools_campus",
            title: "校园工具与边界",
            subtitle: "失物招领、通讯录、古镇口教学楼平面图与闭源说明",
            icon: "building.2",
            entries: [
                GuideEntry(
                    id: "lost_found",
                    title: "失物招领",
                    summary: "免登录查看与发布寻物、拾物信息（支持 0–3 张去位置信息图片），记录自动保留 7 天。",
                    steps: [
                        "进入「服务 → 校园生活 → 失物招领」，按寻物或招领、校区与分类筛选，也可搜索物品或地点。",
                        "点击右上角「+」发布寻物或招领信息（招领可仅填暂存/领取地点而免留联系方式），图片将自动压缩并移除拍摄位置。",
                        "在「我发布的」可随时标记已找回/已归还或删除；发现异常内容可提交举报。",
                    ],
                    note: "独立社区服务不读取学校账号或 Cookie，本机管理凭证不受换号或删号影响；请勿公开证件号等敏感信息。",
                    keywords: "失物招领 寻物 拾物 丢东西 捡到 校园卡 7天",
                    action: GuideAction(label: "打开失物招领", target: .lostFound)
                ),
                GuideEntry(
                    id: "directory",
                    title: "校园通讯录与教师名录",
                    summary: "离线检索 124 个公开办公窗口与 1,860 位教师资料。",
                    steps: [
                        "在「服务 → 校园通讯录」按校区、单位或号码检索办公窗口。",
                        "切换至「教师名录」按学院、姓名或拼音查询。",
                    ],
                    keywords: "通讯录 教师 拼音 电话 东营 唐岛湾 古镇口",
                    action: GuideAction(label: "打开通讯录", target: .directory)
                ),
                GuideEntry(
                    id: "closed_source_floorplan",
                    title: "古镇口教学楼平面图与在线接口",
                    summary: "说明公开版保留的占位入口与已闭源模块边界。",
                    steps: [
                        "「服务 → 学习与空间 → 古镇口教学楼平面图」支持以「古镇口教学楼」「卓越楼」「惟实楼」「C2」关键词检索。",
                        "公开版已按安全要求抽离 CAS 认证、校园地图、古镇口教学楼平面图数据及校内在线查询接口。",
                    ],
                    keywords: "古镇口教学楼 卓越楼 惟实楼 C2 平面图 闭源 公开版",
                    action: GuideAction(label: "去服务页", target: .tab(.services))
                ),
            ]
        ),
        GuideCategory(
            id: "widgets_faq",
            title: "桌面组件与常见问题",
            subtitle: "六组 WidgetKit 组件与本机脱敏诊断",
            icon: "square.grid.2x2",
            entries: [
                GuideEntry(
                    id: "widgets",
                    title: "添加桌面与锁屏小组件",
                    summary: "覆盖今日、今明、本周课表、校园卡、电量与待办六组小组件。",
                    steps: [
                        "长按桌面空白处添加 UPC Pocket 小组件。",
                        "在「设置 → 桌面与锁屏小组件」查看支持尺寸、快照状态与手动同步入口。",
                    ],
                    note: "无 App Group 授权侧载时会跳过容器写入。",
                    keywords: "组件 小组件 锁屏 今明 本周 校园卡 电量 待办 AppGroup",
                    action: GuideAction(label: "打开组件设置", target: .widgets)
                ),
                GuideEntry(
                    id: "diagnostics_faq",
                    title: "本机脱敏诊断与隐私说明",
                    summary: "默认关闭的固定状态码诊断，便于排查问题且不采集敏感数据。",
                    steps: [
                        "前往「设置 → 关于 UPC Pocket → 本机脱敏诊断」按需开启记录。",
                        "记录仅含固定枚举操作码、耗时与计数（24 小时 / 1 MiB），不含账号、Cookie、URL 或正文。",
                        "可预览或导出文本报告；关闭开关或变更账号时立即清空。",
                    ],
                    keywords: "诊断 报告 隐私 导出 问题 反馈",
                    action: GuideAction(label: "打开关于页", target: .about)
                ),
            ]
        ),
    ]
}
