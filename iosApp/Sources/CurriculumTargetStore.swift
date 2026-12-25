import Foundation
import Observation

struct CurriculumTarget: Codable, Equatable {
    let cohort: String
    let collegeId: String
    let majorId: String
    let directionCode: String?
    let accountVersion: String?
    let manualCategories: [String: String]

    enum CodingKeys: String, CodingKey {
        case cohort
        case collegeId
        case majorId
        case directionCode
        case accountVersion
        case manualCategories
    }

    init(
        cohort: String,
        collegeId: String,
        majorId: String,
        directionCode: String?,
        accountVersion: String?,
        manualCategories: [String: String] = [:]
    ) {
        self.cohort = cohort
        self.collegeId = collegeId
        self.majorId = majorId
        self.directionCode = directionCode
        self.accountVersion = accountVersion
        self.manualCategories = manualCategories
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        cohort = try container.decode(String.self, forKey: .cohort)
        collegeId = try container.decode(String.self, forKey: .collegeId)
        majorId = try container.decode(String.self, forKey: .majorId)
        directionCode = try container.decodeIfPresent(String.self, forKey: .directionCode)
        accountVersion = try container.decodeIfPresent(String.self, forKey: .accountVersion)
        manualCategories = try container.decodeIfPresent([String: String].self, forKey: .manualCategories) ?? [:]
    }

    func matches(_ entry: CurriculumCatalog.Entry) -> Bool {
        cohort == entry.cohort && collegeId == entry.college.collegeId && majorId == entry.major.majorId
    }
}

enum CurriculumTargetError: Error {
    case storage
    case accountUnavailable
}

@MainActor @Observable
final class CurriculumTargetStore {
    private let fileURL: URL?
    private(set) var target: CurriculumTarget?
    private(set) var storageIssue: String?
    @ObservationIgnored private var pendingClear = false
    @ObservationIgnored private var restoredAccountKey: String?

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("UPCPocketKit", isDirectory: true)
            .appendingPathComponent("curriculum", isDirectory: true)
            .appendingPathComponent("target-v1.json")
    }

    func restore(account: SchoolAccountModel) {
        if account.isChanging || pendingClear {
            target = nil
            restoredAccountKey = nil
            return
        }
        switch account.status {
        case .loading, .unavailable, .corrupted:
            target = nil
            restoredAccountKey = nil
            return
        case .missing, .saved:
            break
        }

        let currentVersion: String?
        if account.hasSavedAccount {
            guard let resolved = try? account.balanceAccount()?.version else {
                target = nil
                restoredAccountKey = nil
                return
            }
            currentVersion = resolved
        } else {
            currentVersion = nil
        }

        let accountKey = "\(account.revision)|\(currentVersion ?? "")"
        if restoredAccountKey == accountKey {
            return
        }

        guard let fileURL else {
            target = nil
            storageIssue = "本机存储目录不可用。"
            return
        }
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            target = nil
            storageIssue = nil
            restoredAccountKey = accountKey
            return
        }
        do {
            let data = try Data(contentsOf: fileURL)
            let saved = try JSONDecoder().decode(CurriculumTarget.self, from: data)
            storageIssue = nil
            if let savedVersion = saved.accountVersion {
                target = (savedVersion == currentVersion) ? saved : nil
            } else {
                target = saved
            }
            restoredAccountKey = accountKey
        } catch {
            target = nil
            storageIssue = "已保存的培养方案目标无法读取，可重新选择。"
            restoredAccountKey = nil
        }
    }

    func save(
        cohort: String,
        collegeId: String,
        majorId: String,
        directionCode: String?,
        account: SchoolAccountModel
    ) throws {
        guard !account.isChanging else { throw CurriculumTargetError.accountUnavailable }
        guard account.status != .loading, account.status != .unavailable, account.status != .corrupted else {
            throw CurriculumTargetError.accountUnavailable
        }
        let accountVersion: String?
        if account.hasSavedAccount {
            guard let resolved = try? account.balanceAccount()?.version else {
                throw CurriculumTargetError.accountUnavailable
            }
            accountVersion = resolved
        } else {
            accountVersion = nil
        }
        guard fileURL != nil else { throw CurriculumTargetError.storage }
        let preservedManual: [String: String] = {
            guard let current = target,
                  current.cohort == cohort,
                  current.collegeId == collegeId,
                  current.majorId == majorId,
                  current.accountVersion == accountVersion else {
                return [:]
            }
            return current.manualCategories
        }()
        let value = CurriculumTarget(
            cohort: cohort,
            collegeId: collegeId,
            majorId: majorId,
            directionCode: directionCode,
            accountVersion: accountVersion,
            manualCategories: preservedManual
        )
        try persist(value)
        pendingClear = false
        storageIssue = nil
        target = value
        restoredAccountKey = "\(account.revision)|\(accountVersion ?? "")"
    }

    func setManualCategory(_ categoryKey: String?, for courseKey: String) throws {
        let trimmedCourse = courseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCourse.isEmpty, !pendingClear, let current = target else { return }
        var updated = current.manualCategories
        if let rawCategory = categoryKey?.trimmingCharacters(in: .whitespacesAndNewlines), !rawCategory.isEmpty {
            updated[trimmedCourse] = rawCategory
        } else {
            updated.removeValue(forKey: trimmedCourse)
        }
        guard updated != current.manualCategories else { return }
        let next = CurriculumTarget(
            cohort: current.cohort,
            collegeId: current.collegeId,
            majorId: current.majorId,
            directionCode: current.directionCode,
            accountVersion: current.accountVersion,
            manualCategories: updated
        )
        do {
            try persist(next)
            storageIssue = nil
            target = next
        } catch {
            storageIssue = "手动分类保存失败，请重试。"
            throw CurriculumTargetError.storage
        }
    }

    func clearManualCategories() throws {
        guard !pendingClear, let current = target, !current.manualCategories.isEmpty else { return }
        let next = CurriculumTarget(
            cohort: current.cohort,
            collegeId: current.collegeId,
            majorId: current.majorId,
            directionCode: current.directionCode,
            accountVersion: current.accountVersion,
            manualCategories: [:]
        )
        do {
            try persist(next)
            storageIssue = nil
            target = next
        } catch {
            storageIssue = "手动分类重置失败，请重试。"
            throw CurriculumTargetError.storage
        }
    }

    private func persist(_ value: CurriculumTarget) throws {
        guard let fileURL else { throw CurriculumTargetError.storage }
        do {
            let dir = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var dirURL = dir
            var dirValues = URLResourceValues()
            dirValues.isExcludedFromBackup = true
            try? dirURL.setResourceValues(dirValues)

            let encoded = try JSONEncoder().encode(value)
            try encoded.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            var targetURL = fileURL
            var fileValues = URLResourceValues()
            fileValues.isExcludedFromBackup = true
            try? targetURL.setResourceValues(fileValues)
        } catch {
            throw CurriculumTargetError.storage
        }
    }

    func clear() throws {
        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            do {
                try FileManager.default.removeItem(at: fileURL)
            } catch {
                if FileManager.default.fileExists(atPath: fileURL.path) {
                    storageIssue = "培养方案目标清除失败，请重试。"
                    throw CurriculumTargetError.storage
                }
            }
        }
        target = nil
        storageIssue = nil
        restoredAccountKey = nil
        pendingClear = false
    }

    func clearForAccountChange() throws {
        target = nil
        pendingClear = true
        do {
            try clear()
        } catch {
            throw SchoolAccountError.cleanup
        }
    }
}
