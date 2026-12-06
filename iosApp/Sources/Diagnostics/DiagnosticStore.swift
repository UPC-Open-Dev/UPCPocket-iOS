import Foundation
import Observation
import SwiftUI
import UIKit

enum DiagnosticModule: String, Codable, CaseIterable, Sendable {
    case app = "APP"
    case timetable = "TIMETABLE"
    case grades = "GRADES"
    case jwxt = "JWXT"
    case library = "LIBRARY"
    case servicePortal = "SERVICE_PORTAL"
    case classroom = "CLASSROOM"
    case card = "CARD"
    case power = "POWER"
    case widget = "WIDGET"
}

enum DiagnosticAction: String, Codable, CaseIterable, Sendable {
    case authStart = "AUTH_START"
    case authComplete = "AUTH_COMPLETE"
    case queryStart = "QUERY_START"
    case queryComplete = "QUERY_COMPLETE"
    case queryFail = "QUERY_FAIL"
    case cacheRestore = "CACHE_RESTORE"
    case widgetSync = "WIDGET_SYNC"
    case clear = "CLEAR"
}

enum DiagnosticResult: String, Codable, CaseIterable, Sendable {
    case ok = "OK"
    case fail = "FAIL"
    case blocked = "BLOCKED"
    case timeout = "TIMEOUT"
    case cancelled = "CANCELLED"
    case skipped = "SKIPPED"
    case partial = "PARTIAL"
    case unknown = "UNKNOWN"
}

enum DiagnosticReason: String, Codable, CaseIterable, Sendable {
    case network = "NETWORK"
    case tls = "TLS"
    case http = "HTTP"
    case mime = "MIME"
    case schema = "SCHEMA"
    case auth = "AUTH"
    case account = "ACCOUNT"
    case cleanup = "CLEANUP"
    case stale = "STALE"
    case empty = "EMPTY"
    case noData = "NO_DATA"
    case storage = "STORAGE"
    case invalidInput = "INVALID_INPUT"
    case unknown = "UNKNOWN"

    init(issue: PocketIssue) {
        switch issue {
        case .invalidInput: self = .invalidInput
        case .authRequired, .loginInProgress, .blockedPage: self = .auth
        case .superseded: self = .stale
        case .cacheMissing: self = .noData
        case .network, .webConnection: self = .network
        case .timeout: self = .timeoutOrNetwork
        case .upstream: self = .http
        case .invalidResponse, .responseTooLarge: self = .schema
        case .storage: self = .storage
        case .unexpected: self = .unknown
        }
    }

    private static var timeoutOrNetwork: DiagnosticReason { .network }
}

/// Fixed-vocabulary, non-identifying diagnostic event. Free text, URLs,
/// headers, credentials, student IDs and course names are unrepresentable.
struct DiagnosticEvent: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let maxDurationMs = 600_000
    static let maxItemCount = 100_000

    let schemaVersion: Int
    let timestampEpochMillis: Int64
    let module: DiagnosticModule
    let action: DiagnosticAction
    let result: DiagnosticResult
    let reason: DiagnosticReason?
    let httpStatus: Int?
    let durationMs: Int?
    let itemCount: Int?

    init(
        timestampEpochMillis: Int64,
        module: DiagnosticModule,
        action: DiagnosticAction,
        result: DiagnosticResult,
        reason: DiagnosticReason? = nil,
        httpStatus: Int? = nil,
        durationMs: Int? = nil,
        itemCount: Int? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.timestampEpochMillis = timestampEpochMillis
        self.module = module
        self.action = action
        self.result = result
        self.reason = reason
        self.httpStatus = httpStatus.flatMap { (100...599).contains($0) ? $0 : nil }
        self.durationMs = durationMs.flatMap { (0...Self.maxDurationMs).contains($0) ? $0 : nil }
        self.itemCount = itemCount.flatMap { (0...Self.maxItemCount).contains($0) ? $0 : nil }
    }
}

struct DiagnosticDeviceSnapshot: Sendable {
    let appVersion: String
    let buildNumber: String
    let systemVersion: String
    let idiomLabel: String
    let windowPoints: String
    let dynamicTypeLabel: String

