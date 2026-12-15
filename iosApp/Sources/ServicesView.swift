import SwiftUI
import UPCPocketKit
import Observation
import SafariServices

enum CampusServiceRoute {
    case classrooms, directory, campusMap, floorPlan, curriculum, academicCalendar, sportsVenue(SportsVenue), library, power(CampusChoice), web(URL)
    case grades, eStation, learningPlatforms, jwxtExams, shiguang
    case cardBalance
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

struct ServiceSection: Identifiable {
    let category: ServiceCategory
    let items: [CampusService]
    var id: ServiceCategory { category }
}

@MainActor @Observable
final class ServiceDirectory {
    private static let key = "pinnedCampusServices"
    private static let platformIDs = [["zhidao", "weizhen"], ["yuketang"], ["ketangpai"], ["cloud", "vpn"]]
    private static let learningPlatformIDs = Set(platformIDs.joined())
    private let defaults: UserDefaults
    private(set) var pinnedIDs: [String]
    let services: [CampusService]
    let learningPlatforms: [[CampusService]]
    let defaultSections: [ServiceSection]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let catalog = Self.catalog
        services = catalog
        learningPlatforms = Self.platformIDs.map { group in
            group.compactMap { id in catalog.first { $0.id == id } }
        }.filter { !$0.isEmpty }
        defaultSections = Self.buildSections(from: catalog.filter { !Self.learningPlatformIDs.contains($0.id) })
        pinnedIDs = defaults.stringArray(forKey: Self.key) ?? ["classrooms", "directory", "calendar", "library"]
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
            guard !Self.learningPlatformIDs.contains(service.id),
                  category == .all || (category == .official ? service.isOfficial : !service.isOfficial && service.category == category)
            else { return false }
            if term.isEmpty || matches(service, term: term) { return true }
            if case .learningPlatforms = service.route {
                return learningPlatforms.joined().contains { matches($0, term: term) }
            }
            return false
        }
    }

    func sections(category: ServiceCategory, query: String) -> [ServiceSection] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if term.isEmpty {
            if category == .all { return defaultSections }
            return defaultSections.filter { $0.category == category }
        }
        return Self.buildSections(from: filtered(category: category, query: term))
    }

    private static func buildSections(from items: [CampusService]) -> [ServiceSection] {
        let grouped = Dictionary(grouping: items) { $0.isOfficial ? .official : $0.category }
        return [ServiceCategory.study, .life, .campus, .official].compactMap { group in
            guard let rows = grouped[group], !rows.isEmpty else { return nil }
            return ServiceSection(category: group, items: rows)
        }
    }

    private func matches(_ service: CampusService, term: String) -> Bool {
        [service.title, service.subtitle, service.category.rawValue].contains {
            $0.localizedCaseInsensitiveContains(term)
        }
    }

    private static func web(_ id: String, _ title: String, _ subtitle: String, _ icon: String, _ category: ServiceCategory, _ address: String) -> CampusService? {
        guard let url = URL(string: address), url.scheme == "https", url.host != nil else { return nil }
        return CampusService(id: id, title: title, subtitle: subtitle, icon: icon, tint: .blue,
                             route: .web(url), category: category, isOfficial: true)
    }
    private static let catalog: [CampusService] = ([
        CampusService(id: "learning-platforms", title: "学习平台", subtitle: "公开网页入口", icon: "graduationcap",
                      tint: .blue, route: .learningPlatforms, category: .study),
        CampusService(id: "classrooms", title: "空闲教室", subtitle: (EditionViews.online ? "按日期与节次 · 两校区" : "唐岛湾与古镇口 · 在线查询已闭源"), icon: "door.left.hand.open", tint: .teal, route: .classrooms, category: .study),
        CampusService(id: "library", title: "图书馆座位预约", subtitle: (EditionViews.online ? "唐岛湾、古镇口东区、求是馆" : "唐岛湾、古镇口东区、求是馆 · 在线预约已闭源"),
                      icon: "book", tint: .blue, route: .library, category: .study),
        CampusService(id: "curriculum", title: "公开培养方案", subtitle: "免登录查阅各专业课程目录与学分", icon: "book.closed", tint: .indigo, route: .curriculum, category: .study),
        CampusService(id: "grades", title: "成绩与学分", subtitle: (EditionViews.online ? "成绩查询 · 教务同步、学分与绩点" : "本机成绩、学分与绩点"), icon: "chart.line.uptrend.xyaxis", tint: .blue, route: .grades, category: .study),
        CampusService(id: "floorplan", title: "卓越楼平面图", subtitle: (EditionViews.online ? "古镇口 · 离线楼层图与房号搜索" : "古镇口 · 平面图数据已闭源"), icon: "map", tint: .indigo, route: .floorPlan, category: .study),
        CampusService(id: "academic", title: "教务系统", subtitle: (EditionViews.online ? "考试、成绩、培养方案与教务查询" : "考试与教务在线查询已闭源"), icon: "calendar", tint: .blue, route: .jwxtExams, category: .study),
        CampusService(id: "campusmap", title: "校园地图", subtitle: (EditionViews.online ? "两校区 · 离线步行与骑行路线" : "两校区 · 地图数据已闭源"), icon: "map", tint: .indigo, route: .campusMap, category: .campus),
        CampusService(id: "directory", title: "校园通讯录", subtitle: "公开办公电话与教师名录", icon: "phone.badge.waveform", tint: .teal, route: .directory, category: .campus),
        CampusService(id: "power", title: "宿舍电量", subtitle: (EditionViews.online ? "唐岛湾电量实时查询与本机记录" : "本机读数与充值估算"), icon: "bolt.fill", tint: .orange,
                      route: .power(.tangdaowan), category: .life),
        CampusService(id: "campuscard", title: "校园卡", subtitle: (EditionViews.online ? "实时余额 · 历史趋势" : "离线余额与历史趋势"), icon: "creditcard", tint: .blue,
                      route: .cardBalance, category: .life),
        CampusService(id: "calendar", title: "校历", subtitle: "2026–2027 学年 · 离线校历", icon: "calendar", tint: .blue, route: .academicCalendar, category: .study),
        web("calendar-official", "教务处校历列表", "教务处官网", "calendar", .study, CampusGuideBridge.shared.academicCalendar),
        web("digital", "数字石大", "学校门户", "square.grid.2x2", .campus, CampusGuideBridge.shared.digitalCampus),
        CampusService(id: "estation", title: "e站通", subtitle: (EditionViews.online ? "公开办事事项与指南" : "办事指南与个人办件接口已闭源"), icon: "doc.text", tint: .blue, route: .eStation, category: .campus),
        web("jwc", "教务处官网", "教务通知与办事指南", "book", .campus, CampusGuideBridge.shared.academicAffairs),
        web("schools", "学院官网", "教学科研单位", "building.columns", .campus, CampusGuideBridge.shared.schoolDirectory),
        CampusService(id: "gzkpower", title: "古镇口电费", subtitle: (EditionViews.online ? "西区本科生 · 楼栋、楼层与房间查询" : "西区本科生 · 在线查询已闭源"), icon: "bolt", tint: .orange,
                      route: .power(.guzhenkou), category: .life),
        web("zhidao", "知到（智慧树）", "学习平台 · 网页登录", "graduationcap", .study, CampusGuideBridge.shared.zhidao),
        web("weizhen", "惟真学堂", "石大专属 · 智慧树", "book", .study, CampusGuideBridge.shared.weizhen),
        web("yuketang", "雨课堂", "学习平台 · 网页版", "graduationcap", .study, CampusGuideBridge.shared.yuketang),
        web("ketangpai", "课堂派", "学习平台 · 通用入口", "graduationcap", .study, CampusGuideBridge.shared.ketangpai),
        web("cloud", "石大云课堂", "学习平台 · 学校登录", "cloud", .study, CampusGuideBridge.shared.cloudClassroom),
        web("vpn", "校外访问帮助", "WebVPN 说明", "network", .study, CampusGuideBridge.shared.webVpnHelp)
    ] as [CampusService?]).compactMap { $0 } + EditionViews.extraServices
}

