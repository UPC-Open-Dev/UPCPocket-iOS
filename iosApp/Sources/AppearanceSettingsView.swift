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
            VStack(alignment: .leading, spacing: 20) {
                surfaceSection
                modeSection
                fontFamilySection
                textSizeSection
                customBackgroundSection
                accentColorSection
                timetablePaletteSection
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

    private var surfaceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("界面风格")
            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(AppearanceSurface.allCases) { item in
                    PocketChip(title: item.title, selected: appearance.surface == item, horizontalPadding: 16) {
                        appearance.surface = item
                    }
                }
            }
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

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("深浅色")
            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(AppearanceMode.allCases) { item in
                    PocketChip(title: item.title, selected: appearance.mode == item, horizontalPadding: 16) {
                        appearance.mode = item
                    }
                }
            }
        }
    }

    private var fontFamilySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("字体")
            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(AppearanceFontFamily.allCases) { item in
                    PocketChip(
                        title: item == .serif ? "衬线字体" : "系统字体",
                        selected: appearance.fontFamily == item,
                        horizontalPadding: 16
                    ) {
                        appearance.fontFamily = item
                    }
                }
            }
        }
    }

    private var textSizeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("字号")
            PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(AppearanceTextSize.allCases) { item in
                    PocketChip(title: item.title, selected: appearance.textSize == item, horizontalPadding: 16) {
                        appearance.textSize = item
                    }
                }
            }
            Text("系统辅助功能大字号始终保留。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var orderedAccents: [AppearanceAccent] {
        [.upcBlue, .purple, .blue, .teal, .green, .amber, .rose, .graphite, .custom]
    }

    private func paletteColors(for accent: AppearanceAccent) -> [Color] {
        switch accent {
        case .upcBlue:
            return [Color(red: 0.24, green: 0.49, blue: 0.72), Color(red: 0.08, green: 0.25, blue: 0.38), Color(red: 0.38, green: 0.61, blue: 0.69)]
        case .purple:
            return [Color(red: 0.77, green: 0.72, blue: 0.96), Color(red: 0.37, green: 0.25, blue: 0.65), Color(red: 0.93, green: 0.74, blue: 0.80)]
        case .blue:
            return [Color(red: 0.67, green: 0.78, blue: 0.98), Color(red: 0.16, green: 0.34, blue: 0.56), Color(red: 0.82, green: 0.71, blue: 0.92)]
        case .teal:
            return [Color(red: 0.56, green: 0.84, blue: 0.82), Color(red: 0.08, green: 0.36, blue: 0.36), Color(red: 0.70, green: 0.78, blue: 0.95)]
        case .green:
            return [Color(red: 0.66, green: 0.82, blue: 0.59), Color(red: 0.18, green: 0.41, blue: 0.22), Color(red: 0.70, green: 0.86, blue: 0.86)]
        case .amber:
            return [Color(red: 0.94, green: 0.74, blue: 0.53), Color(red: 0.51, green: 0.31, blue: 0.11), Color(red: 0.85, green: 0.84, blue: 0.62)]
        case .rose:
            return [Color(red: 0.96, green: 0.71, blue: 0.76), Color(red: 0.52, green: 0.18, blue: 0.28), Color(red: 0.90, green: 0.78, blue: 0.58)]
        case .graphite:
            return [Color(red: 0.58, green: 0.79, blue: 0.85), Color(red: 0.19, green: 0.33, blue: 0.40), Color(red: 0.72, green: 0.76, blue: 0.92)]
        case .custom:
            let base = AppearanceAccentHelper.rawColor(hex: appearance.customAccentHex)
            return [base.opacity(0.65), base, base.opacity(0.35)]
        }
    }

    private func paletteSubtitle(for accent: AppearanceAccent) -> String? {
        switch accent {
        case .upcBlue: AppearanceAccent.upcBlueSeed
        case .custom: appearance.customAccentHex
        default: nil
        }
    }

    private var accentColorSection: some View {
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
        return VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("配色")
            PocketCard {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(orderedAccents.enumerated()), id: \.element.id) { index, item in
                        let selected = appearance.accent == item
                        let dots = paletteColors(for: item)
                        if index > 0 { Divider().padding(.vertical, 8) }
                        Button {
                            PocketHaptics.selection()
                            PocketMotion.withMotion(PocketMotion.snappy, reduceMotion: reduceMotion) {
                                appearance.accent = item
                            }
                        } label: {
                            HStack(spacing: 14) {
                                HStack(spacing: -8) {
                                    ForEach(dots.indices, id: \.self) { dotIndex in
                                        Circle()
                                            .fill(dots[dotIndex])
                                            .frame(width: 24, height: 24)
                                            .overlay {
                                                Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5)
                                            }
                                    }
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                    if let sub = paletteSubtitle(for: item) {
                                        Text(sub)
                                            .font(.caption.monospaced())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(appearance.resolvedAccentColor)
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("强调色 \(item.title)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }

                    if appearance.accent == .custom {
                        Divider().padding(.vertical, 12)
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

    private var customBackgroundSection: some View {
        @Bindable var settings = appearance
        return VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("自定义")
            PocketCard {
                VStack(alignment: .leading, spacing: 16) {
                    backgroundSlotSection(
                        title: "背景",
                        subtitle: "全局通用背景",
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
                        title: "校园卡",
                        subtitle: "校园卡余额卡片背景",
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
                        Text(image == nil ? "上传图片" : "更换图片")
                    }
                }
                .pocketSecondaryButton()
                .disabled(isImporting)

                if image != nil {
                    Button("恢复默认", role: .destructive, action: clearAction)
                        .pocketSecondaryButton(tint: .red)
                        .disabled(isImporting)
                }
                Spacer(minLength: 0)
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
    }

    private var timetablePaletteSection: some View {
        return VStack(alignment: .leading, spacing: 10) {
            PocketSectionLabel("课表配色")
            PocketCard {
                VStack(alignment: .leading, spacing: 12) {
                    PocketFlowLayout(spacing: 8, lineSpacing: 8) {
                        ForEach(AppearancePalette.allCases) { item in
                            PocketChip(title: item.title, selected: appearance.palette == item, horizontalPadding: 16) {
                                appearance.palette = item
                            }
                        }
                    }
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
    }
}
