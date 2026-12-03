import SwiftUI
import Observation
import SafariServices

enum CampusServiceRoute {
    case timetable, classrooms, directory, library, campusMap, floorPlan, curriculum, sportsVenue(SportsVenue), power(URL), web(URL)
}

enum ServiceCategory: String, CaseIterable, Identifiable {
    case all = "全部", study = "学习与空间", life = "校园生活", campus = "校务与成长", official = "官方网页"
    var id: String { rawValue }
}

struct CampusService: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let route: CampusServiceRoute
    let category: ServiceCategory
    var isOfficial = false
    var canPin = true
}

@MainActor @Observable
final class ServiceDirectory {
    private static let key = "pinnedCampusServices"
    private let defaults: UserDefaults
    private(set) var pinnedIDs: [String]
    let services: [CampusService]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        services = Self.catalog
        let saved = defaults.stringArray(forKey: Self.key) ?? ["classrooms", "directory", "calendar", "library"]
        var seen: Set<String> = []
        pinnedIDs = saved.map { $0 == "classroomweb" ? "classrooms" : $0 }.filter { seen.insert($0).inserted }
    }

    var pinned: [CampusService] {
        pinnedIDs.compactMap { id in services.first { $0.id == id && $0.canPin } }
    }

    func isPinned(_ service: CampusService) -> Bool { pinnedIDs.contains(service.id) }
    func togglePin(_ service: CampusService) {
        guard services.contains(where: { $0.id == service.id && $0.canPin }) else { return }
        if isPinned(service) { pinnedIDs.removeAll { $0 == service.id } }
        else { pinnedIDs.append(service.id) }
        defaults.set(pinnedIDs, forKey: Self.key)
    }
    func filtered(category: ServiceCategory, query: String) -> [CampusService] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return services.filter { service in
            (category == .all || (category == .official ? service.isOfficial : service.category == category)) &&
            (term.isEmpty || service.title.localizedCaseInsensitiveContains(term) || service.subtitle.localizedCaseInsensitiveContains(term))
        }
    }

    private static func web(_ id: String, _ title: String, _ subtitle: String, _ icon: String, _ category: ServiceCategory, _ address: String) -> CampusService {
        CampusService(id: id, title: title, subtitle: subtitle, icon: icon, tint: .blue,
                      route: .web(URL(string: address)!), category: category, isOfficial: true)
    }
    private static let catalog: [CampusService] = [
        CampusService(id: "classrooms", title: "空闲教室", subtitle: CampusAccess.build.classrooms ? "两校区 · 校园网查询" : "校方查询网页", icon: "door.left.hand.open", tint: .teal, route: .classrooms, category: .study),
        CampusService(id: "campusmap", title: "校园地图", subtitle: "两校区 · 离线步行与骑行路线", icon: "map", tint: .indigo, route: .campusMap, category: .study),
        CampusService(id: "floorplan", title: "卓越楼平面图", subtitle: "古镇口 A、B 栋 · 离线楼层图与房号搜索", icon: "square.split.2x2", tint: .indigo, route: .floorPlan, category: .study),
        CampusService(id: "curriculum", title: "公开培养方案", subtitle: "2025、2026 级 · 专业课程与毕业学分", icon: "book.closed", tint: .indigo, route: .curriculum, category: .study),
        CampusService(id: "directory", title: "校园通讯录", subtitle: "公开办公电话与教师名录", icon: "phone.badge.waveform", tint: .teal, route: .directory, category: .campus),
        CampusService(id: "power", title: "唐岛湾电量", subtitle: "宿舍电量 · 校方查询与本机记录", icon: "bolt.fill", tint: .orange,
                      route: .power(URL(string: "http://dfcz.upc.edu.cn/ShiYou/Default.aspx")!), category: .life),
        web("campuscard", "校园卡", "官方网页 · 学校登录", "creditcard", .life, "https://mb-xyk.upc.edu.cn/berserker-auth/cas/redirect/wislearn?targetUrl=https%3A%2F%2Fmb-xyk.upc.edu.cn%2Fplat%2F%3Fname%3DloginTransit"),
        CampusService(id: "gym", title: SportsVenue.gym.title, subtitle: "学校微信公众号", icon: "sportscourt", tint: .orange, route: .sportsVenue(.gym), category: .life, isOfficial: true, canPin: false),
        CampusService(id: "pool", title: SportsVenue.pool.title, subtitle: "唐岛湾 · 学校微信公众号", icon: "figure.pool.swim", tint: .cyan, route: .sportsVenue(.pool), category: .life, isOfficial: true, canPin: false),
        CampusService(id: "library", title: "图书馆座位预约", subtitle: "唐岛湾图书馆", icon: "books.vertical",
                      tint: .indigo, route: .library, category: .study),
        web("calendar", "校历", "教务处 · 学年安排", "calendar", .study, "https://jwc.upc.edu.cn/603/list.htm"),
        web("academic", "教务系统", "官方网页 · 学校登录", "graduationcap", .campus, "https://jwxt.upc.edu.cn/jsxsd/framework/xsMainV.htmlx"),
        web("scores", "学校成绩网页", "官方教务成绩查询", "chart.bar", .campus, "https://app.upc.edu.cn/site/score/index"),
        web("digital", "数字石大", "学校门户", "square.grid.2x2", .campus, "https://i.upc.edu.cn/"),
        web("jwc", "教务处官网", "教务通知与办事指南", "book", .campus, "https://jwc.upc.edu.cn/"),
        web("schools", "学院官网", "教学科研单位", "building.columns", .campus, "https://www.upc.edu.cn/jxkydw.htm"),
        web("gzkpower", "古镇口电费", "官方查询页 · 可能存在证书问题", "bolt", .life, "https://gzkdf.upc.edu.cn/acmswx/index.aspx"),
        CampusAccess.build.timetable
            ? CampusService(id: "timetableweb", title: "校园课表", subtitle: "校园登录后自动同步", icon: "calendar", tint: .blue, route: .timetable, category: .study)
            : web("timetableweb", "课表网页", "官方周课表", "calendar", .study, CampusAccess.timetableURL.absoluteString),
        web("zhidao", "知到（智慧树）", "学习平台 · 网页登录", "graduationcap", .study, "https://passport.zhihuishu.com/login"),
        web("weizhen", "惟真学堂", "石大专属 · 智慧树", "book", .study, "https://upcwzedu.zhihuishu.com/"),
        web("yuketang", "雨课堂", "学习平台 · 网页版", "graduationcap", .study, "https://www.yuketang.cn/web"),
        web("ketangpai", "课堂派", "学习平台 · 通用入口", "graduationcap", .study, "https://www.ketangpai.com/"),
        web("cloud", "石大云课堂", "学习平台 · 学校登录", "cloud", .study, "https://learn.upc.edu.cn/meol/index.do"),
        web("vpn", "校外访问帮助", "WebVPN 说明", "network", .study, "https://appnic.upc.edu.cn/_s457/2026/0107/c25391a278495/page.psp")
    ]
}