private struct ServiceHeaderVisibility: ViewModifier {
    @Environment(\.isTabActive) private var active
    @Environment(\.isTabVisible) private var visible
    @State private var height: CGFloat = 0
    let searchFocused: FocusState<Bool>.Binding
    let onSearchFocusChange: (Bool) -> Void

    func body(content: Content) -> some View {
        // The native editor exposes accessibility nodes even at zero opacity.
        // Keep the list viewport stable while the editor is offscreen.
        Group {
            if visible {
                content.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { height = $0 }
            } else {
                Color.clear.frame(height: height)
            }
        }
        .onChange(of: active) { _, active in
            if !active {
                searchFocused.wrappedValue = false
                onSearchFocusChange(false)
            }
        }
        .onChange(of: searchFocused.wrappedValue, initial: true) { _, focused in
            onSearchFocusChange(focused && active)
        }
    }
}

struct ServicesView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @FocusState private var searchFocused: Bool
    let directory: ServiceDirectory
    let open: (CampusService) -> Void
    @Bindable var filter: ServicesFilterState
    var onSearchFocusChange: (Bool) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 0) {
            header
                .frame(maxWidth: 800)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .modifier(ServiceHeaderVisibility(
                    searchFocused: $searchFocused,
                    onSearchFocusChange: onSearchFocusChange
                ))
            PageScroll(maxWidth: 800, isRootTab: true) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ServiceFilterLayout(spacing: 8) {
                        ForEach(ServiceCategory.allCases) { item in
                            filterButton(item)
                        }
                    }
                    .pocketGlassGroup()
                    let sections = (filter.category == .all && filter.query.isEmpty)
                        ? directory.defaultSections
                        : directory.sections(category: filter.category, query: filter.query)
                    if sections.isEmpty {
                        StatePanel(title: "没有匹配的服务", detail: "换个关键词，或切回全部。", icon: "magnifyingglass",
                                   actionLabel: filter.query.isEmpty ? nil : "清除搜索") { filter.query = "" }
                    } else {
                        ForEach(sections) { section in
                            serviceGroup(section.category, items: section.items)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                CampusPageTitle("校园服务").fixedSize()
                searchField.frame(minWidth: 136)
            }
            VStack(alignment: .leading, spacing: 8) {
                CampusPageTitle("校园服务")
                searchField
            }
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索服务", text: $filter.query)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .accessibilityLabel("搜索服务")
            if !filter.query.isEmpty {
                Button {
                    filter.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityLabel("清除搜索")
                .padding(.trailing, -8)
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .modifier(PocketSurface(shape: Capsule(), role: .control, fallback: .card, interactive: true, usesGlass: true))
    }

    private func filterButton(_ item: ServiceCategory) -> some View {
        let selected = filter.category == item
        let accent = appearance.resolvedAccentColor
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let shape = RoundedRectangle(cornerRadius: 14)
        let chipTint: Color? = if transparent {
            selected ? accent.opacity(scheme == .dark ? 0.34 : 0.24) : nil
        } else {
            selected ? accent.opacity(scheme == .dark ? 0.24 : 0.16) : PocketStyle.card
        }
        return Button {
            PocketHaptics.selection()
            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                filter.category = item
            }
            searchFocused = false
        } label: {
            Text(item.rawValue)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(selected ? accent : Color.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 42)
                .modifier(PocketSurface(
                    shape: shape,
                    role: .control,
                    tint: chipTint,
                    interactive: true,
                    usesGlass: true,
                    showsBorder: false
                ))
                .overlay {
                    if transparent {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    selected ? accent.opacity(0.75) : Color.white.opacity(scheme == .dark ? 0.36 : 0.84),
                                    Color.white.opacity(scheme == .dark ? 0.08 : 0.16),
                                    (selected ? accent : Color.primary).opacity(selected ? 0.40 : 0.10),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: selected ? 1.0 : 0.85
                        )
                    } else {
                        shape.strokeBorder(
                            selected ? accent.opacity(0.60) : Color.primary.opacity(0.10),
                            lineWidth: selected ? 1.0 : 0.75
                        )
                    }
                }
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.96))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func serviceGroup(_ group: ServiceCategory, items: [CampusService]) -> some View {
        Section {
            LazyVStack(spacing: 8) {
                ForEach(items) { service in
                    CampusServiceRow(service: service, directory: directory) {
                        searchFocused = false
                        open(service)
                    }
                }
            }
        } header: {
            Text(group.rawValue).font(.headline).foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
        }
    }
}

