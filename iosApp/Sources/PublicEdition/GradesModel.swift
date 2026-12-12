import Foundation
import Observation
import UPCPocketKit

@MainActor
protocol GradesService {
    func begin() async -> Result<GradesAttempt, PocketIssue>
}

struct GradesAttempt: Identifiable {
    let id = UUID()
    let web: SchoolLogin
    let verify: @MainActor (String, [HTTPCookie]) async -> Result<Void, PocketIssue>
    let sync: @MainActor (@escaping @Sendable () -> Bool) async -> Result<GradesReport, PocketIssue>
    let end: @MainActor () async -> Void
    var saved: (@MainActor (SchoolAccountCredential, SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue>)? = nil
    var verifyAuthorized: (@MainActor (String, [HTTPCookie], SchoolAccountAuthorizationToken) async -> Result<Void, PocketIssue>)? = nil
    var cancelRequests: @MainActor () -> Void = {}
}

@MainActor
struct GradesKitService: GradesService {
    func begin() async -> Result<GradesAttempt, PocketIssue> { .failure(.closedSource) }
}

@MainActor @Observable
final class GradesModel {
    enum CacheStatus: Equatable {
        case idle
        case missing
        case ready(savedAtEpochMillis: Int64, incomplete: Bool)
        case unreadable
    }

    private let service: any GradesService
    private let snapshotStore: (any GradesSnapshotStorage)?
    typealias PrepareSnapshot = @Sendable (GradesSnapshotLoadResult, String) async -> GradesSnapshotRestoreResult
    private let prepareSnapshot: PrepareSnapshot
    private let nowMillis: () -> Int64
    private let diagnostics: DiagnosticSettingsModel?
    private var generation = 0
    private var accountRevision: Int?
    private var accountState: (@MainActor () -> (revision: Int, changing: Bool))?
    private var tokenProvider: (@MainActor () -> SchoolAccountAuthorizationToken?)?
    private var credentialProvider: (@MainActor () throws -> SchoolAccountCredential?)?
    private var accountVersionProvider: (@MainActor () -> String?)?
    private var accountToken: SchoolAccountAuthorizationToken?
    private var attemptToken: SchoolAccountAuthorizationToken?
    private var activeAttempt: GradesAttempt?
    private var verified: (id: UUID, generation: Int, accountVersion: String?)?
    private var snapshotAccountVersion: String?
    private var pendingClear = false
    @ObservationIgnored private var clearGeneration = 0
    @ObservationIgnored private(set) var restoreRequest: (
        id: UUID, version: String, generation: Int, task: Task<Void, Never>
    )?
    private(set) var restoringCache = false
    private(set) var attempt: GradesAttempt?
    private var accountReport: GradesReport?
    private var webReport: GradesReport?
    var report: GradesReport? { webReport ?? accountReport }
    private(set) var issue: PocketIssue?
    private(set) var saveIssue: PocketIssue?
    private(set) var syncedAtEpochMillis: Int64?
    private(set) var hasRetainedTerms = false
    private(set) var cacheStatus: CacheStatus = .idle
    private(set) var busy = false
    private(set) var filterGeneration = 0

    // Presentation reads must not mutate state or end an attempt during View.body.
    private var accountAllowsPresentation: Bool {
        guard let accountState else { return true }
        let state = accountState()
        return !state.changing && state.revision == accountRevision && (accountToken?.isValid() ?? true)
    }

    var presentedAttempt: GradesAttempt? { accountAllowsPresentation ? attempt : nil }
    var presentedReport: GradesReport? { accountAllowsPresentation ? report : nil }
    var presentedAccountReport: GradesReport? { accountAllowsPresentation ? accountReport : nil }
    var presentsWebReport: Bool { accountAllowsPresentation && webReport != nil }

