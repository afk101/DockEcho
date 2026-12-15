import SwiftUI

@MainActor
struct TransferActions: View {
    @ObservedObject var transfer: SettingsTransfer

    var body: some View {
        SettingsGroup("迁移通用设置") {
            SettingsRow("保存到本机", detail: "导出外观、鼠标、窗口和文件偏好，以及已录制的快捷键。不含路径、历史或设备信息。") {
                SettingsButton(title: "导出设置…") { transfer.start(.export) }.fixedSize()
            }
            Divider()
            SettingsRow("从文件导入", detail: "先比较差异，再勾选要更改的项目。") {
                SettingsButton(title: "导入预览…") { transfer.start(.preview) }.fixedSize()
            }
            if let error = transfer.error {
                Label(error.rawValue, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.primary).padding(.bottom, SettingsWindowLayout.rowSpacing)
            } else if let message = transfer.message {
                Label(message, systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary).padding(.bottom, SettingsWindowLayout.rowSpacing)
            }
        }
        .disabled(transfer.busy)
    }
}

/// Keep the sidebar available and the confirmation controls outside the scrolling list.
@MainActor
struct TransferDetail<General: View>: View {
    @ObservedObject var transfer: SettingsTransfer
    let general: General

    var body: some View {
        if let preview = transfer.preview {
            // Give the review the existing viewport. Its scroll document must not
            // raise the host window’s minimum height as results replace checkboxes.
            GeometryReader { viewport in
                TransferReview(plan: preview, close: transfer.reset)
                    .frame(width: viewport.size.width, height: viewport.size.height)
            }
        } else {
            general
        }
    }
}

@MainActor
private struct TransferReview: View {
    @ObservedObject var plan: SettingsImport
    let close: () -> Void
    private typealias Layout = SettingsWindowLayout

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.iconGap) {
            header.padding(.horizontal, Layout.margin)
            ScrollView {
                VStack(alignment: .leading, spacing: Layout.sectionGap) {
                    ForEach(TransferGroup.allCases, id: \.self) { group in
                        let changes = plan.differences.filter { $0.incoming.group == group }
                        if !changes.isEmpty { section(group, changes) }
                    }
                    let same = plan.rows.filter { !$0.differs }
                    if !same.isEmpty {
                        DisclosureGroup("与本机相同，已跳过 \(same.count) 项") {
                            ForEach(same) { row in
                                SettingsRow(row.incoming.title) { Text(row.incoming.label) }
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, Layout.margin)
                .padding(.bottom, Layout.margin)
            }
            .id(plan.results != nil)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Layout.labelGap) {
            HStack {
                if let report = plan.results {
                    let count = report.values.filter { $0 == .applied }.count
                    let failed = report.values.filter { $0 == .failed || $0 == .unavailable }.count
                    Text("已应用 \(count) 项，跳过 \(report.count - count - failed) 项，失败 \(failed) 项")
                        .font(.headline)
                    Spacer()
                    SettingsButton(title: "完成", isCancel: true, action: close).fixedSize()
                } else {
                    Text("导入预览 · \(plan.differences.count) 项不同").font(.headline)
                    Spacer()
                    SettingsButton(title: "取消", isCancel: true, action: close).fixedSize()
                    SettingsButton(title: "应用 \(plan.selected.count) 项", prominent: !plan.selected.isEmpty,
                                   action: plan.confirm)
                        .fixedSize().disabled(plan.selected.isEmpty)
                }
            }
            Text(plan.results == nil
                 ? "本机 → 文件。仅应用勾选项，冲突的快捷键保留原设置。"
                 : "外观和已启用的快捷键即时更新，其他设置在下次操作时生效。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func section(_ group: TransferGroup, _ changes: [TransferChange]) -> some View {
        SettingsGroup {
            HStack {
                Text(group.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                if plan.results == nil {
                    let ids = Set(changes.map(\.id))
                    let all = ids.isSubset(of: plan.selected)
                    let title = all ? "取消全选" : "全选"
                    SettingsButton(title: title, label: title + group.rawValue) {
                        plan.select(ids, on: !all)
                    }.fixedSize()
                }
            }
            .padding(.vertical, Layout.iconGap)
            ForEach(changes) { row in
                Divider()
                let before = row.current?.label ?? "未设置"
                let after = row.incoming.label
                if let result = plan.results?[row.id] {
                    SettingsRow(row.incoming.title, detail: result.rawValue) {
                        if result == .applied { Text(after).foregroundStyle(.secondary) }
                    }
                } else {
                    HStack(spacing: Layout.iconGap) {
                        let selected = plan.selected.contains(row.id)
                        SettingsButton(title: row.incoming.title,
                                       label: "\(row.incoming.title)，本机\(before)，文件\(after)",
                                       checked: selected) {
                            plan.select([row.id], on: !selected)
                        }.fixedSize()
                        Spacer(minLength: 0)
                        Text("\(before) → \(after)").foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, Layout.rowSpacing)
                }
            }
        }
    }
}

private extension PortableSetting {
    var title: String {
        switch self {
        case .theme: return "主题"
        case .opacity: return "背景不透明度"
        case .radius: return "圆角"
        case .counts: return "显示窗口数量"
        case .gesture(let gesture, _): return gesture.title
        case .delay: return "显示延迟"
        case .skipSingle: return "只有一个窗口时跳过"
        case .mode: return "布局"
        case .size: return "缩略图大小"
        case .sort: return "组内排序"
        case .originalFirst: return PreviewDefaults.clickTitle
        case .side: return "并排时所选窗口的位置"
        case .folderDelay: return "文件夹显示延迟"
        case .folderSort: return "文件列表排序"
        case .dragDelay: return "拖动唤窗时每次停留"
        case .shortcut(let action, _): return action.title
        }
    }

    var label: String {
        switch self {
        case .theme(let theme):
            switch theme {
            case .system: return "跟随系统"
            case .light: return "浅色"
            case .dark: return "深色"
            }
        case .opacity(let value): return Double(value).formatted(.percent)
        case .radius(let value): return value.map { "\($0.formatted()) 点" } ?? "自动"
        case .counts(let on), .skipSingle(let on): return on ? "开启" : "关闭"
        case .originalFirst(let original): return original ? PreviewDefaults.switchInPlace : PreviewDefaults.moveHere
        case .gesture(_, let action): return action.title
        case .delay(let value), .folderDelay(let value), .dragDelay(let value):
            return value == 0 ? "立即" : "\(value.formatted()) 秒"
        case .mode(let mode): return mode.title
        case .size(let size): return size.title
        case .sort(let sort): return sort.label
        case .side(let side): return side.label
        case .folderSort(let sort): return sort.title
        case .shortcut(_, let choice): return choice.key.label + (choice.enabled ? "（启用）" : "（停用）")
        }
    }
}
