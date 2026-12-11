import Foundation
import Observation
import UPCPocketKit

struct CardBalanceDisplay: Equatable {
    let balanceCents: Int64
    let transitionCents: Int64
    let totalCents: Int64
    let balanceText: String
    let transitionText: String
    let totalBalanceText: String
    let fetchedAt: Date

    var mainRatio: Double {
        guard totalCents > 0, balanceCents >= 0, transitionCents >= 0 else {
            return totalCents > 0 ? 1 : 0
        }
        return min(1, max(0, Double(balanceCents) / Double(totalCents)))
    }
}

struct CardBalanceSampleItem: Equatable, Identifiable {
    var id: Int64 { epochMillis }
    let epochMillis: Int64
    let fetchedAt: Date
    let balanceCents: Int64
    let transitionCents: Int64
    let totalCents: Int64
    let totalBalanceText: String

    var totalYuan: Double { Double(totalCents) / 100.0 }
}

struct CardBalancePayload: Equatable {
    let snapshot: CardBalanceDisplay?
    let history: [CardBalanceSampleItem]
}

enum BalanceChartRange: String, CaseIterable, Identifiable {
    case week = "7天"
    case month = "30天"
    case quarter = "90天"
    case all = "全部"

    var id: String { rawValue }

    var dayCount: Int? {
        switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .all: nil
        }
    }
}

@MainActor
protocol CardBalanceService {
    func isValidStudentId(_ value: String) -> Bool
    func cached(accountVersion: String, studentId: String) async -> Result<CardBalancePayload, PocketIssue>
    func refresh(
        accountVersion: String,
        studentId: String,
        authorization: SchoolAccountAuthorizationToken
    ) async -> Result<CardBalancePayload, PocketIssue>
    func clear() async -> Result<Void, PocketIssue>
}

@MainActor
struct SharedCardBalanceService: CardBalanceService {
    func isValidStudentId(_ value: String) -> Bool {
        UpcPocket.shared.cardBalance.isValidStudentId(value: value)
    }

    func cached(accountVersion: String, studentId: String) async -> Result<CardBalancePayload, PocketIssue> {
        do {
            let result = try await UpcPocket.shared.cardBalance.cached(
                accountVersion: accountVersion,
                studentId: studentId
            )
            return convert(result)
        } catch {
            return .failure(.unexpected)
        }
    }

    func refresh(
        accountVersion: String,
        studentId: String,
        authorization: SchoolAccountAuthorizationToken
    ) async -> Result<CardBalancePayload, PocketIssue> {
        guard let gate = authorization.timetableAuthorization() else {
            return .failure(.superseded)
        }
        do {
            let result = try await UpcPocket.shared.cardBalance.refresh(
                accountVersion: accountVersion,
                studentId: studentId,
                authorization: gate
            )
            return convert(result)
        } catch {
            return .failure(.unexpected)
        }
    }

    func clear() async -> Result<Void, PocketIssue> {
        do {
            let result = try await UpcPocket.shared.cardBalance.clear()
            if result.value?.boolValue == true { return .success(()) }
            if let error = result.error { return .failure(PocketIssue(sharedCode: error.name)) }
            return .failure(.storage)
        } catch {
            return .failure(.storage)
        }
    }

    private func convert(_ result: PocketResult<CardBalanceState>) -> Result<CardBalancePayload, PocketIssue> {
        if let state = result.value {
            let display = state.snapshot.map { snap in
                CardBalanceDisplay(
                    balanceCents: snap.balanceCents,
                    transitionCents: snap.transitionCents,
                    totalCents: snap.totalCents,
                    balanceText: snap.balanceText,
                    transitionText: snap.transitionText,
                    totalBalanceText: snap.totalBalanceText,
                    fetchedAt: Date(timeIntervalSince1970: Double(snap.fetchedAtEpochMillis) / 1000.0)
                )
            }
            let items = state.history.map { sample in
                CardBalanceSampleItem(
                    epochMillis: sample.fetchedAtEpochMillis,
                    fetchedAt: Date(timeIntervalSince1970: Double(sample.fetchedAtEpochMillis) / 1000.0),
                    balanceCents: sample.balanceCents,
                    transitionCents: sample.transitionCents,
                    totalCents: sample.totalCents,
                    totalBalanceText: sample.totalBalanceText
                )
            }
            return .success(CardBalancePayload(snapshot: display, history: items))
        }
        if let error = result.error { return .failure(PocketIssue(sharedCode: error.name)) }
        return .failure(.invalidResponse)
    }
}

