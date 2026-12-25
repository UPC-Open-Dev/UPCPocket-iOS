import Foundation
import Observation

enum AutoGuidePrompt: Equatable, Sendable {
    case none
    case onboarding
    case whatsNew
}

struct GuideStoredState: Equatable, Sendable {
    let onboardingCompleted: Bool
    let lastSeenGuideRelease: String
    let hasLegacyStoredPrefs: Bool
}

enum GuidePolicy {
    static func isExistingInstallation(
        stored: GuideStoredState,
        accountHasSavedCredentials: Bool
    ) -> Bool {
        stored.onboardingCompleted
            || !stored.lastSeenGuideRelease.isEmpty
            || stored.hasLegacyStoredPrefs
            || accountHasSavedCredentials
    }

    static func resolveAutoPrompt(
        stored: GuideStoredState?,
        accountHasSavedCredentials: Bool,
        currentReleaseId: String,
        hasWhatsNewItems: Bool,
        homePageSettled: Bool,
        pendingDeepLink: Bool,
        blockingOverlayVisible: Bool,
        alreadyEvaluatedThisSession: Bool,
        suppressedByEnvironment: Bool = false
    ) -> AutoGuidePrompt {
        guard let stored, !alreadyEvaluatedThisSession, !suppressedByEnvironment else {
            return .none
        }
        guard homePageSettled, !pendingDeepLink, !blockingOverlayVisible else {
            return .none
        }
        if !isExistingInstallation(stored: stored, accountHasSavedCredentials: accountHasSavedCredentials) {
            return .onboarding
        }
        if !currentReleaseId.isEmpty && stored.lastSeenGuideRelease != currentReleaseId && hasWhatsNewItems {
            return .whatsNew
        }
        return .none
    }

    static func shouldSilentlySyncGuideState(
        stored: GuideStoredState?,
        accountHasSavedCredentials: Bool,
        currentReleaseId: String,
        hasWhatsNewItems: Bool
    ) -> Bool {
        guard let stored else { return false }
        guard isExistingInstallation(stored: stored, accountHasSavedCredentials: accountHasSavedCredentials) else {
            return false
        }
        if hasWhatsNewItems && !currentReleaseId.isEmpty && stored.lastSeenGuideRelease != currentReleaseId {
            return false
        }
        return !stored.onboardingCompleted
            || (!currentReleaseId.isEmpty && stored.lastSeenGuideRelease != currentReleaseId)
    }
}

@MainActor @Observable
final class GuidePreferencesStore {
    static let onboardingCompletedKey = "guide.onboardingCompleted"
    static let lastSeenReleaseKey = "guide.lastSeenRelease"
    static let skipLaunchArgument = "-upcpocket.skipAutoGuide"

    static let legacyKeys: [String] = [
        "preferredCampus",
        "pinnedCampusServices",
        "appearance.mode",
        "appearance.surface",
        "appearance.accent",
        "timetable.showImported",
        "timetable.syncFullSemester",
        "home.showBanner",
        "home.mottoEnabled",
        "home.moduleOrder",
        "localPlanner.v1",
    ]

    static var isAutoPromptSuppressedByEnvironment: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.arguments.contains(skipLaunchArgument)
    }

    @ObservationIgnored private let defaults: UserDefaults
    private(set) var onboardingCompleted: Bool
    private(set) var lastSeenGuideRelease: String
    let hasLegacyStoredPrefs: Bool

    var storedState: GuideStoredState {
        GuideStoredState(
            onboardingCompleted: onboardingCompleted,
            lastSeenGuideRelease: lastSeenGuideRelease,
            hasLegacyStoredPrefs: hasLegacyStoredPrefs
        )
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.onboardingCompleted = defaults.bool(forKey: Self.onboardingCompletedKey)
        self.lastSeenGuideRelease = defaults.string(forKey: Self.lastSeenReleaseKey) ?? ""
        self.hasLegacyStoredPrefs = Self.legacyKeys.contains { defaults.object(forKey: $0) != nil }
    }

    func completeOnboarding(releaseId: String) {
        onboardingCompleted = true
        defaults.set(true, forKey: Self.onboardingCompletedKey)
        let trimmed = releaseId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            lastSeenGuideRelease = trimmed
            defaults.set(trimmed, forKey: Self.lastSeenReleaseKey)
        }
    }

    func markReleaseSeen(releaseId: String) {
        onboardingCompleted = true
        defaults.set(true, forKey: Self.onboardingCompletedKey)
        let trimmed = releaseId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            lastSeenGuideRelease = trimmed
            defaults.set(trimmed, forKey: Self.lastSeenReleaseKey)
        }
    }
}