    init(
        service: (any GradesService)? = nil,
        snapshotStore: (any GradesSnapshotStorage)? = nil,
        prepareSnapshot: @escaping PrepareSnapshot = { result, version in
            GradesSnapshotRestoreResult(result, accountVersion: version)
        },
        nowMillis: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        diagnostics: DiagnosticSettingsModel? = nil
    ) {
        self.service = service ?? GradesKitService()
        self.snapshotStore = snapshotStore
        self.prepareSnapshot = prepareSnapshot
        self.nowMillis = nowMillis
        self.diagnostics = diagnostics
    }

    func bindAccountState(
        _ state: @escaping @MainActor () -> (revision: Int, changing: Bool),
        token: (@MainActor () -> SchoolAccountAuthorizationToken?)? = nil,
        credential: (@MainActor () throws -> SchoolAccountCredential?)? = nil,
        accountVersion: (@MainActor () -> String?)? = nil
    ) {
        accountState = state
        tokenProvider = token
        credentialProvider = credential
        accountVersionProvider = accountVersion
        let current = state()
        observeAccountRevision(current.revision)
        if current.changing || accountToken?.isValid() == false { clear() }
    }

    func restore(account: SchoolAccountModel) {
        bindAccountState(
            { (account.revision, account.isChanging) },
            token: { account.authorizationToken() },
            credential: { account.hasSavedAccount ? try account.credentialForLogin() : nil },
            accountVersion: {
                guard account.hasSavedAccount, !account.isChanging else { return nil }
                return try? account.balanceAccount()?.version
            }
        )
        guard !busy, !account.isChanging, !pendingClear else {
            if snapshotStore != nil && !busy { cacheStatus = .idle }
            return
        }
        guard account.status != .loading, account.status != .unavailable, account.status != .corrupted else {
            accountReport = nil
            syncedAtEpochMillis = nil
            snapshotAccountVersion = nil
            hasRetainedTerms = false
            cacheStatus = .idle
            return
        }
        guard account.hasSavedAccount, let version = try? account.balanceAccount()?.version else {
            if snapshotAccountVersion != nil {
                accountReport = nil
                syncedAtEpochMillis = nil
                snapshotAccountVersion = nil
                hasRetainedTerms = false
            }
            cacheStatus = .idle
            return
        }
        guard let snapshotStore else { return }
        if snapshotAccountVersion == version && !busy && (accountReport != nil || cacheStatus == .missing) {
            return
        }
        if snapshotStore.restoresInBackground {
            restoreInBackground(from: snapshotStore, version: version, account: account)
        } else {
            applySnapshot(GradesSnapshotRestoreResult(snapshotStore.load(), accountVersion: version), version: version)
        }
    }

    private func restoreInBackground(from store: any GradesSnapshotStorage, version: String, account: SchoolAccountModel) {
        let current = generation
        if let restoreRequest, restoreRequest.version == version, restoreRequest.generation == current { return }
        let requestID = UUID()
        let revision = account.revision
        restoreRequest?.task.cancel()
        restoringCache = true
        let task = Task { [weak self, prepareSnapshot] in
            guard self?.restoreRequest?.id == requestID else { return }
            let result = await store.loadAsync()
            guard self?.restoreRequest?.id == requestID else { return }
            let restored = await Task.detached(priority: .utility) {
                await prepareSnapshot(result, version)
            }.value
            guard let self, self.restoreRequest?.id == requestID else { return }
            self.restoreRequest = nil
            self.restoringCache = false
            guard self.generation == current, !self.pendingClear, !self.busy,
                  account.revision == revision, !account.isChanging, account.hasSavedAccount,
                  (try? account.balanceAccount()?.version) == version else { return }
            self.applySnapshot(restored, version: version)
        }
        restoreRequest = (requestID, version, current, task)
    }