@MainActor
@Observable
final class CardBalanceModel {
    enum AccountGate: Equatable {
        case ready, loading, missing, corrupted, unavailable, invalidStudentID
    }

    private(set) var snapshot: CardBalanceDisplay?
    private(set) var history: [CardBalanceSampleItem] = []
    private(set) var gate: AccountGate = .loading
    private(set) var busy = false
    private(set) var refreshing = false
    private(set) var issue: String?
    private(set) var hasSettledCache = false
    private(set) var readingCache = false
    private(set) var cacheReadFailed = false

    @ObservationIgnored private let service: any CardBalanceService
    @ObservationIgnored private let diagnostics: DiagnosticSettingsModel?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var activeRevision: Int?
    @ObservationIgnored private var activeAccountVersion: String?

    init(
        service: (any CardBalanceService)? = nil,
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.service = service ?? SharedCardBalanceService()
        self.diagnostics = diagnostics
    }

    var formattedTotalOrDash: String {
        snapshot.map { "¥\($0.totalBalanceText)" } ?? "--"
    }

    func filteredHistory(for range: BalanceChartRange, now: Date = .now) -> [CardBalanceSampleItem] {
        let sorted = history.sorted { $0.epochMillis < $1.epochMillis }
        guard let days = range.dayCount else { return sorted }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        return sorted.filter { $0.fetchedAt >= cutoff }
    }

    var homeCacheDetail: String {
        switch gate {
        case .loading: return "读取中…"
        case .missing: return "设置账号后查询"
        case .corrupted, .unavailable: return "学校账号读取失败"
        case .invalidStudentID: return "学号格式不支持查询"
        case .ready:
            if snapshot != nil { return "最近同步快照" }
            if readingCache && !hasSettledCache { return "读取中…" }
            return cacheReadFailed ? "余额缓存读取失败" : "尚未同步"
        }
    }

    func restore(account: SchoolAccountModel) async {
        guard !busy, !refreshing, !account.isChanging, !account.cleanupRequired else { return }
        switch account.status {
        case .loading:
            clearLocalDisplay(gate: .loading)
            return
        case .missing:
            clearLocalDisplay(gate: .missing)
            return
        case .corrupted:
            clearLocalDisplay(gate: .corrupted)
            return
        case .unavailable:
            clearLocalDisplay(gate: .unavailable)
            return
        case .saved:
            break
        }

        let balanceAccount: SchoolAccountModel.BalanceAccount
        do {
            guard let resolved = try account.balanceAccount() else {
                clearLocalDisplay(gate: .missing)
                return
            }
            balanceAccount = resolved
        } catch SchoolAccountError.corrupted {
            clearLocalDisplay(gate: .corrupted)
            return
        } catch {
            clearLocalDisplay(gate: .unavailable)
            return
        }

        guard service.isValidStudentId(balanceAccount.studentId) else {
            clearLocalDisplay(gate: .invalidStudentID)
            return
        }

        let expectedRevision = account.revision
        let sameAccount = activeAccountVersion == balanceAccount.version && activeRevision == expectedRevision
        if sameAccount && readingCache { return }
        if !sameAccount {
            snapshot = nil
            history = []
            issue = nil
            hasSettledCache = false
            cacheReadFailed = false
        }
        gate = .ready
        activeRevision = expectedRevision
        activeAccountVersion = balanceAccount.version

        let id = UUID()
        generation = id
        readingCache = true
        defer { if id == generation { readingCache = false } }
        let result = await service.cached(
            accountVersion: balanceAccount.version,
            studentId: balanceAccount.studentId
        )
        guard id == generation, !account.isChanging, !account.cleanupRequired,
              account.revision == expectedRevision, account.status == .saved else { return }

        cacheReadFailed = false
        switch result {
        case .success(let payload):
            snapshot = payload.snapshot
            history = payload.history
            issue = nil
        case .failure(.cacheMissing):
            snapshot = nil
            history = []
            issue = nil
        case .failure(let err):
            cacheReadFailed = true
            issue = balanceErrorMessage(err)
        }
        hasSettledCache = true
    }

