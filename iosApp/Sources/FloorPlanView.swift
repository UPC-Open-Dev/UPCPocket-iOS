import SwiftUI

struct FloorPlanView: View {
    @Environment(\.horizontalSizeClass) private var widthClass
    @State private var catalog: FloorPlanCatalog? = FloorPlanCatalog.cachedMain()
    @State private var failed = false
    @State private var selection = "a-1"
    @State private var drawing: FloorPlanDrawing?
    @State private var drawingsByKey: [String: FloorPlanDrawing] = [:]
    @State private var drawingGeneration = 0
    @State private var drawingTask: Task<Void, Never>?
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var results: [FloorPlanRoomMatch] = []
    @State private var highlighted: FloorPlanRoomMatch?
    @State private var focusRevision = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        PageScroll(maxWidth: 940) {
            VStack(alignment: .leading, spacing: 16) {
                if let catalog, let sheet = catalog.sheets.first(where: { $0.id == selection }) {
                    controls(catalog, sheet: sheet)
                    if let drawing {
                        FloorPlanCanvas(drawing: drawing, highlighted: highlighted, focusRevision: focusRevision)
                            .id(drawing.id)
                            .frame(height: widthClass == .regular ? 520 : 380)
                    }
                    Text("来源第 \(sheet.sourcePage) 页 · \(sheet.building.title)\(sheet.displayLevel) · 原图图注「\(sheet.level)」")
                        .font(.footnote).foregroundStyle(.secondary)
                    Link("教务处原图 · 卓越教学楼布局", destination: FloorPlanCatalog.officialSource)
                        .font(.subheadline)
                } else if failed {
                    StatePanel(title: "平面图无法读取", detail: "随应用提供的离线图层不可用。", icon: "exclamationmark.circle")
                } else {
                    BusyPanel(title: "正在读取平面图")
                }
            }
        }
        .navigationTitle("卓越楼平面图")
        .task { await loadCatalog() }
    }

    private func controls(_ catalog: FloorPlanCatalog, sheet: FloorPlanSheet) -> some View {
        PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    ForEach(FloorPlanBuilding.allCases) { building in
                        PocketChip(title: building.title, selected: sheet.building == building, expands: true) {
                            guard sheet.building != building else { return }
                            let options = catalog.sheets(for: building)
                            let shared = catalog.shared.sheetIds
                            let target = shared.contains(selection) ? options.first { shared.contains($0.id) } : nil
                            if let next = target ?? options.first { select(next, in: catalog) }
                        }
                    }
                }
                Picker("楼层", selection: Binding(get: { selection }, set: { id in
                    if let next = catalog.sheets.first(where: { $0.id == id }) { select(next, in: catalog) }
                })) {
                    ForEach(catalog.sheets(for: sheet.building)) { Text($0.displayLevel).tag($0.id) }
                }
                .pickerStyle(.menu)
                HStack {
                    TextField("查找房号，例如 B545", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .focused($searchFocused)
                        .onSubmit { search(catalog) }
                    Button("查找") { search(catalog) }
                        .pocketPrimaryButton()
                        .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .onChange(of: query) { _, _ in
                    submittedQuery = ""
                    results = []
                    highlighted = nil
                }

                if !submittedQuery.isEmpty {
                    if results.isEmpty {
                        Text("未找到 \(submittedQuery)。请输入图上完整房号。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if results.count > 1 {
                        ForEach(results) { match in
                            Button {
                                focus(match, in: catalog)
                            } label: {
                                Label("\(match.label) · \(match.location)",
                                      systemImage: highlighted?.id == match.id ? "checkmark.circle.fill" : "mappin")
                            }
                            .pocketSecondaryButton()
                        }
                    } else if let highlighted {
                        Label("\(highlighted.label) · \(highlighted.location)", systemImage: "mappin.circle.fill")
                            .font(.subheadline)
                    }
                }
            }
        }
    }

    private func loadCatalog() async {
        if let catalog {
            if drawing == nil, let first = catalog.sheets.first {
                select(first, in: catalog)
            }
            return
        }
        do {
            let loaded = try await FloorPlanCatalog.loadSharedAsync()
            guard !Task.isCancelled, let first = loaded.sheets.first else { return }
            catalog = loaded
            select(first, in: loaded)
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func select(_ sheet: FloorPlanSheet, in catalog: FloorPlanCatalog, highlight: FloorPlanRoomMatch? = nil) {
        selection = sheet.id
        if highlight == nil {
            submittedQuery = ""
            results = []
        }
        highlighted = highlight
        let shared = catalog.shared.sheetIds.contains(sheet.id)
        let key = shared ? "page-5" : sheet.id
        if drawing?.id == key {
            drawingTask?.cancel()
            return
        }
        if let cached = drawingsByKey[key] {
            drawingTask?.cancel()
            drawing = cached
            return
        }
        drawingTask?.cancel()
        drawingGeneration += 1
        let expectedGeneration = drawingGeneration
        let sheets = shared ? catalog.sheets.filter { catalog.shared.sheetIds.contains($0.id) } : [sheet]
        let size = sheet.size
        let contours = shared ? catalog.shared.contours : (sheet.contours ?? [])
        drawingTask = Task {
            let built = await Task.detached(priority: .userInitiated) {
                FloorPlanDrawing(id: key, size: size, sheets: sheets, contours: contours)
            }.value
            guard !Task.isCancelled, drawingGeneration == expectedGeneration else { return }
            drawingsByKey[key] = built
            drawing = built
        }
    }

    private func search(_ catalog: FloorPlanCatalog) {
        submittedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        results = catalog.search(submittedQuery)
        highlighted = nil
        searchFocused = false
        if results.count == 1, let match = results.first { focus(match, in: catalog) }
    }

    private func focus(_ match: FloorPlanRoomMatch, in catalog: FloorPlanCatalog) {
        guard let sheet = catalog.sheets.first(where: { $0.id == match.sheetID }) else { return }
        select(sheet, in: catalog, highlight: match)
        focusRevision += 1
    }
}

private struct FloorPlanDrawing: Sendable {
    struct Marker: Sendable {
        let id: String
        let label: String
        let path: Path
        let bounds: CGRect

        init(id: String, label: String, path: Path) {
            self.id = id
            self.label = label
            self.path = path
            self.bounds = path.boundingRect
        }
    }

    let id: String
    let size: CGSize
    let floors: Path
    let linework: Path
    let rooms: [Marker]
    let fixtures: [Marker]
    let allMarkers: [Marker]

    init(id: String, size: CGSize, sheets: [FloorPlanSheet], contours: [[FloorPlanPoint]]) {
        self.id = id
        self.size = size
        let areas = sheets.flatMap(\.areas)
        floors = Self.path(areas.filter { $0.kind == .floor }.map(\.points))
        linework = Self.path(contours)
        let builtRooms = sheets.flatMap { sheet in
            sheet.rooms.enumerated().map { index, room in
                Marker(id: "\(sheet.id)#\(index)", label: room.label, path: Self.path([room.points]))
            }
        }
        let builtFixtures = areas.enumerated().compactMap { index, area -> Marker? in
            guard area.kind != .floor else { return nil }
            return Marker(id: "fixture-\(index)", label: area.kind == .stairs ? "楼梯" : "电梯", path: Self.path([area.points]))
        }
        rooms = builtRooms
        fixtures = builtFixtures
        allMarkers = builtRooms + builtFixtures
    }

    private static func path(_ polygons: [[FloorPlanPoint]]) -> Path {
        var path = Path()
        for polygon in polygons {
            path.addLines(polygon.map(\.position))
            path.closeSubpath()
        }
        return path
    }
}

private struct FloorPlanCanvas: View {
    let drawing: FloorPlanDrawing
    let highlighted: FloorPlanRoomMatch?
    let focusRevision: Int
    @Environment(\.appearance) private var appearance
    @State private var zoom: CGFloat = 1
    @State private var center: CGPoint?
    @GestureState private var drag: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        GeometryReader { geometry in
            let viewport = geometry.size
            let fit = min(max(1, viewport.width - 24) / drawing.size.width,
                          max(1, viewport.height - 24) / drawing.size.height)
            let scale = fit * boundedZoom(zoom * magnification)
            let requested = center ?? CGPoint(x: drawing.size.width / 2, y: drawing.size.height / 2)
            let position = clamped(CGPoint(x: requested.x - drag.width / scale, y: requested.y - drag.height / scale),
                                   viewport: viewport, scale: scale)
            Canvas { context, _ in
                draw(context, viewport: viewport, scale: scale, center: position)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 5)
                .updating($drag) { event, state, _ in state = event.translation }
                .onEnded { event in
                    let start = clamped(requested, viewport: viewport, scale: fit * zoom)
                    center = clamped(CGPoint(x: start.x - event.translation.width / (fit * zoom),
                                            y: start.y - event.translation.height / (fit * zoom)),
                                     viewport: viewport, scale: fit * zoom)
                }, including: zoom > 1 ? .all : .none)
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { event, state, _ in state = event.magnification }
                .onEnded { event in zoom = boundedZoom(zoom * event.magnification) })
            .accessibilityLabel(highlighted.map { "平面图，已标记\($0.label)" } ?? "楼层平面图")
            .overlay(alignment: .bottomTrailing) { zoomControls.padding(10) }
        }
        .background(PocketStyle.card, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .onChange(of: focusRevision, initial: true) { _, _ in
            guard let highlighted, let room = drawing.rooms.first(where: { $0.id == highlighted.id }) else { return }
            let bounds = room.path.boundingRect
            center = CGPoint(x: bounds.midX, y: bounds.midY)
            zoom = 2.4
        }
    }

    private var zoomControls: some View {
        HStack(spacing: 0) {
            Button { zoom = boundedZoom(zoom / 1.5) } label: {
                Image(systemName: "minus").frame(width: 44, height: 44)
            }.disabled(zoom <= 1).accessibilityLabel("缩小平面图")
            Button {
                zoom = 1
                center = nil
            } label: {
                Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
            }.accessibilityLabel("复位平面图")
            Button { zoom = boundedZoom(zoom * 1.5) } label: {
                Image(systemName: "plus").frame(width: 44, height: 44)
            }.disabled(zoom >= 8).accessibilityLabel("放大平面图")
        }
        .buttonStyle(.plain)
        .background(PocketStyle.card, in: Capsule())
        .overlay { Capsule().strokeBorder(Color.primary.opacity(0.16)) }
    }

    private func boundedZoom(_ value: CGFloat) -> CGFloat { min(8, max(1, value)) }

    private func clamped(_ point: CGPoint, viewport: CGSize, scale: CGFloat) -> CGPoint {
        let x = min(drawing.size.width / 2, viewport.width / (2 * scale))
        let y = min(drawing.size.height / 2, viewport.height / (2 * scale))
        return CGPoint(x: min(drawing.size.width - x, max(x, point.x)), y: min(drawing.size.height - y, max(y, point.y)))
    }

    private func draw(_ context: GraphicsContext, viewport: CGSize, scale: CGFloat, center: CGPoint) {
        let offset = CGPoint(x: viewport.width / 2 - center.x * scale, y: viewport.height / 2 - center.y * scale)
        var map = context
        map.translateBy(x: offset.x, y: offset.y)
        map.scaleBy(x: scale, y: scale)
        map.fill(drawing.floors, with: .color(.secondary.opacity(0.11)))
        for fixture in drawing.fixtures { map.fill(fixture.path, with: .color(.blue.opacity(0.18))) }
        if let highlighted, let room = drawing.rooms.first(where: { $0.id == highlighted.id }) {
            map.fill(room.path, with: .color(appearance.accent.color.opacity(0.42)))
            map.stroke(room.path, with: .color(appearance.accent.color), lineWidth: 2 / scale)
        }
        map.fill(drawing.linework, with: .color(.primary.opacity(0.72)), style: FillStyle(eoFill: true))

        let viewportRect = CGRect(origin: .zero, size: viewport)
        for marker in drawing.allMarkers {
            let bounds = marker.bounds
            let selected = marker.id == highlighted?.id
            guard selected || (bounds.width * scale >= 34 && bounds.height * scale >= 15) else { continue }
            let location = CGPoint(x: bounds.midX * scale + offset.x, y: bounds.midY * scale + offset.y)
            guard viewportRect.contains(location) else { continue }
            let label = Text(marker.label).font(.system(size: 10, weight: selected ? .bold : .medium))
                .foregroundColor(selected ? appearance.accent.color : .primary)
            let resolved = context.resolve(label)
            if resolved.measure(in: viewport).width <= bounds.width * scale || selected {
                context.draw(resolved, at: location)
            }
        }
    }
}
