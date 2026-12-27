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
    @Environment(\.colorScheme) private var scheme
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
    @State private var showManualFromPage = false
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
                    PocketHeaderPillBar {
                        Button {
                            PocketHaptics.impactLight()
                            showStats = true
                        } label: {
                            Image(systemName: "chart.xyaxis.line")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.90))
                        .accessibilityLabel("统计")

                        Button {
                            PocketHaptics.impactLight()
                            showSettings = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 40, height: 40)
                                .contentShape(Circle())
                        }
                        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.90))
                        .accessibilityLabel("设置")
                    }
                }
                if let issue = model.storageIssue { Text(issue).foregroundStyle(.red) }
                FocusTabTimer(model: model, panel: timerPanel)
                PocketCard {
                    PlannerAgenda(model: model, day: today) { showTodos = true }
                }
                tagsSection
                todaySummarySection(today: today)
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
            .sheet(isPresented: $showManual) { manualEntrySheet(isPresented: $showManual) }
        }
        .sheet(isPresented: $showTagsFromPage) { tagManager(isPresented: $showTagsFromPage) }
        .sheet(isPresented: $showManualFromPage) { manualEntrySheet(isPresented: $showManualFromPage) }
        .onChange(of: model.completedPhase) { _, completed in
            guard let completed, model.timer == nil else { return }
            toastCenter.showStatus(completed == .work ? "专注完成，已保存记录" : "休息结束")
        }
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                PocketSectionLabel("标签")
                Spacer()
                Button("管理") { showTagsFromPage = true }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(appearance.resolvedAccentColor)
            }
            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(model.activeTags) { tag in
                    PocketChip(
                        title: tag.name,
                        selected: model.selectedTagID == tag.id,
                        horizontalPadding: 14
                    ) {
                        model.selectTag(model.selectedTagID == tag.id ? nil : tag.id)
                    }
                }
                Button {
                    PocketHaptics.selection()
                    showTagsFromPage = true
                } label: {
                    Label("新建", systemImage: "plus")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .overlay {
                            Capsule().strokeBorder(Color.primary.opacity(scheme == .dark ? 0.18 : 0.14), lineWidth: 0.8)
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(PocketPressButtonStyle(pressedScale: 0.96))
            }
        }
    }

    private func todaySummarySection(today: String) -> some View {
        let todayRecords = model.records.filter { CampusClock.day($0.finishedAt) == today }
        let todayMinutes = model.focusedMinutes(on: today)
        let weekDays = Set(HomeDateWindow.days(containing: today))
        let weekMinutes = model.records
            .filter { weekDays.contains(CampusClock.day($0.finishedAt)) }
            .reduce(0) { $0 + $1.minutes }
        let sortedToday = todayRecords.sorted { $0.finishedAt > $1.finishedAt }
        return VStack(alignment: .leading, spacing: 12) {
            PocketCard {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 14) {
                        Text("今天").font(.headline)
                        Spacer()
                        Button { showStats = true } label: {
                            Label("统计", systemImage: "chart.xyaxis.line")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(appearance.resolvedAccentColor)
                        }
                        .buttonStyle(.plain)
                        Button { showManualFromPage = true } label: {
                            Label("补录", systemImage: "square.and.pencil")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(appearance.resolvedAccentColor)
                        }
                        .buttonStyle(.plain)
                        .disabled(!model.canEdit)
                    }
                    HStack(alignment: .top, spacing: 12) {
                        summaryMetric("专注时长", value: todayMinutes > 0 ? "\(todayMinutes) 分钟" : "—")
                        summaryMetric("番茄", value: "\(todayRecords.count) 个")
                        summaryMetric("本周", value: weekMinutes > 0 ? "\(weekMinutes) 分钟" : "—")
                    }
                }
            }
            if sortedToday.isEmpty {
                Text("今天还没有记录。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sortedToday) { record in
                    PocketCard(usesGlass: false) {
                        HStack {
                            Text(CampusClock.clockLabel(record.finishedAt))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(record.tagName ?? "未分类")
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text("\(record.minutes) 分钟")
                                .font(.subheadline.monospacedDigit())
                        }
                    }
                }
            }
        }
    }

    private func summaryMetric(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func manualEntrySheet(isPresented: Binding<Bool>) -> some View {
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
                ToolbarItem(placement: .cancellationAction) { Button("取消") { isPresented.wrappedValue = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("补录") {
                        if let minutes = Int(manualMinutes), model.addManualFocus(minutes: minutes, daysBack: daysBack) {
                            isPresented.wrappedValue = false
                        }
                    }.disabled(!(Int(manualMinutes).map { (1...9999).contains($0) } ?? false) || !model.canEdit)
                }
            }
        }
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
                    .foregroundStyle(scheme == .dark ? Color(red: 0.08, green: 0.16, blue: 0.28) : .white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(
                        scheme == .dark ? appearance.resolvedAccentColor : appearance.resolvedSelectionColor,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(PocketPressButtonStyle(pressedScale: 0.98))
            .disabled(!model.canEdit || model.pendingCompletion != nil)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    timerActions
                }
                VStack(spacing: 8) {
                    timerActions
                }
            }
            .disabled(timer == nil || !model.canEdit)
            if let completed = model.completedPhase, timer == nil {
                Text(completed == .work ? "专注完成，已保存记录" : "休息结束")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var timerActions: some View {
        let disabled = model.timer == nil || !model.canEdit
        let pillFill = scheme == .dark ? Color.white.opacity(0.05) : Color.primary.opacity(0.05)
        Button {
            PocketHaptics.selection()
            model.skipFocus(workMinutes: workMinutes, restMinutes: restMinutes)
        } label: {
            Label("跳过", systemImage: "forward.end.fill")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(disabled ? Color.secondary.opacity(0.55) : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(pillFill, in: Capsule())
        }
        .buttonStyle(.plain)
        Button {
            PocketHaptics.selection()
            model.extendFocus()
        } label: {
            Text("+5 分钟")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(disabled ? Color.secondary.opacity(0.55) : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(pillFill, in: Capsule())
        }
        .buttonStyle(.plain)
        Button {
            PocketHaptics.warning()
            if let current = model.timer { phase = current.phase == .work ? .rest : .work }
            model.stopFocus()
        } label: {
            Label("结束", systemImage: "stop.fill")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(disabled ? Color.secondary.opacity(0.55) : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(pillFill, in: Capsule())
        }
        .buttonStyle(.plain)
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
            Circle().stroke(Color.primary.opacity(scheme == .dark ? 0.16 : 0.12), lineWidth: 14)
            if model.timer != nil {
                Circle()
                    .trim(from: 0, to: CGFloat(progress))
                    .stroke(color.gradient, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(PocketMotion.animation(PocketMotion.snappy, reduceMotion: reduceMotion), value: progress)
            }
            VStack(spacing: 6) {
                Text(label).font(.subheadline.weight(.medium)).foregroundStyle(color)
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: 48, weight: .bold).monospacedDigit())
                    .contentTransition(.numericText(countsDown: true))
                Text(tag).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 232, height: 232)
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
