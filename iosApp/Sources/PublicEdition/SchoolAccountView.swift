import SwiftUI

struct SchoolAccountView: View {
    @Environment(SchoolAccountModel.self) private var account
    let timetable: TimetableModel
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var message: String?
    @State private var messageIsError = false
    @State private var confirmDelete = false
    @State private var confirmCorrupted = false
    @State private var secureFieldsID = UUID()
    @State private var submitting = false
    @State private var retryingCleanup = false
    @State private var cleanupFeedback: String?
    @State private var cleanupFailed = false
    @State private var draftRevision: Int?
    @State private var confirmationRevision: Int?
    @State private var fieldError: Field?
    @State private var usernameError = ""
    @State private var passwordError = ""
    @State private var confirmationError = ""
    @FocusState private var focusedField: Field?
    private enum Field: Hashable { case username, password, confirmation }
    private var isBusy: Bool { submitting || account.isChanging || retryingCleanup || timetable.session == .clearing }
    private var canChangeAccount: Bool { !isBusy && !account.cleanupRequired && timetable.session != .cleanupRequired }

    var body: some View {
        PageScroll(maxWidth: 650) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("账号状态").font(.headline)
                        switch account.status {
                        case .loading: Text("正在读取本机账号")
                        case .missing: Text("未设置")
                        case .saved: Text("已保存 · 尚未验证 · \(account.maskedUsername ?? "***")")
                        case .corrupted: Text("本机账号数据损坏，无法读取。")
                        case .unavailable: Text(account.keychainFailure.message)
                        }
                        Text("账号和密码保存在本机钥匙串。公开版保留已有账号数据的管理功能，校内认证已闭源。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if account.status == .unavailable {
                            Button("重试读取") { account.restore() }.disabled(isBusy)
                        }
                        if account.status == .corrupted {
                            Button("清除损坏的本机账号", role: .destructive) {
                                focusedField = nil
                                confirmationRevision = account.revision
                                confirmCorrupted = true
                            }.disabled(!canChangeAccount)
                        }
                        if account.cleanupRequired {
                            Button("重试清除账号缓存") {
                                guard !isBusy else { return }
                                retryingCleanup = true
                                cleanupFeedback = nil
                                focusedField = nil
                                Task {
                                    defer { retryingCleanup = false }
                                    let recovered = await account.recoverPendingCleanup(timetable: timetable)
                                    cleanupFailed = !recovered
                                    cleanupFeedback = recovered ? "账号缓存已清除，可继续操作。" : "账号缓存清除失败，请重试。"
                                }
                            }.disabled(isBusy)
                        } else if timetable.session == .cleanupRequired {
                            Button("重试清除课表缓存") {
                                guard !isBusy else { return }
                                retryingCleanup = true
                                cleanupFeedback = nil
                                focusedField = nil
                                Task {
                                    defer { retryingCleanup = false }
                                    do {
                                        try await timetable.clearSessionAndCache { }
                                        cleanupFailed = false
                                        cleanupFeedback = "课表缓存已清除，可重新保存账号。"
                                    } catch TimetableModel.AccountChangeError.busy {
                                        cleanupFailed = true
                                        cleanupFeedback = "课表操作进行中，请稍后重试清除缓存。"
                                    } catch {
                                        cleanupFailed = true
                                        cleanupFeedback = "课表缓存清除失败，请重试。"
                                    }
                                }
                            }.disabled(isBusy)
                        }
                        if let cleanupFeedback {
                            Label(cleanupFeedback, systemImage: cleanupFailed ? "exclamationmark.circle" : "checkmark.circle")
                                .font(.subheadline).foregroundStyle(cleanupFailed ? Color.red : Color.secondary)
                        }
                        Text("保存、更新或删除前会退出课表并清除校园课表缓存；导入课表和本机日程不受影响。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("登录信息").font(.headline)
                        TextField(account.hasSavedAccount ? "学校账号（留空使用已保存账号）" : "学校账号", text: $username)
                            .textFieldStyle(.roundedBorder)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focusedField, equals: .username)
                            .submitLabel(.next).onSubmit { focusedField = .password }
                            .disabled(isBusy)
                        if fieldError == .username { fieldErrorText(usernameError) }
                        VStack {
                            SecureField(account.hasSavedAccount ? "新密码" : "密码", text: $password).focused($focusedField, equals: .password)
                                .textFieldStyle(.roundedBorder)
                                .submitLabel(.next).onSubmit { focusedField = .confirmation }
                            if fieldError == .password { fieldErrorText(passwordError) }
                            SecureField("确认密码", text: $confirmation).focused($focusedField, equals: .confirmation)
                                .textFieldStyle(.roundedBorder)
                                .submitLabel(.done).onSubmit { submit() }
                            if fieldError == .confirmation { fieldErrorText(confirmationError) }
                        }.id(secureFieldsID).disabled(isBusy)
                        HStack(spacing: 12) {
                            Button(action: submit) {
                                Text("保存")
                                    .opacity(isBusy ? 0 : 1)
                                    .overlay {
                                        if isBusy {
                                            ProgressView().controlSize(.small).tint(.white)
                                        }
                                    }
                            }
                            .pocketPrimaryButton()
                            .disabled(!canChangeAccount || account.status == .loading || account.status == .unavailable || account.status == .corrupted)
                            if account.hasSavedAccount {
                                Button("删除账号", role: .destructive) {
                                    focusedField = nil
                                    confirmationRevision = account.revision
                                    confirmDelete = true
                                }.disabled(!canChangeAccount)
                            }
                        }
                        Group {
                            if let message {
                                Label(message, systemImage: messageIsError ? "exclamationmark.circle" : "checkmark.circle")
                                    .font(.subheadline).foregroundStyle(messageIsError ? Color.red : Color.secondary)
                            } else {
                                Color.clear
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                    }
                }
            }
        }
        .navigationTitle("学校账号")
        .navigationBarTitleDisplayMode(.inline)
        .alert("删除本机保存的学校账号？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) {
                guard let revision = confirmationRevision else { return }
                perform(success: "已删除本机账号。") {
                    try await account.delete(timetable: timetable, expectedRevision: revision)
                }
            }.disabled(!canChangeAccount)
            Button("取消", role: .cancel) {}
        } message: { Text("将先退出课表并清除校园课表缓存。") }
        .confirmationDialog("清除损坏的本机账号？", isPresented: $confirmCorrupted, titleVisibility: .visible) {
            Button("清除损坏账号", role: .destructive) {
                guard let revision = confirmationRevision, revision == account.revision else { return }
                perform(success: "已清除损坏的本机账号。") {
                    try await account.clearCorrupted(timetable: timetable)
                }
            }.disabled(!canChangeAccount)
            Button("取消", role: .cancel) {}
        } message: { Text("将先退出课表并清除校园课表缓存，随后可重新保存账号。") }
        .onChange(of: focusedField) { _, field in
            if field != nil && draftRevision == nil { draftRevision = account.revision }
        }
        .onChange(of: username) { _, value in
            if !value.isEmpty && draftRevision == nil { draftRevision = account.revision }
        }
        .onChange(of: password) { _, value in
            if !value.isEmpty && draftRevision == nil { draftRevision = account.revision }
        }
        .onChange(of: confirmation) { _, value in
            if !value.isEmpty && draftRevision == nil { draftRevision = account.revision }
        }
        .onChange(of: account.revision) { _, _ in
            let hadDraft = draftRevision != nil || confirmDelete || confirmCorrupted
            username = ""
            clearSecureFields()
            draftRevision = nil
            confirmationRevision = nil
            confirmDelete = false
            confirmCorrupted = false
            fieldError = nil
            if hadDraft && !submitting {
                messageIsError = true
                message = "学校账号已更改，请重新输入。"
            }
        }
        .onChange(of: timetable.session) { _, session in
            if session == .cleanupRequired && !cleanupFailed { cleanupFeedback = nil }
        }
        .onDisappear {
            username = ""
            clearSecureFields()
            draftRevision = nil
            confirmationRevision = nil
            confirmDelete = false
            confirmCorrupted = false
        }
    }

    private func fieldErrorText(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(.red)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func submit() {
        guard canChangeAccount, account.status != .loading, account.status != .unavailable,
              account.status != .corrupted else { return }
        let revision = draftRevision ?? account.revision
        fieldError = nil
        message = nil
        let trimmedUsername = username.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedUsername.isEmpty && !account.hasSavedAccount {
            usernameError = "请填写学校账号。"
            fieldError = .username; focusedField = .username; return
        }
        if !trimmedUsername.isEmpty && SchoolAccountModel.normalizeAccountUsername(username) == nil {
            usernameError = "账号格式不正确（1–128 个字符，不含空白或控制字符）。"
            fieldError = .username; focusedField = .username; return
        }
        if password.isEmpty {
            passwordError = "请填写密码。"
            fieldError = .password; focusedField = .password; return
        }
        if !SchoolAccountModel.isValidPassword(password) {
            clearSecureFields()
            passwordError = "密码长度为 1–512 个字符，且不能包含空字符。"
            fieldError = .password
            focusedField = .password
            return
        }
        if confirmation.isEmpty {
            confirmationError = "请确认密码。"; fieldError = .confirmation; focusedField = .confirmation; return
        }
        if confirmation != password {
            clearSecureFields()
            confirmationError = "两次输入的密码不一致，请重新输入。"
            fieldError = .confirmation
            focusedField = .password
            return
        }
        let submittedUsername = username
        let submittedPassword = password
        let submittedConfirmation = confirmation
        perform(success: "账号已保存在本机。", clearUsername: true) {
            try await account.save(username: submittedUsername, password: submittedPassword,
                                   confirmation: submittedConfirmation, timetable: timetable,
                                   expectedRevision: revision)
        }
    }

    private func perform(success: String, clearUsername: Bool = false,
                         operation: @escaping @MainActor () async throws -> Void) {
        guard canChangeAccount else { return }
        submitting = true
        message = nil
        focusedField = nil
        Task {
            defer {
                clearSecureFields()
                submitting = false
            }
            do {
                try await operation()
                if clearUsername { username = "" }
                draftRevision = nil
                confirmationRevision = nil
                messageIsError = false
                message = success
            } catch {
                if case SchoolAccountError.accountChanged = error {
                    username = ""
                    draftRevision = nil
                }
                messageIsError = true
                message = description(error)
            }
        }
    }

    private func clearSecureFields() {
        focusedField = nil
        password = ""
        confirmation = ""
        secureFieldsID = UUID()
    }

    private func description(_ error: Error) -> String {
        switch error {
        case SchoolAccountError.invalid: "请填写账号和密码。"
        case SchoolAccountError.invalidAccount: "账号格式不正确（1–128 个字符，不含空白或控制字符）；账号未更改。"
        case SchoolAccountError.invalidPassword: "密码长度为 1–512 个字符，且不能包含空字符；账号未更改。"
        case SchoolAccountError.mismatch: "两次输入的密码不一致。"
        case SchoolAccountError.accountChanged: "学校账号已更改，请重新输入或重新确认；账号未更改。"
        case SchoolAccountError.busy: "课表登录或账号操作进行中，请先关闭登录流程后重试；账号未更改。"
        case SchoolAccountError.cleanup: "账号缓存清除失败，请重试清除后再更改账号；账号未更改。"
        case SchoolAccountError.keychain(let failure): "\(failure.message) 账号未更改。"
        default: "钥匙串读取或保存失败，请重试；账号未更改。"
        }
    }
}
