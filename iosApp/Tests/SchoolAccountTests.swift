import XCTest
import Security
@testable import UPCPocket

@MainActor final class SchoolAccountTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "SchoolAccountTests.\(UUID())")! }

    func testKeychainFailureClassificationAndRestoreRetry() {
        let cases: [(OSStatus, SchoolAccountKeychainFailure)] = [
            (errSecInteractionNotAllowed, .interactionNotAllowed),
            (errSecMissingEntitlement, .missingEntitlement),
            (errSecNotAvailable, .other),
        ]
        let vault = MemoryAccountVault()
        let account = SchoolAccountModel(vault: vault)
        for (status, expected) in cases {
            let failure = SchoolAccountKeychainFailure(status: status)
            XCTAssertEqual(failure, expected)
            vault.readError = SchoolAccountError.keychain(failure)
            account.restore()
            XCTAssertEqual(account.status, .unavailable)
            XCTAssertEqual(account.keychainFailure, expected)
            XCTAssertNil(account.maskedUsername)
            XCTAssertThrowsError(try account.credentialForLogin())
        }
        XCTAssertTrue(SchoolAccountKeychainFailure.interactionNotAllowed.message.contains("解锁"))
        XCTAssertFalse(SchoolAccountKeychainFailure.missingEntitlement.message.contains("解锁"))
        XCTAssertFalse(SchoolAccountKeychainFailure.other.message.contains("解锁"))
        vault.readError = nil
        account.restore()
        XCTAssertEqual(account.status, .missing)
        XCTAssertEqual(account.keychainFailure, .other)
    }

    func testKeychainWriteFailurePreservesReason() async {
        let vault = MemoryAccountVault()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: AccountTimetableService(), defaults: defaults())
        account.restore()
        vault.writeError = SchoolAccountError.keychain(.missingEntitlement)
        do {
            try await account.save(username: "synthetic", password: "synthetic", confirmation: "synthetic", timetable: timetable)
            XCTFail("Expected keychain failure")
        } catch SchoolAccountError.keychain(let failure) {
            XCTAssertEqual(failure, .missingEntitlement)
        } catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(account.status, .missing)
        XCTAssertNil(vault.value)
    }

    func testTimetableGateIsSharedAndInvalidationPreventsReuse() throws {
        let token = SchoolAccountAuthorizationToken()
        let gate = try XCTUnwrap(token.timetableAuthorization())
        XCTAssertTrue(gate === token.timetableAuthorization())
        var performed = false
        XCTAssertTrue(token.performIfValid { performed = true })
        XCTAssertTrue(performed)
        XCTAssertTrue(token.performIfValid { XCTAssertTrue(token.isValid()) })
        token.invalidate()
        XCTAssertNil(token.timetableAuthorization())
        XCTAssertFalse(token.performIfValid { XCTFail("Invalid token ran an action") })
        token.invalidate()
    }

    func testTimetableGateDoesNotRetainToken() throws {
        var token: SchoolAccountAuthorizationToken? = SchoolAccountAuthorizationToken()
        weak var weakToken = token
        let gate = try XCTUnwrap(token?.timetableAuthorization())
        token = nil
        XCTAssertNil(weakToken)
        withExtendedLifetime(gate) {}
    }

    func testSaveRestoreChangeAndDelete() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let timetable = TimetableModel(service: service, defaults: defaults())
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        try await account.save(username: "  synthetic-user  ", password: " synthetic-secret ", confirmation: " synthetic-secret ", timetable: timetable)
        let reopened = SchoolAccountModel(vault: vault)
        reopened.restore()
        XCTAssertTrue(reopened.hasSavedAccount)
        XCTAssertEqual(try reopened.credentialForLogin()?.username, "synthetic-user")
        XCTAssertEqual(try reopened.credentialForLogin()?.password, " synthetic-secret ")
        try await reopened.save(username: "synthetic-other", password: "changed-secret", confirmation: "changed-secret", timetable: timetable)
        XCTAssertEqual(try reopened.credentialForLogin()?.username, "synthetic-other")
        try await reopened.save(username: "synthetic-other", password: "new-secret", confirmation: "new-secret", timetable: timetable)
        XCTAssertEqual(try reopened.credentialForLogin()?.password, "new-secret")
        try await reopened.delete(timetable: timetable)
        XCTAssertNil(try reopened.credentialForLogin())
        XCTAssertEqual(service.signOutCount, 4)
    }

    func testBlankUsernameChangesOnlySavedPassword() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()
        try await account.save(username: "synthetic-user", password: "old-secret", confirmation: "old-secret", timetable: timetable)
        let oldVersion = try XCTUnwrap(vault.value?.version)
        let oldToken = try XCTUnwrap(account.authorizationToken())
        try await account.save(username: "  \n", password: "new-secret", confirmation: "new-secret", timetable: timetable)
        XCTAssertEqual(vault.value?.credential.username, "synthetic-user")
        XCTAssertEqual(vault.value?.credential.password, "new-secret")
        XCTAssertNotEqual(vault.value?.version, oldVersion)
        XCTAssertFalse(oldToken.isValid())
        XCTAssertEqual(account.maskedUsername, "s***r")
        XCTAssertEqual(service.signOutCount, 2)
    }

    func testBlankUsernameRequiresSameSavedAccountBeforeCleanup() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()
        let reads = vault.readCount
        do { try await account.save(username: "", password: "one", confirmation: "two", timetable: timetable); XCTFail() }
        catch SchoolAccountError.mismatch {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(vault.readCount, reads)
        do { try await account.save(username: "", password: "secret", confirmation: "secret", timetable: timetable); XCTFail() }
        catch SchoolAccountError.invalid {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(service.signOutCount, 0)
        XCTAssertEqual(vault.writeCount, 0)

        try await account.save(username: "first", password: "old", confirmation: "old", timetable: timetable)
        let changed = SchoolAccountRecord(credential: SchoolAccountCredential(username: "other", password: "other-secret"), version: UUID().uuidString)
        try vault.write(changed)
        let writes = vault.writeCount
        do { try await account.save(username: "", password: "new", confirmation: "new", timetable: timetable); XCTFail() }
        catch SchoolAccountError.accountChanged {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(service.signOutCount, 1)
        XCTAssertEqual(vault.writeCount, writes)
        XCTAssertEqual(vault.value?.version, changed.version)
        XCTAssertEqual(vault.value?.credential.username, "other")
    }

    func testBlankUsernameRejectsDeletedOrUnreadableAccountBeforeCleanup() async throws {
        for unreadable in [false, true] {
            let vault = MemoryAccountVault()
            let service = AccountTimetableService()
            let account = SchoolAccountModel(vault: vault)
            let timetable = TimetableModel(service: service, defaults: defaults())
            account.restore()
            try await account.save(username: "first", password: "old", confirmation: "old", timetable: timetable)
            if unreadable { vault.failRead = true } else { vault.value = nil }
            do { try await account.save(username: "", password: "new", confirmation: "new", timetable: timetable); XCTFail() }
            catch SchoolAccountError.invalid where !unreadable {}
            catch SchoolAccountError.unavailable where unreadable {}
            catch { XCTFail("Unexpected error: \(error)") }
            XCTAssertEqual(service.signOutCount, 1)
            XCTAssertEqual(vault.writeCount, 1)
            if unreadable { XCTAssertEqual(vault.value?.credential.password, "old") }
        }
    }

    func testBlankUsernameDoesNotOverwriteAccountChangedDuringCleanup() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()
        try await account.save(username: "first", password: "old", confirmation: "old", timetable: timetable)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.onSignOut = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(())
        }
        let changing = Task { try await account.save(username: "", password: "new", confirmation: "new", timetable: timetable) }
        for await _ in entered.stream {}
        let changed = SchoolAccountRecord(credential: SchoolAccountCredential(username: "other", password: "other-secret"), version: UUID().uuidString)
        try vault.write(changed)
        let writes = vault.writeCount
        release.continuation.finish()
        do { try await changing.value; XCTFail() }
        catch SchoolAccountError.accountChanged {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(vault.writeCount, writes)
        XCTAssertEqual(vault.value?.version, changed.version)
        XCTAssertEqual(vault.value?.credential.password, "other-secret")
        XCTAssertEqual(account.maskedUsername, "o***r")
        XCTAssertEqual(timetable.session, .signedOut)
    }

    func testStaleRevisionRejectsSaveAndDeleteBeforeCleanupThenAllowsCurrentRevision() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()
        try await account.save(username: "first", password: "old", confirmation: "old", timetable: timetable)
        let stale = account.revision
        let replacement = SchoolAccountRecord(credential: SchoolAccountCredential(username: "second", password: "second-secret"), version: UUID().uuidString)
        try vault.write(replacement)
        let writes = vault.writeCount
        do { try await account.save(username: "draft", password: "new", confirmation: "new", timetable: timetable, expectedRevision: stale); XCTFail() }
        catch SchoolAccountError.accountChanged {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(service.signOutCount, 1)
        XCTAssertEqual(vault.writeCount, writes)
        XCTAssertEqual(vault.value?.version, replacement.version)
        do { try await account.delete(timetable: timetable, expectedRevision: stale); XCTFail() }
        catch SchoolAccountError.accountChanged {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(service.signOutCount, 1)
        XCTAssertEqual(vault.value?.version, replacement.version)
        try await account.save(username: "", password: "updated", confirmation: "updated", timetable: timetable, expectedRevision: account.revision)
        XCTAssertEqual(vault.value?.credential.username, "second")
        XCTAssertEqual(vault.value?.credential.password, "updated")
        try await account.delete(timetable: timetable, expectedRevision: account.revision)
        XCTAssertNil(vault.value)
        XCTAssertEqual(service.signOutCount, 3)
    }

    func testExpectedRevisionProtectsDeleteDuringCleanup() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()
        try await account.save(username: "first", password: "old", confirmation: "old", timetable: timetable)
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.onSignOut = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(())
        }
        let expected = account.revision
        let deleting = Task { try await account.delete(timetable: timetable, expectedRevision: expected) }
        for await _ in entered.stream {}
        let replacement = SchoolAccountRecord(credential: SchoolAccountCredential(username: "second", password: "second-secret"), version: UUID().uuidString)
        try vault.write(replacement)
        release.continuation.finish()
        do { try await deleting.value; XCTFail() }
        catch SchoolAccountError.accountChanged {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(vault.value?.version, replacement.version)
        XCTAssertEqual(account.maskedUsername, "s***d")
        XCTAssertEqual(timetable.session, .signedOut)
    }

    func testCleanupRequiredCanRetrySameRevisionWithoutWritingOnFailure() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()
        try await account.save(username: "first", password: "old", confirmation: "old", timetable: timetable)
        let expected = account.revision
        service.signOutResult = .failure(.storage)
        do { try await account.save(username: "", password: "new", confirmation: "new", timetable: timetable, expectedRevision: expected); XCTFail() }
        catch SchoolAccountError.cleanup {} catch { XCTFail("Unexpected error: \(error)") }
        XCTAssertEqual(timetable.session, .cleanupRequired)
        XCTAssertEqual(vault.value?.credential.password, "old")
        XCTAssertEqual(account.revision, expected)
        service.signOutResult = .success(())
        try await account.save(username: "", password: "new", confirmation: "new", timetable: timetable, expectedRevision: expected)
        XCTAssertEqual(timetable.session, .signedOut)
        XCTAssertEqual(vault.value?.credential.password, "new")
        XCTAssertEqual(service.signOutCount, 3)
    }

    func testRevisionStaysStableForRepeatedRestoreAndDetectsExternalChanges() async throws {
        let vault = MemoryAccountVault()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: AccountTimetableService(), defaults: defaults())
        account.restore()
        try await account.save(username: "synthetic-user", password: "secret", confirmation: "secret", timetable: timetable)
        let savedRevision = account.revision
        let savedToken = try XCTUnwrap(account.authorizationToken())
        account.restore(); account.restore()
        XCTAssertTrue(savedToken.isValid())
        let validOnWorker = await Task.detached { savedToken.isValid() }.value
        XCTAssertTrue(validOnWorker)
        XCTAssertEqual(account.revision, savedRevision)
        XCTAssertEqual(account.maskedUsername, "s***r")
        try vault.write(SchoolAccountRecord(credential: SchoolAccountCredential(username: "external", password: "secret"), version: UUID().uuidString))
        account.restore()
        XCTAssertGreaterThan(account.revision, savedRevision)
        XCTAssertFalse(savedToken.isValid())
        let invalidOnWorker = await Task.detached { savedToken.isValid() }.value
        XCTAssertFalse(invalidOnWorker)
        let externalToken = try XCTUnwrap(account.authorizationToken())
        let externalRevision = account.revision
        vault.failRead = true
        account.restore()
        XCTAssertGreaterThan(account.revision, externalRevision)
        XCTAssertFalse(externalToken.isValid())
        let failedRevision = account.revision
        account.restore()
        XCTAssertEqual(account.revision, failedRevision)
        vault.failRead = false
        vault.value = nil
        account.restore()
        XCTAssertFalse(account.hasSavedAccount)
        XCTAssertNil(try account.credentialForLogin())
    }

    func testCorruptAccountRequiresConfirmationAndCleanupBeforeDeletion() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        vault.corrupted = true
        account.restore()
        XCTAssertEqual(account.status, .corrupted)
        service.signOutResult = .failure(.storage)
        do { try await account.clearCorrupted(timetable: timetable); XCTFail() } catch {}
        XCTAssertTrue(vault.corrupted)
        service.signOutResult = .success(())
        try await account.clearCorrupted(timetable: timetable)
        XCTAssertFalse(vault.corrupted)
        XCTAssertEqual(account.status, .missing)
        XCTAssertEqual(service.signOutCount, 2)
        vault.failRead = true
        account.restore()
        do { try await account.clearCorrupted(timetable: timetable); XCTFail() } catch {}
        XCTAssertEqual(service.signOutCount, 2)
    }

    func testMismatchAndReadFailureDoNotClearOrWrite() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let model = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        model.restore()
        do { try await model.save(username: "synthetic", password: "one", confirmation: "two", timetable: timetable); XCTFail() } catch {}
        XCTAssertEqual(service.signOutCount, 0)
        vault.failRead = true
        model.restore()
        XCTAssertThrowsError(try model.credentialForLogin())
        do { try await model.save(username: "synthetic", password: "one", confirmation: "one", timetable: timetable); XCTFail() } catch {}
        XCTAssertEqual(service.signOutCount, 0)
        XCTAssertEqual(vault.writeCount, 0)
    }

    func testCleanupFailureAndPendingCleanupRestart() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let sharedDefaults = defaults()
        let timetable = TimetableModel(service: service, defaults: sharedDefaults)
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        service.signOutResult = .failure(.storage)
        do { try await account.save(username: "synthetic", password: "secret", confirmation: "secret", timetable: timetable); XCTFail() } catch {}
        XCTAssertEqual(vault.writeCount, 0)
        XCTAssertEqual(timetable.session, .cleanupRequired)
        service.signOutResult = .success(())
        let restarted = TimetableModel(service: service, defaults: sharedDefaults)
        await restarted.restore()
        XCTAssertEqual(service.signOutCount, 2)
        XCTAssertEqual(restarted.session, .signedOut)
        XCTAssertFalse(account.hasSavedAccount)
    }

    func testLateCachedWeekCannotReturnAfterAccountChange() async throws {
        let service = AccountTimetableService()
        let term = TermID(year: "synthetic", term: "1")
        let selection = WeekSelection(term: term, number: 1)
        let week = SchoolWeek(selection: selection, days: ["2025-09-01", "2025-09-02", "2025-09-03", "2025-09-04", "2025-09-05", "2025-09-06", "2025-09-07"], courses: [], fetchedAt: .now)
        service.indexResult = .success(SchoolIndex(terms: [SchoolTerm(id: term, label: "test", startDate: "2025-09-01", totalWeeks: 1)], currentTerm: term, reportedWeek: 1))
        service.weekResult = .success(week)
        let timetable = TimetableModel(service: service, defaults: defaults(), now: { CampusClock.date("2025-09-01")! })
        await timetable.restore()
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.onWeek = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(week)
        }
        let old = Task { await timetable.loadToday(on: "2025-09-01", force: true) }
        for await _ in entered.stream {}
        let account = SchoolAccountModel(vault: MemoryAccountVault())
        account.restore()
        try await account.save(username: "synthetic", password: "secret", confirmation: "secret", timetable: timetable)
        release.continuation.finish()
        await old.value
        XCTAssertNil(timetable.today.value)
        XCTAssertNil(timetable.week.value)
    }

    func testWriteFailureAndConcurrentAuthenticationAreBlocked() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let timetable = TimetableModel(service: service, defaults: defaults())
        let account = SchoolAccountModel(vault: vault)
        account.restore()
        let entered = AsyncStream<Void>.makeStream()
        let release = AsyncStream<Void>.makeStream()
        service.onSignOut = {
            entered.continuation.finish()
            for await _ in release.stream {}
            return .success(())
        }
        vault.failWrite = true
        let oldToken = try XCTUnwrap(account.authorizationToken())
        let changing = Task { try await account.save(username: "synthetic", password: "secret", confirmation: "secret", timetable: timetable) }
        for await _ in entered.stream {}
        XCTAssertFalse(oldToken.isValid())
        XCTAssertNil(account.authorizationToken())
        XCTAssertThrowsError(try account.credentialForLogin())
        await timetable.beginLogin()
        XCTAssertEqual(service.loginCount, 0)
        release.continuation.finish()
        do { try await changing.value; XCTFail() } catch {}
        XCTAssertFalse(account.hasSavedAccount)
        XCTAssertEqual(timetable.session, .signedOut)
    }

    func testAccountAndPasswordFormatValidationMatchesAndroid() async throws {
        let vault = MemoryAccountVault()
        let service = AccountTimetableService()
        let account = SchoolAccountModel(vault: vault)
        let timetable = TimetableModel(service: service, defaults: defaults())
        account.restore()

        for badUser in ["bad user", "bad\nuser", "bad\u{0007}user", String(repeating: "a", count: 129)] {
            do {
                try await account.save(username: badUser, password: "secret", confirmation: "secret", timetable: timetable)
                XCTFail("Expected invalidAccount for \(badUser.count)")
            } catch SchoolAccountError.invalidAccount {}
        }
        for badPassword in ["pass\u{0000}word", String(repeating: "p", count: 513)] {
            do {
                try await account.save(username: "20240001", password: badPassword, confirmation: badPassword, timetable: timetable)
                XCTFail("Expected invalidPassword")
            } catch SchoolAccountError.invalidPassword {}
        }
        XCTAssertEqual(vault.writeCount, 0)
        XCTAssertEqual(service.signOutCount, 0)

        let maxUser = String(repeating: "u", count: 128)
        let maxPass = "  " + String(repeating: "p", count: 510)
        try await account.save(username: maxUser, password: maxPass, confirmation: maxPass, timetable: timetable)
        XCTAssertEqual(try account.credentialForLogin()?.username, maxUser)
        XCTAssertEqual(try account.credentialForLogin()?.password, maxPass)
    }

    func testPendingCleanupPersistsAcrossRestartBlocksReadsAndRecovers() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("account-cleanup-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let cleanupFile = tempDir.appendingPathComponent("cleanup-pending.v1")

        let vault = MemoryAccountVault()
        let sharedDefaults = defaults()
        let service = AccountTimetableService()
        let timetable = TimetableModel(service: service, defaults: sharedDefaults)
        let account = SchoolAccountModel(vault: vault, cleanupStore: FileSchoolAccountCleanupStore(fileURL: cleanupFile))
        account.restore()
        try await account.save(username: "20240001", password: "old", confirmation: "old", timetable: timetable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cleanupFile.path))

        service.signOutResult = .failure(.storage)
        do {
            try await account.save(username: "20240002", password: "new", confirmation: "new", timetable: timetable)
            XCTFail("Expected cleanup failure")
        } catch SchoolAccountError.cleanup {}

        XCTAssertTrue(FileManager.default.fileExists(atPath: cleanupFile.path))
        XCTAssertEqual(try tempDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertEqual(try cleanupFile.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        var cleanupCallbackCount = 0
        let restartedTimetable = TimetableModel(service: service, defaults: sharedDefaults)
        let restarted = SchoolAccountModel(vault: vault, cleanupStore: FileSchoolAccountCleanupStore(fileURL: cleanupFile))
        restarted.onAccountCleanup = { cleanupCallbackCount += 1 }
        restarted.restore()

        XCTAssertTrue(restarted.cleanupRequired)
        XCTAssertFalse(restarted.hasSavedAccount)
        XCTAssertNil(restarted.authorizationToken())
        XCTAssertThrowsError(try restarted.credentialForLogin())
        XCTAssertThrowsError(try restarted.balanceAccount())
        let stillFailed = await restarted.recoverPendingCleanup(timetable: restartedTimetable)
        XCTAssertFalse(stillFailed)
        XCTAssertTrue(restarted.cleanupRequired)

        service.signOutResult = .success(())
        let recovered = await restarted.recoverPendingCleanup(timetable: restartedTimetable)
        XCTAssertTrue(recovered)
        XCTAssertGreaterThanOrEqual(cleanupCallbackCount, 1)
        XCTAssertFalse(restarted.cleanupRequired)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cleanupFile.path))
        XCTAssertTrue(restarted.hasSavedAccount)
        XCTAssertNotNil(restarted.authorizationToken())
        XCTAssertEqual(try restarted.credentialForLogin()?.username, "20240001")
    }
}

