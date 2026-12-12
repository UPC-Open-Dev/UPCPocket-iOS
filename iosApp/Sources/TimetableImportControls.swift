import SwiftUI
import UniformTypeIdentifiers

enum TimetableImportAction: Equatable { case file, paste }

private struct TimetableImportControls: ViewModifier {
    @Binding var requested: TimetableImportAction?
    let store: ImportedTimetableStore
    let didImport: () -> Void

    @State private var showingFiles = false
    @State private var showingPaste = false
    @State private var processing = false
    @State private var preview: V3TimetablePreview?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .onChange(of: requested) { _, action in
                guard let action else { return }
                requested = nil
                guard !processing else {
                    failure = "正在处理课表，请完成后重试。"
                    return
                }
                switch action {
                case .file: showingFiles = true
                case .paste: showingPaste = true
                }
            }
            .fileImporter(isPresented: $showingFiles, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    parse(.file(url))
                case .failure(let error):
                    failure = error.localizedDescription
                }
            }
            .sheet(isPresented: $showingPaste) {
                PasteTimetableView { input in parse(.text(input)) }
            }
            .alert("确认导入课表", isPresented: Binding(
                get: { preview != nil && !showingPaste },
                set: { if !$0 { preview = nil } }
            ), presenting: preview) { semester in
                Button("确认导入") {
                    save(semester)
                }
                Button("取消", role: .cancel) {}
            } message: { semester in
                Text("\(semester.label) · \(semester.weekCount) 周 · \(semester.courseCount) 条课程。同学期的手动导入课表将被替换。")
            }
            .alert("课表操作失败", isPresented: Binding(
                get: { failure != nil && !showingPaste },
                set: { if !$0 { failure = nil } }
            )) {
                Button("好", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func parse(_ source: V3TimetableFile) {
        guard !processing else { return }
        processing = true
        Task {
            defer { processing = false }
            do {
                preview = try await store.preview(source)
            } catch {
                failure = error.localizedDescription
            }
        }
    }

    private func save(_ semester: V3TimetablePreview) {
        guard !processing else { return }
        processing = true
        Task {
            defer { processing = false }
            do {
                try await store.save(semester)
                didImport()
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

extension View {
    func timetableImport(_ store: ImportedTimetableStore, requested: Binding<TimetableImportAction?>,
                         didImport: @escaping () -> Void) -> some View {
        modifier(TimetableImportControls(requested: requested, store: store, didImport: didImport))
    }
}
private struct PasteTimetableView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    let check: (String) -> Void

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body.monospaced())
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .accessibilityLabel("课表 JSON")
                .accessibilityIdentifier("timetableJSON")
                .padding()
                .navigationTitle("粘贴课表 JSON")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .bottomBar) {
                        PasteButton(payloadType: String.self) { values in
                            if let value = values.first { text = value }
                        }
                        .accessibilityIdentifier("pasteTimetable")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("校验") {
                            check(text)
                            dismiss()
                        }
                        .disabled(text.isEmpty)
                        .accessibilityIdentifier("validateTimetable")
                    }
                }
        }
    }
}
