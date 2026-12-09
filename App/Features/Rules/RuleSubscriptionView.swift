import SwiftUI
import UIKit

struct RuleSubscriptionView: View {
    @EnvironmentObject private var bookSources: SourceLibraryModel
    @EnvironmentObject private var rssSources: RSSLibraryModel
    @EnvironmentObject private var replaceRules: ReplaceRuleLibraryModel
    @EnvironmentObject private var model: RuleSubscriptionModel
    @State private var editing: RuleSub?

    var body: some View {
        List {
            if model.values.isEmpty { ReadingUnavailableView("没有规则订阅", systemImage: "link.badge.plus") }
            ForEach(model.values) { value in
                Button { open(value) } label: {
                    HStack(spacing: 12) {
                        Text(typeName(value.type)).font(.caption.bold()).foregroundStyle(ReadingTheme.accent).frame(width: 48)
                        VStack(alignment: .leading, spacing: 4) { Text(value.name.isEmpty ? value.url : value.name).foregroundStyle(.primary); Text(value.url).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        if value.autoUpdate { Image(systemName: value.silentUpdate ? "arrow.triangle.2.circlepath.circle.fill" : "arrow.triangle.2.circlepath.circle").foregroundStyle(.secondary) }
                        if model.pendingIDs.contains(value.id) { Text("有更新").font(.caption2).foregroundStyle(.orange) }
                    }
                }.swipeActions(edge: .leading) {
                    Button("编辑", systemImage: "pencil") { editing = value }.tint(.blue)
                }
                .contextMenu {
                    Button("复制分享口令", systemImage: "doc.on.doc") {
                        let codeType: ShareCodeType = switch value.type {
                        case 1: .rssSource
                        case 2: .replaceRule
                        default: .bookSource
                        }
                        UIPasteboard.general.string = ShareCodeCodec.encode(url: value.url, type: codeType)
                    }
                    Button("编辑", systemImage: "pencil") { editing = value }
                }
            }.onDelete { offsets in
                Task { await model.remove(at: offsets) }
            }
        }
        .navigationTitle("规则订阅")
        .toolbar { ToolbarItem(placement: .primaryAction) { Button("新建", systemImage: "plus") { editing = RuleSub() } }; ToolbarItem(placement: .primaryAction) { EditButton() } }
        .task { await model.load() }
        .sheet(item: $editing) { value in RuleSubscriptionEditView(value: value) { item in await model.save(item) } }
        .alert("规则订阅", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) { Button("好") { model.errorMessage = nil } } message: { Text(model.errorMessage ?? "") }
    }

    private func open(_ value: RuleSub) {
        model.clearPending(value.id)
        Task {
            switch value.type {
            case 1: await rssSources.importText(value.url)
            case 2: await replaceRules.importRemoteURL(value.url)
            default: await bookSources.importRemoteURL(value.url)
            }
        }
    }
    private func typeName(_ type: Int) -> String {
        switch type {
        case 1: "RSS"
        case 2: "净化"
        default: "书源"
        }
    }
}

private struct RuleSubscriptionEditView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var value: RuleSub
    @State private var saving = false
    let save: (RuleSub) async -> Bool
    init(value: RuleSub, save: @escaping (RuleSub) async -> Bool) { _value = State(initialValue: value); self.save = save }
    var body: some View {
        ReadingNavigationStack {
            Form {
                Picker("类型", selection: $value.type) {
                    Text("书源").tag(0)
                    Text("RSS 源").tag(1)
                    Text("净化规则").tag(2)
                }
                TextField("名称", text: $value.name)
                ReadingTextField("订阅URL", text: $value.url, axis: .vertical).textInputAutocapitalization(.never).disableAutocorrection(true)
                Toggle("自动更新", isOn: $value.autoUpdate)
                if value.autoUpdate {
                    Stepper("更新间隔：\(value.updateInterval) 小时", value: $value.updateInterval, in: 1...720)
                    Toggle("静默更新", isOn: $value.silentUpdate)
                }
            }.navigationTitle("规则订阅").toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(saving ? "保存中…" : "保存") { saving = true; Task { if await save(value) { dismiss() }; saving = false } }.disabled(saving || value.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) }
            }
        }
    }
}