    @MainActor
    static func current(windowSize: CGSize? = nil) -> DiagnosticDeviceSnapshot {
        let info = Bundle.main.infoDictionary
        let version = (info?["CFBundleShortVersionString"] as? String) ?? "unknown"
        let build = (info?["CFBundleVersion"] as? String) ?? "unknown"
        let device = UIDevice.current
        let idiom: String = switch device.userInterfaceIdiom {
        case .pad: "iPad"
        case .phone: "iPhone"
        default: "iOS"
        }
        let windowText: String
        if let windowSize, windowSize.width > 0, windowSize.height > 0 {
            windowText = "\(Int(windowSize.width.rounded()))x\(Int(windowSize.height.rounded()))"
        } else {
            let bounds = UIScreen.main.bounds
            windowText = "\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))"
        }
        return DiagnosticDeviceSnapshot(
            appVersion: version,
            buildNumber: build,
            systemVersion: "\(device.systemName) \(device.systemVersion)",
            idiomLabel: idiom,
            windowPoints: windowText,
            dynamicTypeLabel: UIApplication.shared.preferredContentSizeCategory.rawValue
        )
    }
}

private final class DiagnosticGate: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled = false
    private var epoch: UInt64 = 1

    func snapshot() -> (enabled: Bool, epoch: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (enabled, epoch)
    }

    @discardableResult
    func update(enabled: Bool) -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        self.enabled = enabled
        epoch &+= 1
        return epoch
    }

    @discardableResult
    func bumpEpochOnly() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        epoch &+= 1
        return epoch
    }
}

