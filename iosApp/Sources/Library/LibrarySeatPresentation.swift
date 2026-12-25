import Foundation
import Observation
import SwiftUI

enum LibrarySeatPresentation {
    /// Returns the minimum tile width in points adapted to the longest seat label in a room.
    static func minimumCellWidth(for seatNames: [String]) -> CGFloat {
        guard !seatNames.isEmpty else { return 74 }
        var maxWeight: CGFloat = 0
        for name in seatNames {
            var weight: CGFloat = 0
            for scalar in name.unicodeScalars {
                weight += scalar.value < 0x80 ? 1.0 : 1.8
            }
            if weight > maxWeight { maxWeight = weight }
        }
        if maxWeight <= 4 { return 74 }
        if maxWeight <= 6 { return 96 }
        if maxWeight <= 9 { return 136 }
        return 160
    }

    /// Number of seat tiles per row for the available content width and font scale.
    static func columnCount(
        availableWidth: CGFloat,
        fontScale: CGFloat = 1,
        minimumCellWidth: CGFloat = 136,
        horizontalSpacing: CGFloat = 8,
        maximumColumns: Int = 8
    ) -> Int {
        guard availableWidth.isFinite, availableWidth > 0,
              minimumCellWidth.isFinite, minimumCellWidth > 0,
              horizontalSpacing.isFinite, horizontalSpacing >= 0,
              maximumColumns > 0 else {
            return 1
        }
        let effectiveScale = (fontScale.isFinite && fontScale > 0) ? fontScale : 1
        let minimumWidth = minimumCellWidth * effectiveScale
        guard minimumWidth.isFinite, minimumWidth > 0 else { return 1 }
        let raw = floor((availableWidth + horizontalSpacing) / (minimumWidth + horizontalSpacing))
        return min(maximumColumns, max(1, Int(raw)))
    }

    private struct SortKey<Element> {
        let item: Element
        let name: String
        let stableID: String
        let numeric: String?
        let folded: String
    }

    /// Sorts room seats for display without changing their source objects or names.
    /// ASCII decimal names sort numerically (preserving leading zeros visually);
    /// other names sort case-insensitively, then by exact spelling, then by stable ID.
    static func sortSeats<T>(_ items: [T], name: (T) -> String, stableID: (T) -> String) -> [T] {
        guard items.count >= 2 else { return items }
        let keys = items.map { item -> SortKey<T> in
            let raw = name(item)
            return SortKey(
                item: item,
                name: raw,
                stableID: stableID(item),
                numeric: unsignedDecimal(raw),
                folded: raw.lowercased()
            )
        }
        return keys.sorted { lhs, rhs in
            let lNum = lhs.numeric != nil
            let rNum = rhs.numeric != nil
            if lNum != rNum { return lNum }
            if let ln = lhs.numeric, let rn = rhs.numeric {
                if ln.count != rn.count { return ln.count < rn.count }
                if ln != rn { return ln < rn }
            } else {
                if lhs.folded != rhs.folded { return lhs.folded < rhs.folded }
                if lhs.name != rhs.name { return lhs.name < rhs.name }
            }
            return lhs.stableID < rhs.stableID
        }.map(\.item)
    }

    private static func unsignedDecimal(_ value: String) -> String? {
        guard !value.isEmpty, value.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let stripped = value.drop { $0 == "0" }
        return stripped.isEmpty ? "0" : String(stripped)
    }
}

struct LibraryHiddenSeat: Codable, Equatable, Hashable, Identifiable, Sendable {
    static let systemLibseat = "libseat"
    static let systemChaoxingSeat = "chaoxing-seat"
    static let systemChaoxingSeatEngine = "chaoxing-seatengine"

    let system: String
    let buildingID: String
    let roomID: String
    let seatID: String
    let nameSnapshot: String

    var id: String { "\(system)|\(buildingID)|\(roomID)|\(seatID)" }
}

@MainActor
@Observable
final class LibraryHiddenSeatsStore {
    static let shared = LibraryHiddenSeatsStore()

    private(set) var revision = 0
    private(set) var storageIssue: String?

    @ObservationIgnored private let fileURL: URL?
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var entriesByID: [String: LibraryHiddenSeat] = [:]
    @ObservationIgnored private var readCorrupted = false

    init(fileURL: URL? = LibraryHiddenSeatsStore.defaultURL()) {
        self.fileURL = fileURL
    }

    static func inMemory() -> LibraryHiddenSeatsStore {
        let store = LibraryHiddenSeatsStore(fileURL: nil)
        store.loaded = true
        return store
    }

