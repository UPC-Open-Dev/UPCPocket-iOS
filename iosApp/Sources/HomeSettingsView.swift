import SwiftUI

struct HomeSettingsView: View {
    @Environment(\.homePreferences) private var prefs
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.toastCenter) private var toastCenter

    @State private var customMottoDraft = ""

    var body: some View {
        PageScroll(maxWidth: 680) {
            VStack(alignment: .leading, spacing: 14) {
                headerBannerAndMottoCard
                anniversaryEntryCard
                moduleLayoutCard
                reorderSettingCard
            }
        }
        .navigationTitle("首页设置")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            customMottoDraft = prefs.customMotto
        }
        .onDisappear {
            let normalized = HomeMottoHelper.normalize(customMottoDraft)
            if normalized != prefs.customMotto {
                prefs.customMotto = normalized
            }
        }
    }

    private var headerBannerAndMottoCard: some View {
        @Bindable var model = prefs
        let accent = appearance.resolvedAccentColor
        let normalizedDraft = HomeMottoHelper.normalize(customMottoDraft)
        let hasUnsaved = normalizedDraft != prefs.customMotto

        return PocketCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionHeader("首页头图", icon: "photo.artframe", color: accent)

                Toggle(isOn: $model.heroBannerEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("时段横幅").font(.subheadline.weight(.semibold))
                        Text(appearance.hasCustomBackground
                             ? "当前已启用全局背景图，首页会自动隐藏校园插画横幅"
                             : "显示随校区和早晚时段变化的校园头图")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(accent)

                Divider()

                Toggle(isOn: Binding(
                    get: { prefs.mottoEnabled },
                    set: { value in
                        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                            prefs.mottoEnabled = value
                        }
                        PocketHaptics.selection()
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("座右铭").font(.subheadline.weight(.semibold))
                        Text("在首页问候语下方展示每日诗句或自定义文案")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .tint(accent)

                if prefs.mottoEnabled {
                    VStack(alignment: .leading, spacing: 10) {
                        Picker("座右铭来源", selection: Binding(
                            get: { prefs.mottoMode },
                            set: { mode in
                                PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                    prefs.mottoMode = mode
                                }
                            }
                        )) {
                            ForEach(HomeMottoMode.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)

                        if prefs.mottoMode == .custom {
                            HStack(spacing: 8) {
                                TextField("输入自定义座右铭", text: Binding(
                                    get: { customMottoDraft },
                                    set: { customMottoDraft = HomeMottoHelper.sanitizeDraft($0) }
                                ), axis: .vertical)
                                .lineLimit(1...2)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.05), in: PocketStyle.continuous(PocketStyle.Radius.control))
                                .onSubmit { saveCustomMotto() }

                                if !customMottoDraft.isEmpty {
                                    Button {
                                        customMottoDraft = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .foregroundStyle(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("清空座右铭")
                                }

                                Button("保存", action: saveCustomMotto)
                                    .pocketPrimaryButton()
                                    .disabled(!hasUnsaved)
                            }
                            HStack {
                                Text(hasUnsaved ? "有未保存修改" : (prefs.customMotto.isEmpty ? "留空时首页不显示" : "已保存"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(customMottoDraft.count)/\(HomeMottoHelper.maxLength)")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        } else {
                            Text("点按首页诗句可切换下一首。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 2)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private var anniversaryEntryCard: some View {
        let today = CampusClock.day(.now)
        let activeLine = prefs.anniversaryLine(forDay: today)
        let subtitle: String = if let activeLine {
            "\(activeLine.title) · \(activeLine.countText)"
        } else if !prefs.anniversary.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            "已配置（当前未在首页显示）"
        } else {
            "设置要显示的纪念日与正/倒计时方式"
        }

        return PocketCard {
            NavigationLink {
                HomeAnniversarySettingsView()
            } label: {
                HStack(spacing: 12) {
                    PocketIconBadge(icon: "calendar.badge.plus", tint: appearance.resolvedAccentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("首页纪念日").font(.headline).foregroundStyle(.primary)
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.forward").foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var moduleLayoutCard: some View {
        let accent = appearance.resolvedAccentColor
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    sectionHeader("首页模块", icon: "square.stack.3d.up", color: accent)
                    Spacer()
                    Button("恢复默认") {
                        let oldOrder = prefs.moduleOrder
                        let oldHidden = prefs.hiddenModules
                        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                            prefs.resetModuleLayout()
                        }
                        PocketHaptics.success()
                        toastCenter.showUndo("已恢复首页默认模块", icon: "arrow.counterclockwise") {
                            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                prefs.moduleOrder = oldOrder
                                prefs.hiddenModules = oldHidden
                            }
                        }
                    }
                    .font(.subheadline)
                }

                Text("隐藏只影响首页展示，不会删除已置顶服务、课程缓存或本机待办数据。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(Array(prefs.moduleOrder.enumerated()), id: \.element) { index, module in
                    if index > 0 { Divider() }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 10) {
                            PocketIconBadge(icon: module.icon, tint: accent, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(module.label).font(.subheadline.weight(.semibold))
                                Text(module.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        HStack(spacing: 4) {
                            Button {
                                PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                    prefs.moveModule(module, offset: -1)
                                }
                                PocketHaptics.selection()
                            } label: {
                                Image(systemName: "chevron.up")
                                    .frame(width: 30, height: 30)
                            }
                            .pocketSecondaryButton()
                            .disabled(index == 0)
                            .accessibilityLabel("上移\(module.label)")

                            Button {
                                PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                    prefs.moveModule(module, offset: 1)
                                }
                                PocketHaptics.selection()
                            } label: {
                                Image(systemName: "chevron.down")
                                    .frame(width: 30, height: 30)
                            }
                            .pocketSecondaryButton()
                            .disabled(index == prefs.moduleOrder.count - 1)
                            .accessibilityLabel("下移\(module.label)")
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { prefs.isModuleVisible(module) },
                                set: { visible in
                                    PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                        prefs.setModuleVisible(module, visible: visible)
                                    }
                                    PocketHaptics.selection()
                                }
                            ))
                            .labelsHidden()
                            .tint(accent)
                            .accessibilityLabel("显示\(module.label)")
                        }
                    }
                }
            }
        }
    }

    private var reorderSettingCard: some View {
        @Bindable var model = prefs
        return PocketCard {
            Toggle(isOn: $model.moduleReorderEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许在首页直接调整顺序").font(.subheadline.weight(.semibold))
                    Text("开启后，首页顶部栏将显示排序开关，可长按拖动或点按箭头重排模块")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .tint(appearance.resolvedAccentColor)
        }
    }

    private func saveCustomMotto() {
        let normalized = HomeMottoHelper.normalize(customMottoDraft)
        customMottoDraft = normalized
        prefs.customMotto = normalized
        PocketHaptics.success()
    }

    private func sectionHeader(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color, size: 32)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }
}

struct HomeAnniversarySettingsView: View {
    @Environment(\.homePreferences) private var prefs
    @Environment(\.appearance) private var appearance
    @Environment(\.dismiss) private var dismiss

    @State private var initialized = false
    @State private var title = ""
    @State private var selectedDate = Date()
    @State private var mode: HomeAnniversaryMode = .countDown
    @State private var textSize: HomeAnniversaryTextSize = .standard
    @State private var visible = false

    private var trimmedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var draftSettings: HomeAnniversarySettings {
        HomeAnniversarySettings(
            title: trimmedTitle,
            day: CampusClock.day(selectedDate),
            mode: mode,
            visible: visible,
            textSize: textSize
        )
    }

    private var previewLine: HomeAnniversaryLine? {
        HomeAnniversaryCalculator.line(
            settings: HomeAnniversarySettings(
                title: trimmedTitle.isEmpty ? "纪念日示例" : trimmedTitle,
                day: CampusClock.day(selectedDate),
                mode: mode,
                visible: true
            ),
            todayDay: CampusClock.day(.now)
        )
    }

    var body: some View {
        PageScroll(maxWidth: 680) {
            VStack(alignment: .leading, spacing: 14) {
                if let previewLine {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("首页展示预览").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            HomeAnniversaryBadge(line: previewLine, size: textSize)
                            if !visible {
                                Text("当前未开启「显示在首页」，保存后暂不会在首页出现。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                PocketCard {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("标题").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            TextField("如：入学纪念日 / 期末周", text: $title)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.primary.opacity(0.05), in: PocketStyle.continuous(PocketStyle.Radius.control))
                        }

                        DatePicker(
                            "日期",
                            selection: $selectedDate,
                            displayedComponents: [.date]
                        )
                        .environment(\.calendar, CampusClock.calendar)
                        .environment(\.timeZone, CampusClock.timeZone)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("计时方式").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Picker("计时方式", selection: $mode) {
                                ForEach(HomeAnniversaryMode.allCases) { Text($0.label).tag($0) }
                            }
                            .pickerStyle(.segmented)
                        }

                        Picker("纪念日字号", selection: $textSize) {
                            ForEach(HomeAnniversaryTextSize.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)

                        Button {
                            visible.toggle()
                            PocketHaptics.selection()
                        } label: {
                            HStack(spacing: PocketStyle.Space.xs) {
                                Image(systemName: visible ? "checkmark.square.fill" : "square")
                                    .font(.title3)
                                    .foregroundStyle(visible ? appearance.resolvedAccentColor : .secondary)
                                Text("保存后在首页显示")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("保存后在首页显示")
                        .accessibilityAddTraits(visible ? .isSelected : [])
                    }
                }

                Button {
                    prefs.anniversary = draftSettings
                    PocketHaptics.success()
                    dismiss()
                } label: {
                    Text("保存")
                        .frame(maxWidth: .infinity)
                }
                .pocketPrimaryButton()
                .disabled(trimmedTitle.isEmpty)

                if prefs.anniversary.day != nil || !prefs.anniversary.title.isEmpty {
                    Button("清空纪念日", role: .destructive) {
                        prefs.anniversary = HomeAnniversarySettings()
                        PocketHaptics.selection()
                        dismiss()
                    }
                    .pocketSecondaryButton(tint: .red)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle("首页纪念日")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !initialized else { return }
            let current = prefs.anniversary
            title = current.title
            if let day = current.day, let date = CampusClock.date(day) {
                selectedDate = date
            }
            mode = current.mode
            textSize = current.textSize
            visible = current.visible
            initialized = true
        }
    }
}


struct HomeAnniversaryBadge: View {
    @Environment(\.appearance) private var appearance
    let line: HomeAnniversaryLine
    let size: HomeAnniversaryTextSize

    var body: some View {
        Text("\(line.title) · \(line.countText)")
            .font(size.font.weight(.semibold).monospacedDigit())
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(appearance.resolvedSelectionColor, in: Capsule())
            .accessibilityElement(children: .combine)
    }
}
