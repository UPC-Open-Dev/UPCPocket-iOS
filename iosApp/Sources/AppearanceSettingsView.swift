import CoreTransferable
import PhotosUI
import UniformTypeIdentifiers
import SwiftUI
import UIKit

// The picker owns its URL only until the transfer closure returns.
final class PickedBackground: Transferable, Sendable {
    let url: URL

    init(copying source: URL, directory: URL = CustomBackgroundStore.importDirectory) throws {
        let target = directory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        do {
            // Protect even a partially transferred photo if the process is interrupted.
            guard FileManager.default.createFile(atPath: target.path, contents: nil,
                                                 attributes: [.protectionKey: FileProtectionType.complete]) else {
                throw CustomBackgroundError.saveFailed
            }
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: target)
            defer { try? output.close() }
            while let chunk = try input.read(upToCount: 1024 * 1024), !chunk.isEmpty {
                try Task.checkCancellation()
                try output.write(contentsOf: chunk)
            }
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        url = target
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try PickedBackground(copying: received.file)
        }
    }
}

struct AppearanceSettingsView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.appearance) private var appearance
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    @State private var pickedGlobalItem: PhotosPickerItem?
    @State private var pickedCardItem: PhotosPickerItem?
    @State private var pickerReadError: String?
    @State private var cardPickerReadError: String?
    @State private var hexInput = ""
    @State private var hexValidationError: String?

    var body: some View {
        PageScroll(maxWidth: 680) {
            VStack(alignment: .leading, spacing: 14) {
                previewCard
                displayAndSurfaceCard
                accentColorCard
                customBackgroundCard
                timetablePaletteCard
            }
        }
        .navigationTitle("外观")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            hexInput = appearance.customAccentHex
        }
        .onChange(of: appearance.customAccentHex) { _, updated in
            if hexValidationError == nil {
                hexInput = updated
            }
        }
        .onChange(of: pickedGlobalItem) { _, item in
            guard let item else { return }
            pickerReadError = nil
            Task {
                defer { pickedGlobalItem = nil }
                do {
                    if let photo = try await item.loadTransferable(type: PickedBackground.self) {
                        guard !Task.isCancelled else { return }
                        await appearance.importBackground(.file(photo.url), slot: .global)
                        withExtendedLifetime(photo) {}
                        if appearance.backgroundError == nil {
                            PocketHaptics.success()
                        } else {
                            PocketHaptics.warning()
                        }
                    } else {
                        pickerReadError = "无法读取所选图片，请换一张重试"
                        PocketHaptics.warning()
                    }
                } catch {
                    pickerReadError = "无法读取所选图片，请换一张重试"
                    PocketHaptics.warning()
                }
            }
        }
        .onChange(of: pickedCardItem) { _, item in
            guard let item else { return }
            cardPickerReadError = nil
            Task {
                defer { pickedCardItem = nil }
                do {
                    if let photo = try await item.loadTransferable(type: PickedBackground.self) {
                        guard !Task.isCancelled else { return }
                        await appearance.importBackground(.file(photo.url), slot: .campusCard)
                        withExtendedLifetime(photo) {}
                        if appearance.cardBackgroundError == nil {
                            PocketHaptics.success()
                        } else {
                            PocketHaptics.warning()
                        }
                    } else {
                        cardPickerReadError = "无法读取所选图片，请换一张重试"
                        PocketHaptics.warning()
                    }
                } catch {
                    cardPickerReadError = "无法读取所选图片，请换一张重试"
                    PocketHaptics.warning()
                }
            }
        }
    }

    private var previewCard: some View {
        let accent = appearance.resolvedAccentColor
        let transparent = appearance.surface.usesTransparency(reduceTransparency: reduceTransparency)
        let tintShape = PocketStyle.continuous(PocketStyle.Radius.card)
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(
                colors: [
                    accent.opacity(scheme == .dark ? 0.55 : 0.42),
                    Color.cyan.opacity(scheme == .dark ? 0.35 : 0.28),
                    Color.indigo.opacity(scheme == .dark ? 0.48 : 0.34),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let bg = appearance.customBackgroundImage {
                GeometryReader { proxy in
                    Image(uiImage: bg)
                        .resizable()
                        .scaledToFill()
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .clipped()
                        .opacity(appearance.customBackgroundOpacity)
                }
                .overlay {
                    (scheme == .dark ? Color.black : PocketStyle.background).opacity(transparent ? 0.20 : 0.42)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(accent).frame(width: 10, height: 10)
                    Text("实时预览")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(scheme == .dark || appearance.hasCustomBackground ? .white : .primary)
                    Spacer()
                    Text(appearance.surface.title)
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .modifier(PocketSurface(shape: Capsule(), role: .control, tint: accent.opacity(transparent ? 0.22 : 0.14), usesGlass: true))
                        .foregroundStyle(accent)
                }
                HStack(spacing: 10) {
                    PocketIconBadge(icon: "sparkles", tint: accent, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("UPC Pocket").font(.subheadline.weight(.semibold))
                        Text(transparent ? "通透折射玻璃卡片与按键" : "实色清晰卡片与质感按键")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    CampusIconButton(icon: "gearshape", label: "预览图标按键") {}
                        .allowsHitTesting(false)
                }
                .padding(12)
                .modifier(PocketSurface(shape: PocketStyle.continuous(PocketStyle.Radius.control), role: .card, fallback: .card, usesGlass: true))

                HStack(spacing: 8) {
                    Button("主按钮") {}
                        .pocketPrimaryButton()
                    Button("次按钮") {}
                        .pocketSecondaryButton()
                }
                .allowsHitTesting(false)
            }
            .padding(12)
        }
        .frame(minHeight: 168)
        .clipShape(tintShape)
        .fontDesign(appearance.fontFamily.fontDesign)
        .overlay { tintShape.strokeBorder(Color.primary.opacity(0.08)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("外观效果实时预览")
    }

    private var displayAndSurfaceCard: some View {
        @Bindable var settings = appearance
        return PocketCard {
            VStack(alignment: .leading, spacing: 14) {
                sectionTitle("显示模式", icon: "circle.lefthalf.filled", color: appearance.resolvedAccentColor)
                Picker("显示模式", selection: $settings.mode) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Divider()

                sectionTitle("字体风格", icon: "textformat", color: appearance.resolvedAccentColor)
                Picker("字体风格", selection: $settings.fontFamily) {
                    ForEach(AppearanceFontFamily.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("默认使用系统衬线字体（宋体），可随时切换为系统默认字体；不额外增加安装包体积。")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()

                sectionTitle("字体大小", icon: "textformat.size", color: appearance.resolvedAccentColor)
                Picker("字体大小", selection: $settings.textSize) {
                    ForEach(AppearanceTextSize.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text("系统辅助功能大字号始终保留。")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()

                sectionTitle("表面样式", icon: "square.on.square", color: appearance.resolvedAccentColor)
                Picker("表面样式", selection: $settings.surface) {
                    ForEach(AppearanceSurface.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)

                Text(appearance.surface.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if reduceTransparency && appearance.surface == .glass {
                    Text("已按系统「减弱透明度」辅助设置自动使用实色卡片背景。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var accentColorCard: some View {
        let colorPickerBinding = Binding<Color>(
            get: { AppearanceAccentHelper.rawColor(hex: appearance.customAccentHex) },
            set: { newColor in
                if let hex = AppearanceAccentHelper.hexString(from: newColor) {
                    appearance.customAccentHex = hex
                    hexInput = hex
                    hexValidationError = nil
                }
            }
        )
        return PocketCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    sectionTitle("强调色", icon: "paintpalette", color: appearance.resolvedAccentColor)
                    Spacer()
                    if appearance.accent == .custom {
                        Text(appearance.customAccentHex)
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(appearance.resolvedAccentColor)
                    }
                }

                PocketUniformGrid(mode: .adaptive(minimum: typeSize.isAccessibilitySize ? 140 : 86), spacing: 10) {
                    ForEach(AppearanceAccent.allCases) { item in
                        let selected = appearance.accent == item
                        let previewColor = item == .custom
                            ? AppearanceAccentHelper.adaptiveAccentColor(hex: appearance.customAccentHex)
                            : item.color
                        Button {
                            PocketHaptics.selection()
                            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                appearance.accent = item
                            }
                        } label: {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle()
                                        .fill(previewColor)
                                        .frame(width: 32, height: 32)
                                    if item == .custom {
                                        Circle()
                                            .strokeBorder(.white.opacity(0.65), lineWidth: 1.5)
                                            .frame(width: 24, height: 24)
                                    }
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                    }
                                }
                                Text(item.title)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .font(.caption.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? appearance.resolvedAccentColor : .secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .padding(.vertical, 8)
                            .background(
                                selected ? previewColor.opacity(0.12) : Color.clear,
                                in: PocketStyle.continuous(PocketStyle.Radius.control)
                            )
                            .overlay {
                                PocketStyle.continuous(PocketStyle.Radius.control)
                                    .strokeBorder(selected ? previewColor.opacity(0.50) : Color.primary.opacity(0.06))
                            }
                        }
                        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.95))
                        .accessibilityLabel("强调色 \(item.title)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                if appearance.accent == .custom {
                    Divider()
                    VStack(alignment: .leading, spacing: 12) {
                        ColorPicker("自定义强调色", selection: colorPickerBinding, supportsOpacity: false)
                            .font(.subheadline.weight(.medium))

                        HStack(spacing: 8) {
                            TextField("#1A73E8", text: $hexInput)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .font(.body.monospaced())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.primary.opacity(0.05), in: PocketStyle.continuous(PocketStyle.Radius.control))
                                .onSubmit(applyHexInput)
                            Button("应用", action: applyHexInput)
                                .pocketPrimaryButton()
                        }
                        if let hexValidationError {
                            Text(hexValidationError)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("快捷色卡")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 6), spacing: 8) {
                                ForEach(AppearanceAccentHelper.curatedHexes, id: \.self) { hex in
                                    swatchDot(hex: hex)
                                }
                            }
                        }

                        if !appearance.extractedBackgroundHexes.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("从背景图取色")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    ForEach(appearance.extractedBackgroundHexes, id: \.self) { hex in
                                        swatchDot(hex: hex)
                                    }
                                }
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func swatchDot(hex: String) -> some View {
        let selected = appearance.customAccentHex.caseInsensitiveCompare(hex) == .orderedSame
        let color = AppearanceAccentHelper.rawColor(hex: hex)
        return Button {
            PocketHaptics.selection()
            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                appearance.customAccentHex = hex
                hexInput = hex
                hexValidationError = nil
            }
        } label: {
            ZStack {
                Circle()
                    .fill(color)
                    .frame(width: 30, height: 30)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 34, height: 34)
            .overlay {
                Circle()
                    .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.15), lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(PocketPressButtonStyle(pressedScale: 0.92))
        .accessibilityLabel("色卡 \(hex)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func applyHexInput() {
        guard let normalized = AppearanceAccentHelper.normalizeHex(hexInput) else {
            hexValidationError = "请输入 6 位色值，例如 #1A73E8"
            PocketHaptics.warning()
            return
        }
        hexValidationError = nil
        hexInput = normalized
        PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
            appearance.customAccentHex = normalized
        }
        PocketHaptics.success()
    }

    private var customBackgroundCard: some View {
        @Bindable var settings = appearance
        return PocketCard {
            VStack(alignment: .leading, spacing: 16) {
                sectionTitle("自定义背景", icon: "photo.on.rectangle", color: appearance.resolvedAccentColor)

                backgroundSlotSection(
                    title: "全局背景",
                    subtitle: "作用于全应用页面底图（启用后首页将自动隐藏插画头图，仅通过系统相册选取）",
                    badgeTitle: "已启用全局背景",
                    image: appearance.customBackgroundImage,
                    isImporting: appearance.isImportingBackground || pickedGlobalItem != nil,
                    opacity: $settings.customBackgroundOpacity,
                    errorMessage: pickerReadError ?? appearance.backgroundError,
                    pickerItem: $pickedGlobalItem,
                    clearAction: {
                        pickerReadError = nil
                        Task { await appearance.clearBackground(slot: .global) }
                    }
                )

                Divider()

                backgroundSlotSection(
                    title: "校园卡背景",
                    subtitle: "作用于校园卡余额主卡片内部背景",
                    badgeTitle: "已启用校园卡背景",
                    image: appearance.customCardBackgroundImage,
                    isImporting: appearance.isImportingCardBackground || pickedCardItem != nil,
                    opacity: $settings.customCardBackgroundOpacity,
                    errorMessage: cardPickerReadError ?? appearance.cardBackgroundError,
                    pickerItem: $pickedCardItem,
                    clearAction: {
                        cardPickerReadError = nil
                        Task { await appearance.clearBackground(slot: .campusCard) }
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func backgroundSlotSection(
        title: String,
        subtitle: String,
        badgeTitle: String,
        image: UIImage?,
        isImporting: Bool,
        opacity: Binding<Double>,
        errorMessage: String?,
        pickerItem: Binding<PhotosPickerItem?>,
        clearAction: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }

            if let image {
                let shape = PocketStyle.continuous(PocketStyle.Radius.control)
                ZStack(alignment: .bottomLeading) {
                    PocketStyle.card
                    GeometryReader { proxy in
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .clipped()
                            .opacity(opacity.wrappedValue)
                    }
                    Text(badgeTitle)
                        .font(.caption.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(8)
                }
                .frame(height: 128)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(0.10)) }

                VStack(spacing: 4) {
                    HStack {
                        Text("背景可见度").font(.subheadline)
                        Spacer()
                        Text("\(Int((opacity.wrappedValue * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: opacity,
                        in: AppearanceModel.minCustomBackgroundOpacity...AppearanceModel.maxCustomBackgroundOpacity
                    )
                }
            }

            HStack(spacing: 10) {
                PhotosPicker(selection: pickerItem, matching: .images, photoLibrary: .shared()) {
                    HStack(spacing: 6) {
                        if isImporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "photo")
                        }
                        Text(image == nil ? "选择图片" : "更换图片")
                    }
                    .frame(maxWidth: .infinity)
                }
                .pocketPrimaryButton()
                .disabled(isImporting)

                if image != nil {
                    Button("恢复默认", role: .destructive, action: clearAction)
                        .pocketSecondaryButton(tint: .red)
                        .disabled(isImporting)
                }
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var timetablePaletteCard: some View {
        @Bindable var settings = appearance
        return PocketCard {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("课表配色", icon: "square.grid.2x2", color: appearance.resolvedAccentColor)
                Picker("课表配色", selection: $settings.palette) {
                    ForEach(AppearancePalette.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 4) {
                    let colors = appearance.palette.colors
                    ForEach(colors.indices, id: \.self) { index in
                        Capsule().fill(colors[index]).frame(height: 8)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func sectionTitle(_ title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 10) {
            PocketIconBadge(icon: icon, tint: color, size: 32)
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
        }
    }
}