actor DiagnosticStorage {
    static let maxEventBytes = 1_048_576
    static let maxAgeMillis: Int64 = 24 * 60 * 60 * 1000
    static let maxExports = 3
    static let maxExportBytes = 2 * 1024 * 1024

    let rootDirectory: URL
    let exportDirectory: URL
    private let maxEventBytes: Int
    private let maxAgeMillis: Int64
    private let maxExports: Int
    private let gate: DiagnosticGate
    private let nowMillis: @Sendable () -> Int64
    private var lastCompactionMillis: Int64 = 0

    fileprivate init(
        rootDirectory: URL = DiagnosticStorage.defaultRootDirectory(),
        exportDirectory: URL = DiagnosticStorage.defaultExportDirectory(),
        maxEventBytes: Int = DiagnosticStorage.maxEventBytes,
        maxAgeMillis: Int64 = DiagnosticStorage.maxAgeMillis,
        maxExports: Int = DiagnosticStorage.maxExports,
        gate: DiagnosticGate,
        nowMillis: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.rootDirectory = rootDirectory
        self.exportDirectory = exportDirectory
        self.maxEventBytes = maxEventBytes
        self.maxAgeMillis = maxAgeMillis
        self.maxExports = maxExports
        self.gate = gate
        self.nowMillis = nowMillis
    }

    static func defaultRootDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("UPCPocketDiagnostics", isDirectory: true)
    }

    static func defaultExportDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.temporaryDirectory.appendingPathComponent("UPCPocketDiagnosticExports", isDirectory: true)
    }

    private var eventsFileURL: URL {
        rootDirectory.appendingPathComponent("events.jsonl", isDirectory: false)
    }

    func countRecentRecords() -> Int {
        let now = nowMillis()
        compactLocked(now: now)
        return readParsedLines().count
    }

    func append(_ event: DiagnosticEvent, expectedEpoch: UInt64) -> Int {
        let snap = gate.snapshot()
        guard snap.enabled, snap.epoch == expectedEpoch else {
            return readParsedLines().count
        }
        guard let encodedData = try? JSONEncoder().encode(event),
              var encodedLine = String(data: encodedData, encoding: .utf8),
              encodedData.count + 1 <= maxEventBytes else {
            return readParsedLines().count
        }
        encodedLine.append("\n")
        let lineBytes = Data(encodedLine.utf8)

        let now = nowMillis()
        let currentSize = (try? FileManager.default.attributesOfItem(atPath: eventsFileURL.path)[.size] as? Int) ?? 0
        if now - lastCompactionMillis >= 60_000 || currentSize + lineBytes.count > maxEventBytes {
            compactLocked(now: now)
            lastCompactionMillis = now
        }
        let afterSize = (try? FileManager.default.attributesOfItem(atPath: eventsFileURL.path)[.size] as? Int) ?? 0
        if afterSize + lineBytes.count > maxEventBytes {
            compactLocked(now: now, maxKeepBytes: max(0, maxEventBytes - lineBytes.count))
            lastCompactionMillis = now
        }
        let finalSize = (try? FileManager.default.attributesOfItem(atPath: eventsFileURL.path)[.size] as? Int) ?? 0
        guard finalSize + lineBytes.count <= maxEventBytes else {
            return readParsedLines().count
        }

        // Re-check epoch immediately before disk append so account changes never leak across epochs.
        let latest = gate.snapshot()
        guard latest.enabled, latest.epoch == expectedEpoch else {
            return readParsedLines().count
        }

        do {
            try ensureProtectedDirectory(rootDirectory)
            if FileManager.default.fileExists(atPath: eventsFileURL.path) {
                let handle = try FileHandle(forWritingTo: eventsFileURL)
                try handle.seekToEnd()
                try handle.write(contentsOf: lineBytes)
                try handle.close()
            } else {
                try lineBytes.write(to: eventsFileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                Self.protectAndExclude(eventsFileURL)
            }
        } catch {
            // Diagnostics must never surface or interfere with user workflows.
        }
        return readParsedLines().count
    }

    func clearAll() -> Bool {
        lastCompactionMillis = 0
        var ok = true
        let fileManager = FileManager.default
        for url in [eventsFileURL, rootDirectory.appendingPathComponent("events.jsonl.tmp")] {
            if fileManager.fileExists(atPath: url.path) {
                do {
                    try fileManager.removeItem(at: url)
                } catch {
                    ok = false
                }
            }
        }
        if fileManager.fileExists(atPath: exportDirectory.path) {
            if let entries = try? fileManager.contentsOfDirectory(at: exportDirectory, includingPropertiesForKeys: nil) {
                for entry in entries {
                    do {
                        try fileManager.removeItem(at: entry)
                    } catch {
                        ok = false
                    }
                }
            } else {
                ok = false
            }
        }
        return ok
    }

    func buildSanitizedReport(device: DiagnosticDeviceSnapshot, expectedEpoch: UInt64) -> String? {
        guard gate.snapshot().epoch == expectedEpoch else { return nil }
        let now = nowMillis()
        compactLocked(now: now)
        let records = readParsedLines()
        guard !records.isEmpty, gate.snapshot().epoch == expectedEpoch else { return nil }

        let firstMillis = records.first!.event.timestampEpochMillis
        let lastMillis = records.last!.event.timestampEpochMillis
        let recentErrors = records.reversed()
            .filter { $0.event.result != .ok }
            .prefix(8)
            .map { Self.formatSummaryLine($0.event) }

        var lines: [String] = [
            "UPC Pocket iOS diagnostic report",
            "schemaVersion=\(DiagnosticEvent.currentSchemaVersion)",
            "appVersion=\(device.appVersion) (\(device.buildNumber))",
            "system=\(device.systemVersion) · \(device.idiomLabel)",
            "windowPoints=\(device.windowPoints)",
            "dynamicType=\(device.dynamicTypeLabel)",
            "records=\(records.count)",
            "range=\(Self.iso8601(firstMillis)) .. \(Self.iso8601(lastMillis))",
            "limits=last24h/\(maxEventBytes)bytes; exports=\(maxExports)",
            "",
            "recentErrors:",
        ]
        if recentErrors.isEmpty {
            lines.append("- none")
        } else {
            for error in recentErrors {
                lines.append("- \(error)")
            }
        }
        lines.append("")
        lines.append("No URLs, query strings, headers, cookies, HTML/JSON bodies, credentials,")
        lines.append("student IDs, course/room names or exception messages are stored.")
        lines.append("")
        lines.append("--- EVENTS (JSONL) ---")
        lines.append(contentsOf: records.map(\.normalizedJSON))
        return lines.joined(separator: "\n") + "\n"
    }

    func exportReportFile(device: DiagnosticDeviceSnapshot, expectedEpoch: UInt64) -> URL? {
        guard let report = buildSanitizedReport(device: device, expectedEpoch: expectedEpoch),
              let data = report.data(using: .utf8),
              data.count <= Self.maxExportBytes else {
            return nil
        }
        let now = nowMillis()
        do {
            try FileManager.default.createDirectory(at: exportDirectory, withIntermediateDirectories: true)
            Self.excludeFromBackup(exportDirectory)
            pruneExports(now: now)

            let suffix = String(format: "%04x", Int.random(in: 0..<0x10000))
            let target = exportDirectory.appendingPathComponent("upc-pocket-diagnostics-\(now)-\(suffix).txt", isDirectory: false)
            try data.write(to: target, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            Self.protectAndExclude(target)
            pruneExports(now: now)
            return target
        } catch {
            return nil
        }
    }

    private struct ParsedRecord {
        let event: DiagnosticEvent
        let normalizedJSON: String
        let byteCount: Int
    }

    private func readParsedLines() -> [ParsedRecord] {
        guard FileManager.default.fileExists(atPath: eventsFileURL.path),
              let raw = try? String(contentsOf: eventsFileURL, encoding: .utf8) else {
            return []
        }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        return raw.split(separator: "\n", omittingEmptySubsequences: true).compactMap { substring in
            guard let lineData = substring.data(using: .utf8),
                  let decoded = try? decoder.decode(DiagnosticEvent.self, from: lineData),
                  decoded.schemaVersion == DiagnosticEvent.currentSchemaVersion,
                  decoded.timestampEpochMillis > 0 else {
                return nil
            }
            // Re-encode decoded enum fields so no malformed/unknown JSON text ever leaks to exports.
            let sanitized = DiagnosticEvent(
                timestampEpochMillis: decoded.timestampEpochMillis,
                module: decoded.module,
                action: decoded.action,
                result: decoded.result,
                reason: decoded.reason,
                httpStatus: decoded.httpStatus,
                durationMs: decoded.durationMs,
                itemCount: decoded.itemCount
            )
            guard let normalizedData = try? encoder.encode(sanitized),
                  let normalizedString = String(data: normalizedData, encoding: .utf8) else {
                return nil
            }
            return ParsedRecord(event: sanitized, normalizedJSON: normalizedString, byteCount: normalizedData.count + 1)
        }
    }

    private func compactLocked(now: Int64, maxKeepBytes: Int? = nil) {
        let limit = maxKeepBytes ?? maxEventBytes
        let cutoff = now - maxAgeMillis
        let recent = readParsedLines().filter { $0.event.timestampEpochMillis >= cutoff }
        var kept: [ParsedRecord] = []
        var total = 0
        for record in recent.reversed() {
            if total + record.byteCount > limit { break }
            kept.append(record)
            total += record.byteCount
        }
        kept.reverse()
        let payload = kept.map(\.normalizedJSON).joined(separator: "\n") + (kept.isEmpty ? "" : "\n")
        writeAtomic(payload)
    }

    private func writeAtomic(_ content: String) {
        let fileManager = FileManager.default
        if content.isEmpty {
            if fileManager.fileExists(atPath: eventsFileURL.path) {
                try? fileManager.removeItem(at: eventsFileURL)
            }
            return
        }
        let tempURL = rootDirectory.appendingPathComponent("events.jsonl.tmp", isDirectory: false)
        do {
            try ensureProtectedDirectory(rootDirectory)
            guard let data = content.data(using: .utf8) else { return }
            try data.write(to: tempURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            if fileManager.fileExists(atPath: eventsFileURL.path) {
                _ = try fileManager.replaceItemAt(eventsFileURL, withItemAt: tempURL)
            } else {
                try fileManager.moveItem(at: tempURL, to: eventsFileURL)
            }
            Self.protectAndExclude(eventsFileURL)
        } catch {
            try? fileManager.removeItem(at: tempURL)
        }
    }

    private func pruneExports(now: Int64) {
        let fileManager = FileManager.default
        guard let urls = try? fileManager.contentsOfDirectory(
            at: exportDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return
        }
        let sorted = urls
            .filter { $0.pathExtension == "txt" }
            .sorted { lhs, rhs in
                let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ld > rd
            }
        var kept = 0
        for url in sorted {
            let modDate = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let ageMillis = now - Int64(modDate.timeIntervalSince1970 * 1000)
            if ageMillis > maxAgeMillis || kept >= maxExports {
                try? fileManager.removeItem(at: url)
            } else {
                kept += 1
            }
        }
    }

    private func ensureProtectedDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        Self.excludeFromBackup(url)
    }

    private static func protectAndExclude(_ url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
        excludeFromBackup(url)
    }

    private static func excludeFromBackup(_ url: URL) {
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    private static func formatSummaryLine(_ event: DiagnosticEvent) -> String {
        var parts = ["\(event.module.rawValue) \(event.action.rawValue) \(event.result.rawValue)"]
        if let reason = event.reason { parts.append("reason=\(reason.rawValue)") }
        if let httpStatus = event.httpStatus { parts.append("httpStatus=\(httpStatus)") }
        if let durationMs = event.durationMs { parts.append("durationMs=\(durationMs)") }
        if let itemCount = event.itemCount { parts.append("itemCount=\(itemCount)") }
        return parts.joined(separator: " ")
    }

    private static func iso8601(_ epochMillis: Int64) -> String {
        ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: Double(epochMillis) / 1000.0))
    }
}

