import SwiftUI

private enum CommunityAuthTab: String, CaseIterable, Identifiable {
    case login = "登录"
    case register = "注册"
    case reset = "找回密码"
    var id: String { rawValue }
}

/// Reusable login / register / password-reset sheet shared by Dining Reviews, Course Evaluations, and Settings.
struct CommunityAuthSheet: View {
    @Environment(\.dismiss) private var dismiss
    let auth: CommunityAuthModel
    var extraNotice: String? = nil
    var onSuccess: (CommunityUser) -> Void = { _ in }

    @State private var tab: CommunityAuthTab = .login
    @State private var email = ""
    @State private var code = ""
    @State private var nickname = ""
    @State private var password = ""
    @State private var busy = false
    @State private var sendingCode = false
    @State private var cooldown = 0
    @State private var errorMsg: String?
    @State private var infoMsg: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("此校园邮箱账号用于食堂评价与课程评价共用，与学校统一认证（CAS）密码相互独立，建议设置独立密码。服务端仅保存邮箱单向摘要，不保存明文邮箱。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    if let extraNotice, !extraNotice.isEmpty {
                        Text(extraNotice)
                            .font(.footnote)
                            .foregroundStyle(.tint)
                    }

                    if !auth.meta.smtpAvailable {
                        Text("当前服务端尚未开启邮件发信，注册验证码暂不可用。")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }

                    Picker("操作", selection: $tab) {
                        ForEach(CommunityAuthTab.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: tab) { _, _ in
                        errorMsg = nil
                        infoMsg = nil
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        TextField("学校邮箱（@s.upc.edu.cn / @upc.edu.cn）", text: $email)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.emailAddress)
                            .textContentType(.emailAddress)
                            .padding(12)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                            .onChange(of: email) { _, _ in errorMsg = nil }

                        if tab != .login {
                            HStack(spacing: 8) {
                                TextField("6 位验证码", text: $code)
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                    .padding(12)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                                    .onChange(of: code) { _, next in
                                        let filtered = String(next.filter(\.isNumber).prefix(6))
                                        if filtered != next { code = filtered }
                                        errorMsg = nil
                                    }

                                Button {
                                    sendCode()
                                } label: {
                                    if sendingCode {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Text(cooldown > 0 ? "\(cooldown)s" : "获取验证码")
                                            .font(.subheadline.weight(.medium))
                                    }
                                }
                                .pocketSecondaryButton()
                                .disabled(sendingCode || cooldown > 0)
                            }
                        }

                        if tab == .register {
                            TextField("评价昵称（2–16 字，食堂评价公开展示）", text: $nickname)
                                .padding(12)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                                .onChange(of: nickname) { _, next in
                                    if next.count > 16 { nickname = String(next.prefix(16)) }
                                    errorMsg = nil
                                }
                        }

                        SecureField(tab == .reset ? "新密码（8–72 位）" : "密码（8–72 位）", text: $password)
                            .textContentType(tab == .login ? .password : .newPassword)
                            .padding(12)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                            .onChange(of: password) { _, next in
                                if next.count > 72 { password = String(next.prefix(72)) }
                                errorMsg = nil
                            }
                    }

                    if let errorMsg {
                        Text(errorMsg).font(.footnote).foregroundStyle(.red)
                    }
                    if let infoMsg {
                        Text(infoMsg).font(.footnote).foregroundStyle(.tint)
                    }

                    Button {
                        submit()
                    } label: {
                        HStack(spacing: 8) {
                            if busy { ProgressView().controlSize(.small) }
                            Text(tab.rawValue)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .pocketPrimaryButton()
                    .disabled(busy)
                }
                .padding(20)
            }
            .navigationTitle("校园评价账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(busy)
                }
            }
            .task {
                await auth.hydrate()
            }
            .task(id: cooldown) {
                guard cooldown > 0 else { return }
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                cooldown -= 1
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func sendCode() {
        if let err = validateCommunityEmail(email, allowedDomains: auth.meta.allowedEmailDomains) {
            errorMsg = err
            return
        }
        sendingCode = true
        errorMsg = nil
        infoMsg = nil
        let purpose: CommunityOTPPurpose = tab == .register ? .register : .resetPassword
        Task {
            defer { sendingCode = false }
            switch await auth.sendVerificationCode(email: email, purpose: purpose) {
            case .success:
                cooldown = 60
                infoMsg = "如符合条件，验证码已发送至学校邮箱（10 分钟内有效）。"
            case .failure(let error):
                errorMsg = error.message
            }
        }
    }

    private func submit() {
        let validationError =
            validateCommunityEmail(email, allowedDomains: auth.meta.allowedEmailDomains) ??
            (tab != .login ? validateCommunityOtpCode(code) : nil) ??
            (tab == .register ? validateCommunityNickname(nickname) : nil) ??
            validateCommunityPassword(password)
        if let validationError {
            errorMsg = validationError
            return
        }
        busy = true
        infoMsg = nil
        Task {
            defer { busy = false }
            switch tab {
            case .login:
                switch await auth.login(email: email, password: password) {
                case .success(let user):
                    onSuccess(user)
                    dismiss()
                case .failure(let error):
                    errorMsg = error.message
                }
            case .register:
                switch await auth.register(email: email, code: code, nickname: nickname, password: password) {
                case .success(let user):
                    onSuccess(user)
                    dismiss()
                case .failure(let error):
                    errorMsg = error.message
                }
            case .reset:
                switch await auth.resetPassword(email: email, code: code, newPassword: password) {
                case .success:
                    infoMsg = "密码已重置，请使用新密码登录。"
                    password = ""
                    code = ""
                    tab = .login
                case .failure(let error):
                    errorMsg = error.message
                }
            }
        }
    }
}