    func refreshHomeIfStale(account _: SchoolAccountModel) async {}

    func refresh(account: SchoolAccountModel) async {
        guard !busy, !refreshing, !account.isChanging else { return }
        let balanceAccount: SchoolAccountModel.BalanceAccount
        do {
            guard let resolved = try account.balanceAccount() else {
                clearLocalDisplay(gate: .missing)
                return
            }
            balanceAccount = resolved
        } catch SchoolAccountError.corrupted {
            clearLocalDisplay(gate: .corrupted)
            return
        } catch {
            clearLocalDisplay(gate: .unavailable)
            return
        }

        guard service.isValidStudentId(balanceAccount.studentId) else {
            clearLocalDisplay(gate: .invalidStudentID)
            return
        }
        guard let token = account.authorizationToken() else {
            issue = "账号状态已变更，请重试。"
            return
        }

        if activeAccountVersion != balanceAccount.version {
            snapshot = nil
            history = []
        }
        gate = .ready
        let expectedRevision = account.revision
        activeRevision = expectedRevision
        activeAccountVersion = balanceAccount.version

        let id = UUID()
        generation = id
        readingCache = false
        refreshing = true
        issue = nil

        let result = await service.refresh(
            accountVersion: balanceAccount.version,
            studentId: balanceAccount.studentId,
            authorization: token
        )
        guard id == generation else { return }
        refreshing = false

        guard account.revision == expectedRevision, !account.isChanging else {
            snapshot = nil
            history = []
            issue = "账号已变更，请重新查询。"
            return
        }

        switch result {
        case .success(let payload):
            snapshot = payload.snapshot
            history = payload.history
            issue = nil
            cacheReadFailed = false
            hasSettledCache = true
            diagnostics?.record(
                module: .card,
                action: .queryComplete,
                result: .ok,
                itemCount: payload.history.count
            )
        case .failure(.superseded):
            issue = "账号已变更，请重新查询。"
            diagnostics?.record(module: .card, action: .queryFail, result: .cancelled, reason: .stale)
        case .failure(let err):
            hasSettledCache = true
            issue = balanceErrorMessage(err)
            diagnostics?.record(
                module: .card,
                action: .queryFail,
                result: err == .timeout ? .timeout : .fail,
                reason: DiagnosticReason(issue: err)
            )
        }
    }

    func clear() async {
        guard !busy, !refreshing else { return }
        let id = UUID()
        generation = id
        readingCache = false
        busy = true
        issue = nil
        let result = await service.clear()
        guard id == generation else { return }
        busy = false
        switch result {
        case .success:
            snapshot = nil
            history = []
            issue = nil
            cacheReadFailed = false
            hasSettledCache = true
        case .failure(let err):
            issue = err.detail
            hasSettledCache = true
        }
    }

    func clearForAccountChange() async throws {
        generation = UUID()
        readingCache = false
        cacheReadFailed = false
        refreshing = false
        snapshot = nil
        history = []
        issue = nil
        activeRevision = nil
        activeAccountVersion = nil
        hasSettledCache = true
        busy = true
        defer { busy = false }
        let result = await service.clear()
        if case .failure = result {
            throw SchoolAccountError.cleanup
        }
    }

    private func clearLocalDisplay(gate: AccountGate) {
        generation = UUID()
        readingCache = false
        cacheReadFailed = false
        self.gate = gate
        snapshot = nil
        history = []
        issue = nil
        activeRevision = nil
        activeAccountVersion = nil
        hasSettledCache = true
    }

    private func balanceErrorMessage(_ issue: PocketIssue) -> String {
        switch issue {
        case .invalidInput: "已保存的学校账号学号格式不符合一卡通查询要求。"
        case .network: "无法连接校园卡直连服务（需校内网或校外可用通道），请检查网络后重试。"
        case .timeout: "校园卡直连查询超时，请稍后重试。"
        case .closedSource: issue.detail
        case .upstream: "校园卡接口暂不可用，也可打开校园卡官网查看。"
        case .invalidResponse, .responseTooLarge: "校园卡返回数据与当前保存账号不匹配或格式异常。"
        case .storage: "本机余额缓存写入失败，请重试。"
        case .superseded: "账号已变更，本次查询结果已忽略。"
        default: issue.detail
        }
    }
}
