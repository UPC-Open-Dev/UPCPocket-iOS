import CoreLocation
import SwiftUI
import UPCPocketKit

@MainActor
struct CampusMapView: View {
    static var copyrightURL: URL { URL(string: CampusGuideBridge.shared.openStreetMapCopyright)! }
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scenePhase

    let initialRequest: CampusMapRequest?
    @State private var model: CampusNavigationModel
    @State private var locationFeed = CampusLocationFeed()
    @State private var followLocation = false
    @State private var scale: CGFloat = 1
    @State private var mapOffset: CGSize = .zero
    @GestureState private var dragOffset: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    init(preferredCampus: CampusChoice, initialRequest: CampusMapRequest? = nil) {
        self.initialRequest = initialRequest
        _model = State(initialValue: CampusNavigationModel(preferredCampus: preferredCampus))
    }

    var body: some View {
        GeometryReader { geometry in
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("校区", selection: Binding(
                        get: { model.campus },
                        set: { model.selectCampus($0); followLocation = false; locationFeed.stop(); setScale(1) }
                    )) {
                        ForEach(CampusChoice.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    if let data = model.campusData {
                        if let unresolved = model.unresolvedRequest {
                            unresolvedBanner(unresolved)
                        }
                        if geometry.size.width >= 820 && !textSize.isAccessibilitySize {
                            HStack(alignment: .top, spacing: 16) {
                                mapCard(data, height: 430)
                                controlColumn(data).frame(width: min(390, geometry.size.width * 0.41))
                            }
                        } else {
                            if model.isActiveNavigation {
                                guidanceBanner
                            }
                            mapCard(data, height: 295)
                            controlColumn(data, includeBanner: false)
                        }
                    } else if model.didLoad {
                        StatePanel(title: "地图数据无法读取", detail: "请更新或重新安装应用。", icon: "map")
                    } else {
                        BusyPanel(title: "正在载入离线地图")
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .navigationTitle("校园地图")
        .task {
            locationFeed.onFixUpdate = { fix in
                model.updatePosition(fix)
            }
            model.load(initialRequest: initialRequest)
            if let data = model.campusData, let end = model.end?.displayPoint {
                focus(on: end, in: data, size: CGSize(width: 340, height: 280), zoom: 2.2)
            }
        }
        .onChange(of: model.requiresContinuousLocation) { _, active in
            if active {
                followLocation = true
                locationFeed.startContinuous()
            }
        }
        .onChange(of: locationFeed.fix) { _, fix in
            if followLocation, let fix, let data = model.campusData {
                focus(on: fix.point, in: data, size: CGSize(width: 340, height: 280), zoom: max(scale, 2.4))
            }
        }
        .onDisappear { locationFeed.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                locationFeed.stop()
            } else if phase == .active && model.requiresContinuousLocation {
                locationFeed.startContinuous()
            }
        }
    }

    private func unresolvedBanner(_ request: CampusMapRequest) -> some View {
        PocketCard {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 3) {
                    Text("未自动匹配具体楼栋：\(request.displayLabel)")
                        .font(.subheadline.weight(.semibold))
                    Text("可在下方搜索或点击校内建筑设作终点，再规划路线或开始导航。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var guidanceBanner: some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    let turn = model.guidance?.turnKind ?? (model.status == .arrived ? .arrive : .straight)
                    Image(systemName: turn.systemImage)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(model.status == .arrived ? .green : .blue)
                        .frame(width: 38, height: 38)
                        .background((model.status == .arrived ? Color.green : Color.blue).opacity(0.14), in: Circle())

                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.guidance?.headlineText ?? model.notice ?? (model.status == .arrived ? "已到达目的地附近" : "等待精确定位"))
                            .font(.headline)
                        if let guidance = model.guidance {
                            Text("\(guidance.remainingDistanceText) · \(guidance.remainingDurationText)")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else if !locationFeed.statusMessage.isEmpty && model.status == .waitingLocation {
                            Text(locationFeed.statusMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 4)
                }

                HStack(spacing: 10) {
                    if model.status == .navigationNoRoute || model.status == .waitingLocation {
                        Button("重试算路") { model.retryReroute() }
                            .pocketSecondaryButton()
                    }
                    Spacer()
                    Button(model.status == .arrived ? "完成" : "结束导航", role: model.status == .arrived ? nil : .destructive) {
                        followLocation = false
                        model.stopNavigation()
                        locationFeed.stop()
                    }
                    .pocketSecondaryButton(tint: model.status == .arrived ? nil : .red)
                }
            }
        }
    }

    private func controlColumn(_ data: MapCampus, includeBanner: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if includeBanner && model.isActiveNavigation {
                guidanceBanner
            }
            searchCard(data)
        }
    }

    private func mapCard(_ data: MapCampus, height: CGFloat) -> some View {
        PocketCard {
            GeometryReader { mapGeometry in
                CampusMapCanvas(
                    data: data,
                    route: model.route,
                    progressPosition: model.routeProgressPosition,
                    start: model.start,
                    end: model.end,
                    userLocation: locationFeed.fix?.point ?? model.latestFix?.point,
                    headingDegrees: locationFeed.headingDegrees,
                    scale: min(8, max(1, scale * magnification)),
                    offset: CGSize(
                        width: mapOffset.width + dragOffset.width,
                        height: mapOffset.height + dragOffset.height
                    )
                )
                .gesture(DragGesture()
                    .updating($dragOffset) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        followLocation = false
                        mapOffset.width += value.translation.width
                        mapOffset.height += value.translation.height
                    }, including: scale > 1 ? .gesture : .none)
                .simultaneousGesture(MagnifyGesture()
                    .updating($magnification) { value, state, _ in state = value.magnification }
                    .onEnded { value in setScale(scale * value.magnification) })
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        followLocation.toggle()
                        if followLocation {
                            if !model.requiresContinuousLocation {
                                locationFeed.requestSingleFix()
                            }
                            if let pt = locationFeed.fix?.point {
                                focus(on: pt, in: data, size: mapGeometry.size, zoom: max(scale, 2.4))
                            }
                        }
                    } label: {
                        Image(systemName: followLocation ? "location.fill" : "location")
                            .font(.subheadline.weight(.semibold))
                            .padding(9)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    .padding(8)
                    .accessibilityLabel(followLocation ? "取消跟随位置" : "定位并居中")
                }
            }
            .frame(height: height)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Button("缩小") { followLocation = false; setScale(scale / 1.5) }.disabled(scale <= 1)
                    Button("放大") { followLocation = false; setScale(scale * 1.5) }.disabled(scale >= 8)
                    Button("重置地图") { followLocation = false; setScale(1) }.disabled(scale <= 1)
                    if let endPoint = model.end?.displayPoint {
                        Button("看终点") {
                            followLocation = false
                            focus(on: endPoint, in: data, size: CGSize(width: 340, height: height), zoom: 2.4)
                        }
                    }
                }
                .pocketSecondaryButton()
                Text("© OpenStreetMap contributors · ODbL 1.0").font(.caption)
                Link("地图数据来源与许可", destination: Self.copyrightURL).font(.caption)
                Text("离线地图；道路、楼门及现场通行情况仍需核实。古镇口西区路网不足。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func searchCard(_ data: MapCampus) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 10) {
                TextField("搜索地点", text: $model.query, prompt: Text("如图书馆、南教楼、南门"))
                    .textFieldStyle(.roundedBorder)

                ForEach(model.searchResults, id: \.id) { place in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(place.name)
                            if let region = place.region, !region.isEmpty {
                                Text(region).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("起点") {
                            locationFeed.stop()
                            model.choosePlace(place, asStart: true)
                        }
                        Button("终点") {
                            model.choosePlace(place, asStart: false)
                            if let pt = place.displayPoint {
                                focus(on: pt, in: data, size: CGSize(width: 340, height: 280), zoom: 2.2)
                            }
                        }
                    }.font(.subheadline)
                }

                if !model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.searchResults.isEmpty {
                    Text("没有找到地点，请换个关键词。").foregroundStyle(.secondary)
                }

                Divider()
                LabeledContent("起点", value: model.useLocation ? "当前位置" : (model.start?.name ?? "未选择"))
                LabeledContent("终点", value: model.end?.name ?? "未选择")

                Button("使用当前位置作为起点") {
                    model.useCurrentLocationStart()
                    locationFeed.requestSingleFix()
                }
                if model.useLocation && !locationFeed.statusMessage.isEmpty {
                    Text(locationFeed.statusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Picker("出行方式", selection: Binding(
                    get: { model.bike },
                    set: { model.setBike($0) }
                )) {
                    Text("步行").tag(false)
                    Text("骑行").tag(true)
                }
                .pickerStyle(.segmented)
                .disabled(model.isActiveNavigation)

                HStack(spacing: 10) {
                    Button("预览路线") {
                        model.planPreview()
                        if model.route != nil { setScale(1) }
                    }
                    .pocketPrimaryButton()

                    if model.status == .ready {
                        Button("开始导航") {
                            followLocation = true
                            locationFeed.startContinuous()
                            model.startNavigation(currentFix: locationFeed.fix)
                        }
                        .pocketPrimaryButton()
                    }
                }

                if let notice = model.notice, !model.isActiveNavigation {
                    Text(notice).font(.footnote)
                }
                if model.offerWalking {
                    Button("改为步行") { model.setBike(false) }.pocketSecondaryButton()
                }
            }
        }
    }

    private func setScale(_ next: CGFloat) {
        scale = min(8, max(1, next))
        if scale == 1 { mapOffset = .zero }
    }

    private func focus(on target: MapPoint, in data: MapCampus, size: CGSize, zoom: CGFloat) {
        let clampedZoom = min(8, max(1, zoom))
        scale = clampedZoom
        let centerLon = (data.west + data.east) / 2
        let centerLat = (data.south + data.north) / 2
        let longitudeScale = cos(centerLat * .pi / 180)
        let fit = min(
            max(1, size.width) / ((data.east - data.west) * longitudeScale),
            max(1, size.height) / (data.north - data.south)
        ) * 0.95 * clampedZoom
        mapOffset = CGSize(
            width: -(target.lon - centerLon) * longitudeScale * fit,
            height: (target.lat - centerLat) * fit
        )
    }
}
