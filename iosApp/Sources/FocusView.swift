import SwiftUI

/// Keep the per-second dependency local to the timer, away from the agenda.
struct FocusTabTimer<Panel: View>: View {
    @Environment(\.isTabActive) private var isTabActive
    @Environment(\.scenePhase) private var scenePhase
    let model: LocalPlanner
    let panel: (Date) -> Panel

    var body: some View {
        let active = isTabActive && scenePhase == .active
        Group {
            if model.timer?.deadline != nil {
                // Only the display pauses. The original deadline remains authoritative.
                TimelineView(.animation(minimumInterval: 1, paused: !active)) { context in
                    panel(.now)
                        .onChange(of: context.date) { _, now in
                            if active { model.reconcile(now: now) }
                        }
                }
            } else {
                panel(.now)
            }
        }
        .onChange(of: active, initial: true) { _, visible in
            if visible { model.reconcile() }
        }
    }
}

struct FocusView: View {
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.toastCenter) private var toastCenter
    let model: LocalPlanner
    let clock: CampusDisplayClock
    @AppStorage("focus.nextPhase") private var phase: FocusPhase = .work
    @AppStorage("focus.workMinutes") private var workMinutes = 25
    @AppStorage("focus.restMinutes") private var restMinutes = 5
    @State private var showTodos = false
    @State private var showStats = false
    @State private var showSettings = false
    @State private var showTags = false
    @State private var showTagsFromPage = false
    @State private var showManual = false
    @State private var tagText = ""
    @State private var editingTag: FocusTag?
    @State private var manualMinutes = "25"
    @State private var daysBack = 0

    var body: some View {
        let today = clock.day
        PageScroll(maxWidth: 720, isRootTab: true) {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    CampusPageTitle("专注")
                    Spacer()
                    CampusIconButton(icon: "chart.xyaxis.line", label: "统计") { showStats = true }
                    CampusIconButton(icon: "slider.horizontal.3", label: "设置") { showSettings = true }
                }
                .pocketGlassGroup()
                if let issue = model.storageIssue { Text(issue).foregroundStyle(.red) }
                FocusTabTimer(model: model, panel: timerPanel)
                PocketCard {
                    PlannerAgenda(model: model, day: today) { showTodos = true }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("标签").font(.headline)
                            Spacer()
                            Button("管理") { showTagsFromPage = true }
                        }
                        Picker("专注标签", selection: Binding(get: { model.selectedTagID }, set: { model.selectTag($0) })) {
                            Text("未分类").tag(Optional<UUID>.none)
                            ForEach(model.activeTags) { tag in Text(tag.name).tag(Optional(tag.id)) }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showTodos) {
            PlannerAgendaSheet(planner: model, day: today, initialTodos: true)
        }
        .sheet(isPresented: $showSettings) {
            NavigationStack {
                Form {
                    Picker("计时类型", selection: $phase) {
                        ForEach(FocusPhase.allCases, id: \.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                    Stepper("专注时长：\(workMinutes) 分钟", value: $workMinutes, in: 1...180)
                    Stepper("休息时长：\(restMinutes) 分钟", value: $restMinutes, in: 1...180)
                    Button("管理标签") { showTags = true }
                }
                .navigationTitle("专注设置")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showSettings = false } } }
            }
            .sheet(isPresented: $showTags) { tagManager(isPresented: $showTags) }
        }
        .sheet(isPresented: $showStats) {
            NavigationStack {
                List {
                    Section("专注统计") {
                        Text("今日 \(model.focusedMinutes(on: today)) 分钟 · 累计 \(model.records.reduce(0) { $0 + $1.minutes }) 分钟")
                            .monospacedDigit()
                        Text("完成 \(model.records.count) 次专注")
                            .monospacedDigit()
                        Button("补录") { showManual = true }.disabled(!model.canEdit)
                    }
                    Section("专注记录") {
                        if model.records.isEmpty { Text("完成一次专注后，记录会显示在这里。").foregroundStyle(.secondary) }
                        ForEach(model.records.enumerated().sorted { lhs, rhs in
                            if lhs.element.finishedAt != rhs.element.finishedAt { return lhs.element.finishedAt > rhs.element.finishedAt }
                            return lhs.offset > rhs.offset
                        }.map(\.element)) { record in
                            HStack {
                                Text("\(CampusClock.day(record.finishedAt)) \(CampusClock.clockLabel(record.finishedAt))")
                                    .monospacedDigit()
                                Spacer()
                                Text(record.tagName ?? "未分类").foregroundStyle(.secondary)
                                Text("\(record.minutes) 分钟")
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                if model.canEdit {
                                    Button(role: .destructive) {
                                        deleteFocusRecord(record)
                                    } label: {
                                        Label("删除", systemImage: "trash")
                                    }
                                }
                            }
                            .contextMenu {
                                if model.canEdit {
                                    Button(role: .destructive) {
                                        deleteFocusRecord(record)
                                    } label: {
                                        Label("删除记录", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("专注统计")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showStats = false } } }
                .pocketToastOverlay()
            }
            .sheet(isPresented: $showManual) {
                NavigationStack {
                    Form {
                        Picker("日期", selection: $daysBack) {
                            Text("今天").tag(0); Text("昨天").tag(1); Text("前天").tag(2)
                        }.pickerStyle(.segmented)
                        TextField("分钟（1–9999）", text: $manualMinutes).keyboardType(.numberPad)
                        Text("标签：\(model.selectedTagName ?? "未分类")").foregroundStyle(.secondary)
                    }
                    .navigationTitle("补录专注")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("取消") { showManual = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("补录") {
                                if let minutes = Int(manualMinutes), model.addManualFocus(minutes: minutes, daysBack: daysBack) { showManual = false }
                            }.disabled(!(Int(manualMinutes).map { (1...9999).contains($0) } ?? false) || !model.canEdit)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showTagsFromPage) { tagManager(isPresented: $showTagsFromPage) }
        .onChange(of: model.completedPhase) { _, completed in
            guard let completed, model.timer == nil else { return }
            toastCenter.showStatus(completed == .work ? "专注完成，已保存记录" : "休息结束")
        }
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
    }

    private func timerPanel(now: Date) -> some View {
        VStack(spacing: 16) {
            let timer = model.timer
            let activePhase = timer?.phase ?? phase
            let minutes = timer?.minutes ?? (phase == .work ? workMinutes : restMinutes)
            let seconds = timer == nil ? minutes * 60 : model.remaining(now: now)
            dial(label: timer == nil ? "下一个：\(activePhase.label)" : activePhase.label,
                 seconds: seconds, total: minutes * 60,
                 color: activePhase == .work ? appearance.resolvedAccentColor : .teal,
                 tag: (timer == nil ? model.selectedTagName : timer?.tagName) ?? "未分类")
            Button {
                PocketHaptics.impactLight()
                if let timer {
                    if timer.pausedSeconds != nil { model.resume() } else { model.pause() }
                } else {
                    model.start(phase: phase, minutes: minutes)
                }
            } label: {
                Label(timer == nil ? "开始\(phase.label)" : (timer?.pausedSeconds != nil ? "继续" : "暂停"),
                      systemImage: timer?.pausedSeconds == nil && timer != nil ? "pause.fill" : "play.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 42)
            }
            .pocketPrimaryButton(tint: appearance.resolvedSelectionColor)
            .disabled(!model.canEdit || model.pendingCompletion != nil)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    timerActions
                }
                VStack(spacing: 8) {
                    timerActions
                }
            }
            .pocketSecondaryButton()
            .disabled(timer == nil || !model.canEdit)
            if let completed = model.completedPhase, timer == nil {
                Text(completed == .work ? "专注完成，已保存记录" : "休息结束")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var timerActions: some View {
        Button {
            PocketHaptics.selection()
            model.skipFocus(workMinutes: workMinutes, restMinutes: restMinutes)
        } label: {
            Label("跳过", systemImage: "forward.end.fill")
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
        Button {
            PocketHaptics.selection()
            model.extendFocus()
        } label: {
            Text("+5 分钟")
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
        Button {
            PocketHaptics.warning()
            if let current = model.timer { phase = current.phase == .work ? .rest : .work }
            model.stopFocus()
        } label: {
            Label("结束", systemImage: "stop.fill")
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
        }
    }

    private func deleteFocusRecord(_ record: FocusRecord) {
        guard let deleted = model.deleteFocusRecord(record.id) else { return }
        PocketHaptics.warning()
        toastCenter.showUndo("已删除专注记录", icon: "trash") {
            _ = model.restoreFocusRecord(deleted)
        }
    }

    private func tagManager(isPresented: Binding<Bool>) -> some View {
        NavigationStack {
            Form {
                Section("新建标签") {
                    TextField("标签名", text: $tagText)
                    Button("新建") { if model.createTag(tagText) { tagText = "" } }
                        .disabled(tagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.canEdit)
                }
                Section("管理标签") {
                    ForEach(model.activeTags) { tag in
                        HStack {
                            Text(tag.name)
                            Spacer()
                            Button("改名") { editingTag = tag }.buttonStyle(.borderless)
                            Button("归档", role: .destructive) {
                                let wasSelected = model.selectedTagID == tag.id
                                model.archiveTag(tag.id)
                                toastCenter.showUndo("已归档标签「\(tag.name)」", icon: "archivebox") {
                                    _ = model.unarchiveTag(tag.id, restoreSelection: wasSelected)
                                }
                            }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("管理标签")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { isPresented.wrappedValue = false } } }
            .sheet(item: $editingTag) { tag in FocusTagRenameView(model: model, tag: tag) }
            .pocketToastOverlay()
        }
    }
    private func dial(label: String, seconds: Int, total: Int, color: Color, tag: String) -> some View {
        let progress = total > 0 ? min(1, max(0, Double(seconds) / Double(total))) : 0
        return ZStack {
            Circle().stroke(Color.secondary.opacity(0.35), lineWidth: 14)
            if model.timer != nil {
                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(PocketMotion.animation(PocketMotion.snappy, reduceMotion: reduceMotion), value: progress)
            }
            VStack(spacing: 6) {
                Text(label).font(.headline).foregroundStyle(color)
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: 44, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                Text(tag).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(width: 230, height: 230)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

private struct FocusTagRenameView: View {
    let model: LocalPlanner
    let tag: FocusTag
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var invalid = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("标签名", text: $name)
                if invalid { Text("名称不能为空或与现有标签重复。").foregroundStyle(.red) }
            }
            .navigationTitle("改名")
            .onAppear { name = tag.name }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        if model.renameTag(tag.id, name: name) { dismiss() } else { invalid = true }
                    }
                }
            }
        }
    }
}
