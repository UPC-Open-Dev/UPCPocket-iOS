import Foundation

@MainActor
struct AccountCleanupCoordinator {
    let signOutChaoxing: @MainActor () -> Void
    let clearCardBalance: @MainActor () async throws -> Void
    let clearGrades: @MainActor () async throws -> Void
    let clearCurriculumTarget: @MainActor () throws -> Void
    let clearWidgetBridge: @MainActor () throws -> Void
    var clearCardBalanceWidget: @MainActor () throws -> Void = {}
    let clearDiagnostics: @MainActor () async throws -> Void

    func run() async throws {
        signOutChaoxing()
        try await clearCardBalance()
        try await clearGrades()
        try clearCurriculumTarget()
        try clearWidgetBridge()
        try clearCardBalanceWidget()
        try await clearDiagnostics()
    }
}
