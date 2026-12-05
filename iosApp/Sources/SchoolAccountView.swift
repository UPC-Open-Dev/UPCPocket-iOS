import SwiftUI

struct SchoolAccountView: View {
    @Environment(SchoolAccountModel.self) private var account
    let timetable: TimetableModel
    @State private var username = ""
    @State private var password = ""
    @State private var confirmation = ""
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var confirmCorrupted = false
    @State private var secureFieldsID = UUID()
    @State private var submitting = false
    @FocusState private var focusedField: Field?
    private enum Field: Hashable { case password, confirmation }
    private var isBusy: Bool { submitting || account.isChanging }

    var body: some View {
        PageScroll(maxWidth: 650) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("学校账号").font(.headline)
                        switch account.status {
                        case .loading: Text("正在读取本机账号")
                        case .missing: Text("尚未保存")
                        case .saved: Text("已保存 · 尚未验证 · \(account.maskedUsername ?? "***")")
                        case .corrupted: Text("本机账号数据损坏，无法读取。")
                        case .unavailable: Text("无法读取本机账号，请解锁设备后重试。")
                        }
                        Text("账号和密码只保存在本机钥匙串。保存不代表验证成功，各业务使用时仍需授权。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if account.status == .unavailable {
                            Button("重试读取") { account.restore() }.disabled(isBusy)
                        }
                        if account.status == .corrupted {
                            Button("清除损坏的本机账号", role: .destructive) {
                                focusedField = nil
                                confirmCorrupted = true
                            }.disabled(isBusy)
                        }
                        Text("保存、更新或删除前会退出课表并清除校园课表缓存；导入课表和本机日程不受影响。")
                            .font(.footnote).foregroundStyle(.secondary)
                        TextField("账号", text: $username)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .disabled(isBusy)
                        VStack {
                            SecureField("密码", text: $password).focused($focusedField, equals: .password)
                            SecureField("确认密码", text: $confirmation).focused($focusedField, equals: .confirmation)
                        }.id(secureFieldsID).disabled(isBusy)
                        Button(account.hasSavedAccount ? "更新账号或密码" : "保存账号") {
                            let submittedUsername = username
                            let submittedPassword = password
                            let submittedConfirmation = confirmation
                            perform(success: "已保存在本机，尚未验证。", clearUsername: true) {
                                try await account.save(username: submittedUsername, password: submittedPassword,
                                                       confirmation: submittedConfirmation, timetable: timetable)
                            }
                        }.buttonStyle(.borderedProminent)
                            .disabled(isBusy || account.status == .loading || account.status == .unavailable || account.status == .corrupted)
                        if account.hasSavedAccount {
                            Button("删除保存的账号", role: .destructive) {
                                focusedField = nil
                                confirmDelete = true
                            }.disabled(isBusy)
                        }
                        if isBusy { ProgressView("正在清除课表缓存") }
                        if let message { Text(message).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            }
        }
        .navigationTitle("学校账号")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("删除本机保存的学校账号？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除账号", role: .destructive) {
                perform(success: "已删除本机账号。") {
                    try await account.delete(timetable: timetable)
                }
            }.disabled(isBusy)
            Button("取消", role: .cancel) {}
        } message: { Text("将先退出课表并清除校园课表缓存。") }
        .confirmationDialog("清除损坏的本机账号？", isPresented: $confirmCorrupted, titleVisibility: .visible) {
            Button("清除损坏账号", role: .destructive) {
                perform(success: "已清除损坏的本机账号。") {
                    try await account.clearCorrupted(timetable: timetable)
                }
            }.disabled(isBusy)
            Button("取消", role: .cancel) {}
        } message: { Text("将先退出课表并清除校园课表缓存，随后可重新保存账号。") }
        .onDisappear { clearSecureFields() }
    }

    private func perform(success: String, clearUsername: Bool = false,
                         operation: @escaping @MainActor () async throws -> Void) {
        guard !isBusy else { return }
        submitting = true
        focusedField = nil
        Task {
            defer {
                clearSecureFields()
                submitting = false
            }
            do {
                try await operation()
                if clearUsername { username = "" }
                message = success
            } catch { message = description(error) }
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
        case SchoolAccountError.mismatch: "两次输入的密码不一致。"
        case SchoolAccountError.busy: "课表登录或账号操作进行中，请先关闭登录流程后重试；账号未更改。"
        case SchoolAccountError.cleanup: "课表缓存清除失败，请重试清除后再更改账号；账号未更改。"
        default: "钥匙串读取或保存失败，请解锁设备后重试；账号未更改。"
        }
    }
}