@MainActor
@Observable
final class DiagnosticSettingsModel {
    private static let enabledKey = "diagnostics.enabled"

    private let defaults: UserDefaults
    @ObservationIgnored private let gate = DiagnosticGate()
    @ObservationIgnored let storage: DiagnosticStorage
    @ObservationIgnored private let nowMillis: @Sendable () -> Int64

    private(set) var enabled = false
    private(set) var busy = false
    private(set) var recordCount = 0
    private(set) var message: String?

    init(
        defaults: UserDefaults = .standard,
        rootDirectory: URL? = nil,
        exportDirectory: URL? = nil,
        maxEventBytes: Int = DiagnosticStorage.maxEventBytes,
        maxAgeMillis: Int64 = DiagnosticStorage.maxAgeMillis,
        maxExports: Int = DiagnosticStorage.maxExports,
        nowMillis: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.defaults = defaults
        self.nowMillis = nowMillis
        let gate = self.gate
        let resolvedRoot = rootDirectory ?? DiagnosticStorage.defaultRootDirectory()
        let resolvedExport = exportDirectory ?? DiagnosticStorage.defaultExportDirectory()
        self.storage = DiagnosticStorage(
            rootDirectory: resolvedRoot,
            exportDirectory: resolvedExport,
            maxEventBytes: maxEventBytes,
            maxAgeMillis: maxAgeMillis,
            maxExports: maxExports,
            gate: gate,
            nowMillis: nowMillis
        )
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        let stored = defaults.bool(forKey: Self.enabledKey)
        if stored {
            gate.update(enabled: true)
            enabled = true
            recordCount = await storage.countRecentRecords()
        } else {
            gate.update(enabled: false)
            enabled = false
            _ = await storage.clearAll()
            recordCount = 0
        }
        busy = false
    }

