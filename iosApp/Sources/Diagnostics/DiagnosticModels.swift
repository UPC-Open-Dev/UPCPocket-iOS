import Foundation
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
        case .closedSource, .unexpected: self = .unknown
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