/// Shared profile management section embedded inside Dining, Course Eval, and Settings account sheets.
struct CommunityAccountProfileSection: View {
    @Environment(\.appearance) private var appearance
    let user: CommunityUser
    let auth: CommunityAuthModel
    var onSignedOut: () -> Void = {}
    var onAccountDeleted: () -> Void = {}

    @State private var nickname = ""
    @State private var savingNick = false
    @State private var feedback: String?
    @State private var isError = false
    @State private var showDeleteDialog = false
    @State private var deletePassword = ""
    @State private var deleting = false
    @State private var deleteError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(user.accountKind.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(appearance.resolvedAccentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(appearance.resolvedAccentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                Text("食堂评价与课程评价共用")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                TextField("公开昵称（仅食堂评价展示）", text: $nickname)
                    .padding(10)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    .onChange(of: nickname) { _, next in
                        if next.count > 16 { nickname = String(next.prefix(16)) }
                    }
                Button {
                    saveNickname()
                } label: {
                    Text(savingNick ? "保存中…" : "保存")
                }
                .pocketSecondaryButton()
                .disabled(savingNick)
            }

            if let feedback {
                Text(feedback)
                    .font(.footnote)
                    .foregroundStyle(isError ? .red : appearance.resolvedAccentColor)
            }

            HStack(spacing: 10) {
                Button("退出登录") {
                    Task {
                        await auth.logout()
                        onSignedOut()
                    }
                }
                .pocketSecondaryButton()
                .frame(maxWidth: .infinity)

                Button("注销账号", role: .destructive) {
                    deletePassword = ""
                    deleteError = nil
                    showDeleteDialog = true
                }
                .pocketSecondaryButton()
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear { nickname = user.nickname }
        .onChange(of: user.nickname) { _, next in nickname = next }
        .sheet(isPresented: $showDeleteDialog) {
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    Text("注销后将永久移除你在食堂评价和课程评价中的全部评价、收藏、点赞及账号数据，无法恢复。此操作不影响学校统一认证（CAS）账号。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    SecureField("输入当前密码确认", text: $deletePassword)
                        .padding(12)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
                        .onChange(of: deletePassword) { _, next in
                            if next.count > 72 { deletePassword = String(next.prefix(72)) }
                            deleteError = nil
                        }
                    if let deleteError {
                        Text(deleteError).font(.footnote).foregroundStyle(.red)
                    }
                    Button(role: .destructive) {
                        confirmDelete()
                    } label: {
                        HStack(spacing: 8) {
                            if deleting { ProgressView().controlSize(.small) }
                            Text("永久注销")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(deleting || deletePassword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Spacer()
                }
                .padding(20)
                .navigationTitle("确认注销账号")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { showDeleteDialog = false }.disabled(deleting)
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }

    private func saveNickname() {
        savingNick = true
        feedback = nil
        Task {
            defer { savingNick = false }
            switch await auth.updateNickname(nickname) {
            case .success:
                isError = false
                feedback = "昵称已更新"
            case .failure(let error):
                isError = true
                feedback = error.message
            }
        }
    }

    private func confirmDelete() {
        deleting = true
        deleteError = nil
        Task {
            defer { deleting = false }
            switch await auth.deleteAccount(password: deletePassword) {
            case .success:
                showDeleteDialog = false
                onAccountDeleted()
            case .failure(let error):
                deleteError = error.message
            }
        }
    }
}

/// Standalone account sheet used from Settings -> 校园评价账号.
struct CommunityAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let auth: CommunityAuthModel

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let user = auth.user {
                        Text(user.nickname)
                            .font(.title2.bold())
                        CommunityAccountProfileSection(
                            user: user,
                            auth: auth,
                            onSignedOut: { dismiss() },
                            onAccountDeleted: { dismiss() }
                        )
                    } else {
                        Text("当前未登录校园评价账号。")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
            }
            .navigationTitle("校园评价账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