struct ServicesView: View {
    @Environment(\.appearance) private var appearance
    let directory: ServiceDirectory
    let open: (CampusService) -> Void
    @Binding var category: ServiceCategory
    @Binding var query: String

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("搜索服务或网页", text: $query)
                        .accessibilityLabel("搜索服务")
                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background(PocketStyle.card, in: Capsule())
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(ServiceCategory.allCases) { item in
                            PocketChip(title: item.rawValue, selected: category == item) { category = item }
                        }
                    }
                }
                let items = directory.filtered(category: category, query: query)
                if items.isEmpty {
                    StatePanel(title: "没有找到服务", detail: "试试其他关键词或分类。", icon: "magnifyingglass")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12) {
                        ForEach(items) { service in
                            PocketCard {
                                HStack(alignment: .center, spacing: 12) {
                                    Button { open(service) } label: {
                                        HStack(spacing: 12) {
                                            PocketIconBadge(icon: service.icon, tint: service.tint, size: 42)
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(service.title).font(.headline).foregroundStyle(.primary)
                                                Text(service.subtitle).font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer(minLength: 0)
                                        }.contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                    if service.canPin {
                                        Button { directory.togglePin(service) } label: {
                                            Image(systemName: directory.isPinned(service) ? "pin.fill" : "pin")
                                                .frame(width: 44, height: 44)
                                        }
                                        .buttonStyle(.plain)
                                        .foregroundStyle(appearance.accent.color)
                                        .accessibilityLabel("\(directory.isPinned(service) ? "取消置顶" : "置顶")\(service.title)")
                                        .accessibilityAddTraits(directory.isPinned(service) ? .isSelected : [])
                                    }
                                }
                            }
                        }
                    }
                }
                Text("网页由对应网站提供，部分页面可能需要校园网、登录或在 Safari 中打开。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }.navigationTitle("服务广场")
    }
}

@MainActor
final class OfficialBrowserPresenter {
    weak var host: UIViewController?

    func open(_ url: URL) {
        guard let host, host.viewIfLoaded?.window != nil, host.presentedViewController == nil else { return }
        let browser = SFSafariViewController(url: url)
        browser.modalPresentationStyle = .fullScreen
        host.present(browser, animated: true)
    }
}

struct OfficialBrowserAnchor: UIViewControllerRepresentable {
    let presenter: OfficialBrowserPresenter

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.backgroundColor = .clear
        presenter.host = controller
        return controller
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