    private func applySnapshot(_ result: GradesSnapshotRestoreResult, version: String) {
        switch result {
        case .missing:
            if snapshotAccountVersion != version {
                accountReport = nil
                syncedAtEpochMillis = nil
                hasRetainedTerms = false
            }
            snapshotAccountVersion = version
            cacheStatus = .missing
        case .unreadable:
            if snapshotAccountVersion != version {
                accountReport = nil
                syncedAtEpochMillis = nil
                hasRetainedTerms = false
            }
            snapshotAccountVersion = version
            cacheStatus = .unreadable
        case .loaded(let report, let savedAtEpochMillis, let incomplete):
            accountReport = report.value
            syncedAtEpochMillis = savedAtEpochMillis
            snapshotAccountVersion = version
            hasRetainedTerms = incomplete
            saveIssue = nil
            cacheStatus = .ready(savedAtEpochMillis: savedAtEpochMillis, incomplete: incomplete)
            filterGeneration += 1
        case .wrongAccount:
            accountReport = nil
            syncedAtEpochMillis = nil
            snapshotAccountVersion = version
            hasRetainedTerms = false
            cacheStatus = .missing
        }
    }

    private func accountIsCurrent() -> Bool {
        guard accountAllowsPresentation else {
            clear()
            return false
        }
        return true
    }

    func observeAccountRevision(_ revision: Int) {
        if let previous = accountRevision, previous != revision {
            clear()
            if snapshotStore != nil { cacheStatus = .idle }
        }
        accountRevision = revision
    }

    func start() async {
        guard accountIsCurrent(), !busy, attempt == nil else { return }
        if snapshotStore == nil {
            clear()
        } else {
            cancelActiveAttempt()
            issue = nil
            saveIssue = nil
        }
        guard let token = tokenProvider?() ?? (tokenProvider == nil ? SchoolAccountAuthorizationToken() : nil),
              token.isValid() else { return }
        accountToken = token
        attemptToken = SchoolAccountAuthorizationToken()
        let current = generation
        busy = true
        let credential: SchoolAccountCredential?
        do { credential = try credentialProvider?() }
        catch {
            guard current == generation, accountIsCurrent(), token.isValid() else { clear(); return }
            credential = nil
        }
        guard current == generation, accountIsCurrent(), token.isValid() else { clear(); return }
        let credentialVersion = credential == nil ? nil : accountVersionProvider?()
        guard current == generation, accountIsCurrent(), token.isValid() else { clear(); return }
        let result = await service.begin()
        guard current == generation, accountIsCurrent() else {
            if case .success(let stale) = result { stale.cancelRequests(); await stale.end() }
            return
        }
        switch result {
        case .success(let value):
            activeAttempt = value
            if let credential, let saved = value.saved {
                let outcome = await saved(credential, token)
                guard current == generation, accountIsCurrent(), self.activeAttempt?.id == value.id, token.isValid() else { return }
                switch outcome {
                case .success:
                    verified = (value.id, current, credentialVersion)
                    await sheetDismissed(id: value.id)
                case .failure(.authRequired): busy = false; attempt = value
                case .failure(let error):
                    issue = error; busy = false; self.activeAttempt = nil
                    value.cancelRequests(); await value.end()
                }
            } else { busy = false; attempt = value }
        case .failure(let error): busy = false; issue = error
        }
    }

    func complete(id: UUID, landing: String, cookies: [HTTPCookie]) async {
        guard accountIsCurrent(), let activeAttempt, activeAttempt.id == id, attempt?.id == id, !busy else { return }
        let current = generation
        busy = true
        let result: Result<Void, PocketIssue>
        if let token = accountToken, let verifyAuthorized = activeAttempt.verifyAuthorized {
            result = await verifyAuthorized(landing, cookies, token)
        } else { result = await activeAttempt.verify(landing, cookies) }
        guard current == generation, accountIsCurrent(), self.activeAttempt?.id == id else { return }
        switch result {
        case .success:
            verified = (id, current, nil)
            attempt = nil // the matching sheet disappearance starts sync
        case .failure(let error):
            issue = error
            attempt = nil
            self.activeAttempt = nil
            busy = false
            activeAttempt.cancelRequests(); await activeAttempt.end()
        }
    }