struct LearningPlatformsView: View {
    let directory: ServiceDirectory
    let open: (CampusService) -> Void

    var body: some View {
        PageScroll(maxWidth: 800) {
            VStack(spacing: 16) {
                ForEach(directory.learningPlatforms, id: \.first?.id) { group in
                    VStack(spacing: 8) {
                        ForEach(group) { service in
                            CampusServiceRow(service: service, directory: directory) { open(service) }
                        }
                    }
                }
            }
        }
        .navigationTitle("学习平台")
    }
}

private struct CampusServiceRow: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var textSize
    let service: CampusService
    let directory: ServiceDirectory
    let open: () -> Void

    var body: some View {
        let pinned = directory.isPinned(service)
        let accent = appearance.resolvedAccentColor
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let shape = RoundedRectangle(cornerRadius: 22)
        HStack(spacing: 6) {
            Button {
                PocketHaptics.impactLight()
                open()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: service.icon)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(accent)
                        .frame(width: 40, height: 40)
                        .background(accent.opacity(0.12), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(service.title).font(.headline).foregroundStyle(.primary)
                        Text(service.subtitle).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(textSize.isAccessibilitySize ? nil : 1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12)
                .padding(.vertical, 9)
                .frame(minHeight: 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(PocketPressButtonStyle(pressedScale: 0.985))
            .accessibilityLabel(service.title)
            .accessibilityHint(service.subtitle)
            if service.canPin {
                Button {
                    PocketHaptics.selection()
                    directory.togglePin(service)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(pinned ? accent : Color.secondary)
                        .frame(width: 44, height: 44)
                        .background(
                            pinned
                                ? accent.opacity(transparent ? 0.22 : 0.14)
                                : Color.primary.opacity(scheme == .dark ? 0.08 : 0.06),
                            in: Circle()
                        )
                        .overlay {
                            Circle().strokeBorder(
                                pinned ? accent.opacity(0.42) : Color.primary.opacity(scheme == .dark ? 0.16 : 0.10),
                                lineWidth: 0.75
                            )
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(PocketPressButtonStyle(pressedScale: 0.92))
                .accessibilityLabel("\(pinned ? "取消置顶" : "置顶")\(service.title)")
                .accessibilityAddTraits(pinned ? .isSelected : [])
            }
        }
        .padding(.trailing, 8)
        .modifier(PocketSurface(shape: shape, role: .card, fallback: .card, usesGlass: false))
        .shadow(
            color: .black.opacity(scheme == .dark ? 0.14 : 0.04),
            radius: 4,
            x: 0,
            y: 1
        )
    }
}

private struct ServiceFilterLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(for: subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(for: subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }

    private func frames(for subviews: Subviews, width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        return subviews.map { subview in
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0 && x + size.width > width {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            let frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
            return frame
        }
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
    let onFirstAppearance: () -> Void

    final class Controller: UIViewController {
        var onFirstAppearance: (() -> Void)?
        private var didAppear = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard !didAppear else { return }
            didAppear = true
            let action = onFirstAppearance
            onFirstAppearance = nil
            Task(priority: .utility) { action?() }
        }
    }

    func makeUIViewController(context: Context) -> Controller {
        let controller = Controller()
        controller.view.backgroundColor = .clear
        controller.onFirstAppearance = onFirstAppearance
        presenter.host = controller
        return controller
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}
}
