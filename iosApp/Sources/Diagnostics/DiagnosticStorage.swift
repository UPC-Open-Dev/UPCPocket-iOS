import Foundation

final class DiagnosticGate: @unchecked Sendable {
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
    private var cachedRecordCount: Int?

    init(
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
        return compactLocked(now: now)
    }

    func append(_ event: DiagnosticEvent, expectedEpoch: UInt64) -> Int {
        let snap = gate.snapshot()
        guard snap.enabled, snap.epoch == expectedEpoch else {
            return currentRecordCount()
        }
        guard let encodedData = try? JSONEncoder().encode(event),
              var encodedLine = String(data: encodedData, encoding: .utf8),
              encodedData.count + 1 <= maxEventBytes else {
            return currentRecordCount()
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
            return currentRecordCount()
        }

        // Re-check epoch immediately before disk append so account changes never leak across epochs.
        let latest = gate.snapshot()
        guard latest.enabled, latest.epoch == expectedEpoch else {
            return currentRecordCount()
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
            if let existing = cachedRecordCount {
                cachedRecordCount = existing + 1
            } else {
                cachedRecordCount = readParsedLines().count
            }
        } catch {
            // Diagnostics must never surface or interfere with user workflows.
        }
        return currentRecordCount()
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
        cachedRecordCount = ok ? 0 : nil
        return ok
    }

    func buildSanitizedReport(device: DiagnosticDeviceSnapshot, expectedEpoch: UInt64) -> String? {
        guard gate.snapshot().epoch == expectedEpoch else { return nil }
        let now = nowMillis()
        compactLocked(now: now)
        let records = readParsedLines()
        guard let first = records.first, let last = records.last, gate.snapshot().epoch == expectedEpoch else { return nil }

        let firstMillis = first.event.timestampEpochMillis
        let lastMillis = last.event.timestampEpochMillis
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

    private func currentRecordCount() -> Int {
        if let cachedRecordCount { return cachedRecordCount }
        let count = readParsedLines().count
        cachedRecordCount = count
        return count
    }

    @discardableResult
    private func compactLocked(now: Int64, maxKeepBytes: Int? = nil) -> Int {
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
        cachedRecordCount = kept.count
        return kept.count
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