    func setEnabled(_ value: Bool) async {
        guard !busy else { return }
        busy = true
        message = nil
        if value {
            defaults.set(true, forKey: Self.enabledKey)
            gate.update(enabled: true)
            enabled = true
            recordCount = await storage.countRecentRecords()
        } else {
            gate.update(enabled: false)
            enabled = false
            defaults.set(false, forKey: Self.enabledKey)
            let cleared = await storage.clearAll()
            recordCount = cleared ? 0 : await storage.countRecentRecords()
            message = cleared ? nil : "记录已停用，清除未完成，请重试。"
        }
        busy = false
    }

    func record(
        module: DiagnosticModule,
        action: DiagnosticAction,
        result: DiagnosticResult,
        reason: DiagnosticReason? = nil,
        httpStatus: Int? = nil,
        durationMs: Int? = nil,
        itemCount: Int? = nil
    ) {
        let snap = gate.snapshot()
        guard snap.enabled else { return }
        let event = DiagnosticEvent(
            timestampEpochMillis: nowMillis(),
            module: module,
            action: action,
            result: result,
            reason: reason,
            httpStatus: httpStatus,
            durationMs: durationMs,
            itemCount: itemCount
        )
        Task {
            let count = await storage.append(event, expectedEpoch: snap.epoch)
            if self.gate.snapshot().epoch == snap.epoch {
                self.recordCount = count
            }
        }
    }

    func clearNow() async {
        guard !busy else { return }
        busy = true
        message = nil
        let isCurrentlyEnabled = gate.snapshot().enabled
        gate.update(enabled: isCurrentlyEnabled)
        let cleared = await storage.clearAll()
        recordCount = cleared ? 0 : await storage.countRecentRecords()
        message = cleared ? "诊断记录已清除。" : "清除未完成，请稍后重试。"
        busy = false
    }

    func clearForAccountChange() {
        let isCurrentlyEnabled = gate.snapshot().enabled
        gate.update(enabled: isCurrentlyEnabled)
        recordCount = 0
        message = nil
        Task {
            _ = await storage.clearAll()
        }
    }

    func refreshCount() async {
        guard !busy else { return }
        recordCount = await storage.countRecentRecords()
    }

    func buildSanitizedReport(windowSize: CGSize? = nil) async -> String? {
        let epoch = gate.snapshot().epoch
        let device = DiagnosticDeviceSnapshot.current(windowSize: windowSize)
        return await storage.buildSanitizedReport(device: device, expectedEpoch: epoch)
    }

    func exportReportFile(windowSize: CGSize? = nil) async -> URL? {
        let epoch = gate.snapshot().epoch
        let device = DiagnosticDeviceSnapshot.current(windowSize: windowSize)
        return await storage.exportReportFile(device: device, expectedEpoch: epoch)
    }
}

private struct DiagnosticsKey: EnvironmentKey {
    @MainActor static let defaultValue = DiagnosticSettingsModel()
}

extension EnvironmentValues {
    var diagnostics: DiagnosticSettingsModel {
        get { self[DiagnosticsKey.self] }
        set { self[DiagnosticsKey.self] = newValue }
    }
}
