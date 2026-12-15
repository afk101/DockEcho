import SwiftUI

@MainActor
struct SystemPinImportSheet: View {
    @ObservedObject var draft: PinSetStore.SystemImport
    let created: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editingName: Bool
    private typealias Layout = SettingsWindowLayout

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.rowSpacing) {
            VStack(alignment: .leading, spacing: Layout.labelGap) {
                Text("从系统固定项新建工具集").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("只复制一次，不改动系统程序坞，也不切换全局或本屏工具集。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Text("组名")
                TextField("组名", text: $draft.name)
                    .textFieldStyle(.roundedBorder).focused($editingName).onSubmit(confirm)
            }
            if let preview = draft.preview, !preview.applications.isEmpty || !preview.skipped.isEmpty {
                items(preview)
            }
            if let issue = draft.issue {
                Label(issue.rawValue, systemImage: "exclamationmark.triangle")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                SettingsButton(title: "更新预览", action: draft.refresh).fixedSize()
                Spacer()
                SettingsButton(title: "取消", isCancel: true) { draft.cancel(); dismiss() }.fixedSize()
                SettingsButton(title: "创建工具集", prominent: draft.canCreate, isDefault: true, action: confirm)
                    .fixedSize().disabled(!draft.canCreate)
            }
        }
        .frame(width: PinSetDefaults.previewWidth, alignment: .leading)
        .padding(Layout.sectionGap)
        .onAppear { editingName = true }
        .onDisappear(perform: draft.cancel)
    }

    private func items(_ preview: SystemPinPreview) -> some View {
        VStack(alignment: .leading, spacing: Layout.iconGap) {
            HStack {
                Text("将加入 \(preview.applications.count) 个应用").font(.headline)
                Spacer()
                Text("跳过 \(preview.skipped.count) 项").foregroundStyle(.secondary)
            }
            List {
                ForEach(Array(preview.applications.enumerated()), id: \.element.application.identifier) { i, app in
                    HStack(spacing: Layout.iconGap) {
                        Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                            .frame(minWidth: Layout.iconSize, alignment: .trailing)
                        PinApplicationLabel(app: app, missing: false)
                    }
                    .padding(.vertical, Layout.labelGap)
                    .accessibilityElement(children: .combine)
                }
                if !preview.skipped.isEmpty {
                    Section("已跳过") {
                        ForEach(preview.skipped) { item in
                            HStack {
                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: Layout.iconGap)
                                Text(item.reason.rawValue).foregroundStyle(.secondary).fixedSize()
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .listStyle(.inset)
            .frame(height: PinSetDefaults.previewHeight)
            .clipShape(RoundedRectangle(cornerRadius: Layout.iconRadius, style: .continuous))
        }
    }

    private func confirm() {
        guard draft.confirm() else { return }
        created(draft.groupName)
        dismiss()
    }
}