    func sheetDismissed(id: UUID) async {
        guard accountIsCurrent(), let verified, verified.id == id, verified.generation == generation,
              let activeAttempt, activeAttempt.id == id,
              let accountToken, let attemptToken else { return }
        guard accountToken.isValid(), attemptToken.isValid() else { clear(); return }
        self.verified = nil
        let current = generation
        let result = await activeAttempt.sync { accountToken.isValid() && attemptToken.isValid() }
        guard current == generation, accountIsCurrent(), self.activeAttempt?.id == activeAttempt.id else { return }
        self.activeAttempt = nil
        busy = false
        await activeAttempt.end()
        guard current == generation, accountIsCurrent() else { return }
        switch result {
        case .success(let value):
            let activeVersion = verified.accountVersion
            if let activeVersion {
                guard activeVersion == accountVersionProvider?(), accountIsCurrent() else { return }
            }
            let merged: (report: GradesReport, incomplete: Bool)
            if snapshotStore != nil, let activeVersion, snapshotAccountVersion == activeVersion {
                merged = GradesSnapshot.mergeReport(latest: value, retainingLoadedFrom: accountReport)
            } else {
                merged = (value, value.terms.contains { $0.state.name != "LOADED" })
            }
            issue = nil
            saveIssue = nil
            let timestamp = nowMillis()
            filterGeneration += 1
            if activeVersion != nil {
                accountReport = merged.report
                syncedAtEpochMillis = timestamp
                hasRetainedTerms = merged.incomplete
            } else {
                webReport = merged.report
            }

            if let snapshotStore, let activeVersion, !pendingClear {
                let snapshot = GradesSnapshot.from(
                    report: merged.report,
                    accountVersion: activeVersion,
                    savedAtEpochMillis: timestamp,
                    lastSyncIncomplete: merged.incomplete
                )
                snapshotAccountVersion = activeVersion
                if snapshot.isValid() {
                    do {
                        try await snapshotStore.saveAsync(snapshot)
                        guard current == generation, accountIsCurrent() else { return }
                        cacheStatus = .ready(savedAtEpochMillis: timestamp, incomplete: merged.incomplete)
                    } catch {
                        guard current == generation, accountIsCurrent() else { return }
                        saveIssue = .storage
                    }
                }
            }
            diagnostics?.record(
                module: .grades,
                action: .queryComplete,
                result: merged.incomplete ? .partial : .ok,
                itemCount: merged.report.terms.count
            )
        case .failure(let error):
            issue = error
            diagnostics?.record(
                module: .grades,
                action: .queryFail,
                result: error == .timeout ? .timeout : .fail,
                reason: DiagnosticReason(issue: error)
            )
        }
    }

    func cancelActiveAttempt() {
        generation += 1
        attemptToken?.invalidate()
        attemptToken = nil
        accountToken = nil
        let old = activeAttempt
        old?.cancelRequests()
        activeAttempt = nil
        attempt = nil
        verified = nil
        busy = false
        if webReport != nil {
            webReport = nil
            filterGeneration += 1
        }
        if let old { Task { await old.end() } }
    }

    func clear() {
        restoreRequest?.task.cancel()
        restoreRequest = nil
        restoringCache = false
        cancelActiveAttempt()
        accountReport = nil
        issue = nil
        saveIssue = nil
        syncedAtEpochMillis = nil
        hasRetainedTerms = false
        snapshotAccountVersion = nil
        filterGeneration += 1
    }

    func clearCache() async {
        guard !pendingClear else { return }
        clear()
        guard let snapshotStore else { return }
        pendingClear = true
        clearGeneration &+= 1
        let current = clearGeneration
        do {
            try await snapshotStore.clearAsync()
            guard clearGeneration == current else { return }
            cacheStatus = .missing
        } catch {
            guard clearGeneration == current else { return }
            saveIssue = .storage
            cacheStatus = .unreadable
        }
        pendingClear = false
    }

    func clearForAccountChange() async throws {
        clearGeneration &+= 1
        let current = clearGeneration
        pendingClear = true
        clear()
        cacheStatus = .idle
        guard let snapshotStore else {
            pendingClear = false
            return
        }
        do {
            try await snapshotStore.clearAsync()
            if clearGeneration == current { pendingClear = false }
        } catch {
            throw SchoolAccountError.cleanup
        }
    }
}
