import SwiftUI

struct FocusView: View {
    @Environment(\.appearance) private var appearance
    let model: LocalPlanner
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: FocusPhase = .work
    @AppStorage("focus.workMinutes") private var workMinutes = 25
    @AppStorage("focus.restMinutes") private var restMinutes = 5
    @State private var selectedDate = Date()
    @State private var showTags = false
    @State private var showManual = false
    @State private var tagText = ""
    @State private var editingTag: FocusTag?
    @State private var manualMinutes = "25"
    @State private var daysBack = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            PageScroll {
                VStack(alignment: .leading, spacing: 16) {
                    if let issue = model.storageIssue { Text(issue).foregroundStyle(.red) }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 14) {
                            if let timer = model.timer {
                                let seconds = model.remaining(now: context.date)
                                dial(label: timer.phase.label, seconds: seconds, total: timer.minutes * 60,
                                     color: timer.phase == .work ? appearance.accent.color : .teal)
                                if timer.phase == .work { Text(timer.tagName ?? "未分类").foregroundStyle(.secondary) }
                                HStack {
                                    if timer.pausedSeconds != nil {
                                        Button("继续") { model.resume() }.buttonStyle(.borderedProminent)
                                    } else {
                                        Button("暂停") { model.pause() }.buttonStyle(.borderedProminent)
                                    }
                                    Button("取消计时", role: .destructive) { model.cancel() }.buttonStyle(.bordered)
                                }
                            } else {
                                let seconds = (phase == .work ? workMinutes : restMinutes) * 60
                                dial(label: phase.label, seconds: seconds, total: seconds,
                                     color: phase == .work ? appearance.accent.color : .teal)
                                if let completed = model.completedPhase {
                                    Label(completed == .work ? "专注完成，已保存记录" : "休息结束",
                                          systemImage: "checkmark.circle.fill")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(appearance.accent.color)
                                }
                                Picker("计时类型", selection: $phase) {
                                    ForEach(FocusPhase.allCases, id: \.self) { Text($0.label).tag($0) }
                                }.pickerStyle(.segmented)
                                Stepper("专注时长：\(workMinutes) 分钟", value: $workMinutes, in: 1...180)
                                Stepper("休息时长：\(restMinutes) 分钟", value: $restMinutes, in: 1...180)
                                Button("开始\(phase.label)") {
                                    model.start(phase: phase, minutes: phase == .work ? workMinutes : restMinutes)
                                }.buttonStyle(.borderedProminent).disabled(model.storageIssue != nil)
                            }
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("标签").font(.headline)
                                Spacer()
                                Button("管理") { showTags = true }
                            }
                            Picker("专注标签", selection: Binding(get: { model.selectedTagID }, set: { model.selectTag($0) })) {
                                Text("未分类").tag(Optional<UUID>.none)
                                ForEach(model.activeTags) { tag in Text(tag.name).tag(Optional(tag.id)) }
                            }
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 12) {
                            DatePicker("浏览日程", selection: $selectedDate, displayedComponents: .date)
                            PlannerAgenda(model: model, day: CampusClock.day(selectedDate))
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("专注统计").font(.headline)
                                Spacer()
                                Button("补录") { showManual = true }.disabled(model.storageIssue != nil)
                            }
                            Text("今日 \(model.focusedMinutes(on: CampusClock.day(context.date))) 分钟 · 累计 \(model.records.reduce(0) { $0 + $1.minutes }) 分钟")
                            Text("完成 \(model.records.count) 次专注").foregroundStyle(.secondary)
                        }
                    }
                    PocketCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("专注记录").font(.headline)
                            if model.records.isEmpty {
                                Text("完成一次专注后，记录会显示在这里。").foregroundStyle(.secondary)
                            } else {
                                ForEach(model.records.enumerated().sorted { lhs, rhs in
                                    if lhs.element.finishedAt != rhs.element.finishedAt { return lhs.element.finishedAt > rhs.element.finishedAt }
                                    return lhs.offset > rhs.offset
                                }.map(\.element)) { record in
                                    HStack {
                                        Text("\(CampusClock.day(record.finishedAt)) \(CampusClock.clockLabel(record.finishedAt))")
                                        Spacer()
                                        Text(record.tagName ?? "未分类").foregroundStyle(.secondary)
                                        Text("\(record.minutes) 分钟")
                                    }.font(.subheadline)
                                }
                            }
                        }
                    }
                }
            }
            .onChange(of: context.date) { _, now in model.reconcile(now: now) }
        }
        .sheet(isPresented: $showTags) {
            NavigationStack {
                Form {
                    Section("新建标签") {
                        TextField("标签名", text: $tagText)
                        Button("新建") { if model.createTag(tagText) { tagText = "" } }
                            .disabled(tagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.storageIssue != nil)
                    }
                    Section("管理标签") {
                        ForEach(model.activeTags) { tag in
                            HStack {
                                Text(tag.name)
                                Spacer()
                                Button("改名") { editingTag = tag }.buttonStyle(.borderless)
                                Button("归档", role: .destructive) { model.archiveTag(tag.id) }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
                .navigationTitle("管理标签")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { showTags = false } } }
                .sheet(item: $editingTag) { tag in FocusTagRenameView(model: model, tag: tag) }
            }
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
                        }.disabled(!(Int(manualMinutes).map { (1...9999).contains($0) } ?? false) || model.storageIssue != nil)
                    }
                }
            }
        }
        .navigationTitle("专注")
        .environment(\.calendar, CampusClock.calendar)
        .environment(\.timeZone, CampusClock.timeZone)
        .onAppear { model.reconcile() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { model.reconcile() } }
    }
    private func dial(label: String, seconds: Int, total: Int, color: Color) -> some View {
        let progress = total > 0 ? min(1, max(0, Double(seconds) / Double(total))) : 0
        return ZStack {
            Circle().stroke(color.opacity(0.16), lineWidth: 16)
            Circle()
                .trim(from: 0, to: CGFloat(progress))
                .stroke(color.gradient, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 6) {
                Text(label).font(.headline).foregroundStyle(color)
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: 42, weight: .semibold, design: .rounded).monospacedDigit())
            }
        }
        .frame(width: 210, height: 210)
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
