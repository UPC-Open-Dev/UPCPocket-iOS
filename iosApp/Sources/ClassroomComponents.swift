import SwiftUI

struct ClassroomDaySchedule: Equatable {
    struct Slot: Identifiable, Equatable {
        var id: Int { period }
        let period: Int
        let course: String?
    }

    let weekLabel: String?
    let slots: [Slot]
}

extension ClassroomService {
    func schedule(roomID: String, day: String) async -> Result<ClassroomDaySchedule, PocketIssue> {
        .failure(.closedSource)
    }
}

struct RoomDetailSelection: Identifiable {
    var id: String { room.id }
    let room: AvailableClassroom
    let query: ClassroomFilters
}

struct ClassroomRoomDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    let selection: RoomDetailSelection
    let model: ClassroomModel
    @State private var schedule: LoadPhase<ClassroomDaySchedule> = .loading
    @State private var attempt = 0

    var body: some View {
        NavigationStack {
            PageScroll(maxWidth: 580) {
                VStack(alignment: .leading, spacing: 12) {
                    PocketCard {
                        VStack(spacing: 8) {
                            LabeledContent("教学楼", value: selection.room.building)
                            LabeledContent("容量", value: selection.room.capacity.map { "\($0) 人" } ?? "未知")
                            LabeledContent("日期", value: selection.query.day)
                        }
                    }
                    switch schedule {
                    case .idle, .loading:
                        BusyPanel(title: "读取全天课表")
                    case .failed(let issue):
                        StatePanel(title: issue.title, detail: issue.detail, icon: "calendar",
                                   actionLabel: issue == .closedSource ? nil : "重试") { attempt += 1 }
                    case .ready(let value):
                        PocketCard {
                            VStack(alignment: .leading, spacing: 9) {
                                Text(value.weekLabel ?? "全天课表").font(.headline)
                                ForEach(value.slots) { slot in
                                    LabeledContent("第 \(slot.period) 节", value: slot.course ?? "空闲")
                                        .foregroundStyle(slot.course == nil ? .secondary : .primary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(selection.room.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
        }
        .task(id: attempt) {
            schedule = .loading
            let result = await model.schedule(for: selection.room, on: selection.query.day)
            guard !Task.isCancelled else { return }
            schedule = LoadPhase(result)
        }
    }
}

private struct PeriodFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] { [:] }
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct ClassroomPeriodGrid: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let selected: Set<Int>
    let toggle: (Int) -> Void
    let commit: (Set<Int>) -> Void

    @State private var frames: [Int: CGRect] = [:]
    @State private var anchor: Int?
    @State private var base: Set<Int> = []
    @State private var preview: Set<Int>?
    @State private var scrollGesture = false
    @GestureState private var tracking = false

    var body: some View {
        let columns = typeSize.isAccessibilitySize
            ? [GridItem(.adaptive(minimum: 56), spacing: 6)]
            : Array(repeating: GridItem(.flexible(), spacing: 6), count: 7)
        let activeSet = preview ?? selected
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(1...13, id: \.self) { period in
                let isSelected = activeSet.contains(period)
                let shape = PocketStyle.continuous(12)
                Button {
                    if anchor == nil {
                        PocketHaptics.selection()
                        toggle(period)
                    }
                } label: {
                    Text("\(period)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(isSelected ? (scheme == .dark ? Color.white : appearance.resolvedAccentColor) : Color.primary)
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .background(
                            isSelected
                                ? (scheme == .dark ? appearance.resolvedSelectionColor.opacity(0.68) : appearance.resolvedAccentColor.opacity(0.16))
                                : (scheme == .dark ? Color.white.opacity(0.06) : Color.primary.opacity(0.05)),
                            in: shape
                        )
                        .overlay {
                            if isSelected {
                                shape.strokeBorder(appearance.resolvedAccentColor, lineWidth: 1.4)
                            }
                        }
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("第 \(period) 节")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("classroom.period.\(period)")
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: PeriodFrames.self,
                                               value: [period: proxy.frame(in: .named("classroom.periods"))])
                    }
                }
            }
        }
        .coordinateSpace(name: "classroom.periods")
        .onPreferenceChange(PeriodFrames.self) { frames = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 10, coordinateSpace: .named("classroom.periods"))
                .updating($tracking) { _, state, _ in state = true }
                .onChanged { value in
                    if anchor == nil && !scrollGesture {
                        guard abs(value.translation.width) > abs(value.translation.height),
                              let start = frames.first(where: { $0.value.contains(value.startLocation) })?.key else {
                            scrollGesture = true
                            return
                        }
                        anchor = start
                        base = selected
                    }
                    if let anchor { preview = range(from: base, anchor: anchor, location: value.location) }
                }
                .onEnded { value in
                    if let anchor { commit(range(from: base, anchor: anchor, location: value.location)) }
                    anchor = nil
                    preview = nil
                    scrollGesture = false
                }
        )
        .onChange(of: tracking) { _, active in
            if !active {
                anchor = nil
                preview = nil
                scrollGesture = false
            }
        }
    }

    private func range(from base: Set<Int>, anchor: Int, location: CGPoint) -> Set<Int> {
        let end = frames.min { distance(to: $0.value, from: location) < distance(to: $1.value, from: location) }?.key ?? anchor
        return ClassroomPresentation.dragPeriods(from: base, anchor: anchor, end: end)
    }

    private func distance(to frame: CGRect, from point: CGPoint) -> CGFloat {
        hypot(max(frame.minX - point.x, 0, point.x - frame.maxX),
              max(frame.minY - point.y, 0, point.y - frame.maxY))
    }
}

struct ClassroomRoomGrid: Layout {
    let accessibility: Bool
    private let spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 380
        let metrics = measure(width: width, subviews: subviews)
        return CGSize(width: width, height: metrics.heights.reduce(0, +) + spacing * CGFloat(max(0, metrics.heights.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let metrics = measure(width: bounds.width, subviews: subviews)
        var top = bounds.minY
        for (row, height) in metrics.heights.enumerated() {
            let start = row * metrics.columns
            for index in start..<min(start + metrics.columns, subviews.count) {
                let left = bounds.minX + CGFloat(index - start) * (metrics.width + spacing)
                subviews[index].place(at: CGPoint(x: left, y: top), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: metrics.width, height: height))
            }
            top += height + spacing
        }
    }

    private func measure(width: CGFloat, subviews: Subviews) -> (columns: Int, width: CGFloat, heights: [CGFloat]) {
        let columns = ClassroomPresentation.roomColumns(width: width, accessibility: accessibility)
        let cellWidth = max(0, (width - CGFloat(columns - 1) * spacing) / CGFloat(columns))
        let measured = subviews.map { $0.sizeThatFits(ProposedViewSize(width: cellWidth, height: nil)).height }
        return (columns, cellWidth, ClassroomPresentation.roomRowHeights(measured, columns: columns))
    }
}
