import SwiftUI

struct LibraryReadOnlyView: View {
    @Environment(SchoolAccountModel.self) private var account
    let openOfficial: () -> Void
    @State private var model = LibraryReadOnlyModel()

    var body: some View {
        PageScroll(maxWidth: 650) {
            VStack(alignment: .leading, spacing: 14) {
                PocketCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("唐岛湾图书馆").font(.headline)
                        Text("查看馆舍、日期与房间。预约请前往学校官方页面。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("同步图书馆") { model.start(account: account) }
                            .buttonStyle(.borderedProminent).disabled(model.busy || account.isChanging)
                        Button("打开官方预约网页", action: openOfficial).buttonStyle(.bordered)
                        if model.isAuthorized { Button("退出本次登录") { model.clear() } }
                    }
                }
                if let error = model.error {
                    StatePanel(title: "图书馆读取提示", detail: error, icon: "exclamationmark.circle")
                }
                if model.busy { BusyPanel(title: "正在读取图书馆数据") }
                if let filters = model.visibleFilters {
                    PocketCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Picker("馆舍", selection: Binding(get: { model.building?.id ?? "" }, set: { model.select(building: $0) })) {
                                ForEach(filters.buildings) { Text($0.name).tag($0.id) }
                            }
                            Picker("日期", selection: Binding(get: { model.date ?? "" }, set: { model.select(date: $0) })) {
                                ForEach(filters.dates, id: \.self) { Text($0).tag($0) }
                            }
                            if let rooms = model.visibleRooms {
                                if rooms.isEmpty { Text("该馆舍当天没有房间。") }
                                ForEach(rooms) { room in
                                    Text(room.floor.map { "\($0) 层 · \(room.name)" } ?? room.name)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("唐岛湾图书馆")
        .sheet(isPresented: Binding(get: { model.showWeb }, set: { _ in })) {
            NavigationStack {
                VStack {
                    if let webError = model.webError, let attempt = model.webAttempt {
                        StatePanel(title: "校方登录", detail: webError, icon: "exclamationmark.circle", actionLabel: "重新打开登录页") {
                            model.reloadWeb(attempt: attempt)
                        }
                    }
                    if let attempt = model.webAttempt {
                        LibraryLoginWebView(failed: { model.webFailed($0, attempt: attempt) }) { token, alreadySeatToken in
                            model.acceptWeb(token, alreadySeatToken: alreadySeatToken, attempt: attempt)
                        }.id(attempt.id)
                    }
                }
                .navigationTitle("图书馆校园登录")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { model.clear() } } }
            }.interactiveDismissDisabled()
        }
        .onChange(of: account.revision) { _, _ in model.clear() }
        .onChange(of: account.isChanging) { _, changing in if changing { model.clear() } }
        .onDisappear { model.clear() }
    }
}
