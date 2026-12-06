import Foundation
import Observation
import SwiftUI

@MainActor
@Observable
final class DiagnosticSettingsModel {
    private static let enabledKey = "diagnostics.enabled"

    private let defaults: UserDefaults
    @ObservationIgnored private let gate = DiagnosticGate()
    @ObservationIgnored let storage: DiagnosticStorage
    @ObservationIgnored private let nowMillis: @Sendable () -> Int64
    @ObservationIgnored private var pendingWrites: [UUID: Task<Void, Never>] = [:]

    private(set) var enabled = false
    private(set) var busy = false
    private(set) var cleanupPending = false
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
        if cleanupPending {
            let cleared = await storage.clearAll()
            cleanupPending = !cleared
            if cleanupPending {
                gate.update(enabled: false)
                enabled = false
                recordCount = 0
                message = "旧账号诊断记录尚未清除完成，请稍后重试。"
                busy = false
                return
            }
        }
        let stored = defaults.bool(forKey: Self.enabledKey)
        if stored {
            gate.update(enabled: true)
            enabled = true
            recordCount = await storage.countRecentRecords()
        } else {
            gate.update(enabled: false)
            enabled = false
            let cleared = await storage.clearAll()
            cleanupPending = !cleared
            recordCount = 0
        }
        busy = false
    }

    func setEnabled(_ value: Bool) async {
        guard !busy else { return }
        busy = true
        message = nil
        if value {
            if cleanupPending {
                let cleared = await storage.clearAll()
                cleanupPending = !cleared
                if cleanupPending {
                    gate.update(enabled: false)
                    enabled = false
                    defaults.set(false, forKey: Self.enabledKey)
                    message = "旧账号诊断记录尚未清除完成，暂无法开启。"
                    busy = false
                    return
                }
            }
            defaults.set(true, forKey: Self.enabledKey)
            gate.update(enabled: true)
            enabled = true
            recordCount = await storage.countRecentRecords()
        } else {
            gate.update(enabled: false)
            enabled = false
            defaults.set(false, forKey: Self.enabledKey)
            await flushPendingWrites()
            let cleared = await storage.clearAll()
            cleanupPending = !cleared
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
        guard snap.enabled, !cleanupPending else { return }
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
        let writeID = UUID()
        let task = Task {
            defer { self.pendingWrites.removeValue(forKey: writeID) }
            let count = await storage.append(event, expectedEpoch: snap.epoch)
            if !self.cleanupPending, self.gate.snapshot().epoch == snap.epoch {
                self.recordCount = count
            }
        }
        pendingWrites[writeID] = task
    }

    func flushPendingWrites() async {
        while !pendingWrites.isEmpty {
            let current = Array(pendingWrites.values)
            for task in current {
                await task.value
            }
        }
    }

    func clearNow() async {
        guard !busy else { return }
        busy = true
        message = nil
        let isCurrentlyEnabled = gate.snapshot().enabled
        gate.update(enabled: isCurrentlyEnabled)
        await flushPendingWrites()
        let cleared = await storage.clearAll()
        cleanupPending = !cleared
        recordCount = cleared ? 0 : await storage.countRecentRecords()
        message = cleared ? "诊断记录已清除。" : "清除未完成，请稍后重试。"
        busy = false
    }

    func clearForAccountChange() async throws {
        let isCurrentlyEnabled = gate.snapshot().enabled
        gate.update(enabled: isCurrentlyEnabled)
        recordCount = 0
        message = nil
        await flushPendingWrites()
        let cleared = await storage.clearAll()
        cleanupPending = !cleared
        if !cleared {
            throw SchoolAccountError.cleanup
        }
    }

    func refreshCount() async {
        guard !busy, !cleanupPending else { return }
        recordCount = await storage.countRecentRecords()
    }

    func buildSanitizedReport(windowSize: CGSize? = nil) async -> String? {
        guard !cleanupPending else { return nil }
        await flushPendingWrites()
        let epoch = gate.snapshot().epoch
        let device = DiagnosticDeviceSnapshot.current(windowSize: windowSize)
        return await storage.buildSanitizedReport(device: device, expectedEpoch: epoch)
    }

    func exportReportFile(windowSize: CGSize? = nil) async -> URL? {
        guard !cleanupPending else { return nil }
        await flushPendingWrites()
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