@MainActor private final class MemoryAccountVault: SchoolAccountVault {
    var value: SchoolAccountRecord?
    var corrupted = false
    var readError: Error?
    var writeError: Error?
    var failRead = false
    var failWrite = false
    var writeCount = 0
    var readCount = 0
    func read() throws -> SchoolAccountRecord? { readCount += 1; if let readError { throw readError }; if failRead { throw SchoolAccountError.unavailable }; if corrupted { throw SchoolAccountError.corrupted }; return value }
    func write(_ record: SchoolAccountRecord) throws {
        if let writeError { throw writeError }
        if failWrite { throw SchoolAccountError.unavailable }
        writeCount += 1; value = record
    }
    func delete() throws { value = nil; corrupted = false }
}

@MainActor private final class AccountTimetableService: TimetableService {
    var signOutResult: Result<Void, PocketIssue> = .success(())
    var indexResult: Result<SchoolIndex, PocketIssue> = .failure(.cacheMissing)
    var weekResult: Result<SchoolWeek, PocketIssue> = .failure(.cacheMissing)
    var onWeek: (() async -> Result<SchoolWeek, PocketIssue>)?
    var onSignOut: (() async -> Result<Void, PocketIssue>)?
    var signOutCount = 0
    var loginCount = 0
    func cachedIndex() async -> Result<SchoolIndex, PocketIssue> { indexResult }
    func cachedWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { weekResult }
    func cachedWeek(on day: String) async -> Result<SchoolWeek, PocketIssue> { if let onWeek { return await onWeek() }; return weekResult }
    func syncWeek(_ selection: WeekSelection) async -> Result<SchoolWeek, PocketIssue> { .failure(.cacheMissing) }
    func beginLogin() async -> Result<SchoolLogin, PocketIssue> { loginCount += 1; return .failure(.authRequired) }
    func signOut() async -> Result<Void, PocketIssue> {
        signOutCount += 1
        if let onSignOut { return await onSignOut() }
        return signOutResult
    }
    func time(for period: Int) -> BellTime? { nil }
}