    nonisolated static func defaultURL() -> URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketLibrary", isDirectory: true)
            .appendingPathComponent("hidden-seats-v1.json", isDirectory: false)
    }

    func reload() {
        loaded = false
        ensureLoaded()
        revision &+= 1
    }

    func entries(system: String, buildingID: String, roomID: String) -> [LibraryHiddenSeat] {
        _ = revision
        ensureLoaded()
        let filtered = entriesByID.values.filter {
            $0.system == system && $0.buildingID == buildingID && $0.roomID == roomID
        }
        return LibrarySeatPresentation.sortSeats(filtered, name: \.nameSnapshot, stableID: \.seatID)
    }

    func hiddenIDs(system: String, buildingID: String, roomID: String) -> Set<String> {
        Set(entries(system: system, buildingID: buildingID, roomID: roomID).map(\.seatID))
    }

    @discardableResult
    func hide(_ entry: LibraryHiddenSeat) -> Bool {
        ensureLoaded()
        guard !readCorrupted else { return false }
        var next = entriesByID
        next[entry.id] = entry
        return applyAndPersist(next)
    }

    @discardableResult
    func restore(system: String, buildingID: String, roomID: String, seatID: String) -> Bool {
        ensureLoaded()
        guard !readCorrupted else { return false }
        var next = entriesByID
        let previousCount = next.count
        next = next.filter { _, value in
            !(value.system == system && value.buildingID == buildingID && value.roomID == roomID && value.seatID == seatID)
        }
        guard next.count != previousCount else { return true }
        return applyAndPersist(next)
    }

    @discardableResult
    func restoreAll(system: String, buildingID: String, roomID: String) -> Bool {
        ensureLoaded()
        guard !readCorrupted else { return false }
        let next = entriesByID.filter { _, value in
            !(value.system == system && value.buildingID == buildingID && value.roomID == roomID)
        }
        guard next.count != entriesByID.count else { return true }
        return applyAndPersist(next)
    }

    private func ensureLoaded() {
        guard !loaded else { return }
        loaded = true
        guard let fileURL else {
            readCorrupted = false
            storageIssue = nil
            return
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            entriesByID = [:]
            readCorrupted = false
            storageIssue = nil
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let list = try JSONDecoder().decode([LibraryHiddenSeat].self, from: data)
            var map: [String: LibraryHiddenSeat] = [:]
            for item in list {
                map[item.id] = item
            }
            entriesByID = map
            readCorrupted = false
            storageIssue = nil
        } catch {
            entriesByID = [:]
            readCorrupted = true
            storageIssue = "隐藏座位读取失败"
        }
    }

    private func applyAndPersist(_ next: [String: LibraryHiddenSeat]) -> Bool {
        if let fileURL {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = try encoder.encode(Array(next.values).sorted { $0.id < $1.id })
                let dir = fileURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                var dirValues = URLResourceValues()
                dirValues.isExcludedFromBackup = true
                var mutableDir = dir
                try? mutableDir.setResourceValues(dirValues)

                try data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                var fileValues = URLResourceValues()
                fileValues.isExcludedFromBackup = true
                var mutableFile = fileURL
                try? mutableFile.setResourceValues(fileValues)
            } catch {
                storageIssue = "隐藏座位保存失败，请重试。"
                return false
            }
        }
        entriesByID = next
        storageIssue = nil
        revision &+= 1
        return true
    }
}

struct LibraryHiddenSeatsSheet: View {
    let store: LibraryHiddenSeatsStore
    let system: String
    let buildingID: String
    let roomID: String
    let roomTitle: String

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toastCenter) private var toastCenter

    var body: some View {
        let entries = store.entries(system: system, buildingID: buildingID, roomID: roomID)
        NavigationStack {
            PageScroll(maxWidth: 560) {
                VStack(alignment: .leading, spacing: 12) {
                    if let issue = store.storageIssue {
                        StatePanel(title: "隐藏座位提示", detail: issue, icon: "exclamationmark.circle")
                    }
                    if entries.isEmpty {
                        StatePanel(
                            title: "当前房间没有已隐藏的座位",
                            detail: "在座位列表或布局图长按座位即可将其隐藏。",
                            icon: "eye"
                        )
                    } else {
                        PocketCard {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                    if index > 0 {
                                        Divider()
                                    }
                                    HStack(spacing: 12) {
                                        Image(systemName: "eye.slash")
                                            .foregroundStyle(.secondary)
                                        Text(entry.nameSnapshot)
                                            .font(.subheadline.weight(.medium).monospacedDigit())
                                        Spacer()
                                        Button("恢复") {
                                            if store.restore(system: system, buildingID: buildingID, roomID: roomID, seatID: entry.seatID) {
                                                PocketHaptics.selection()
                                                toastCenter.showStatus("已恢复座位 \(entry.nameSnapshot)")
                                            }
                                        }
                                        .font(.subheadline.weight(.medium))
                                    }
                                    .padding(.vertical, 10)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("已隐藏座位 · \(roomTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !entries.isEmpty {
                        Button("全部恢复") {
                            if store.restoreAll(system: system, buildingID: buildingID, roomID: roomID) {
                                PocketHaptics.selection()
                                toastCenter.showStatus("已恢复全部隐藏座位")
                            }
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .pocketToastOverlay()
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
