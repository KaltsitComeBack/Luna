import AppKit
import FolderCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class MediaInspectorModel: ObservableObject {
    @Published private(set) var report: MediaReport?
    @Published private(set) var loading = false
    private var revision = UUID()

    func load(_ item: MediaFile?, contents: LivePhotoContents?, inspectHDR: Bool) async {
        guard !Task.isCancelled else { return }
        let ticket = UUID()
        revision = ticket
        report = nil
        loading = item != nil
        guard let item else { return }
        let url = item.url
        defer { if ticket == revision { loading = false } }
        // Avoid starting a NAS read for each item passed while a navigation key is held.
        do { try await Task.sleep(nanoseconds: 65_000_000) } catch { return }
        guard revision == ticket else { return }
        let reader = MetadataReader.shared
        var basic = await reader.file(url)
        guard revision == ticket, !Task.isCancelled else { return }
        report = basic
        let details: MediaReport
        if item.isLivePhoto {
            basic.add("实况", "类型", "实况照片")
            if contents?.hasGainMap == true { basic.add("实况", "静态图 HDR", "HDR 增益图") }
            if let contents {
                details = await reader.image(contents.still, file: basic)
            } else {
                details = basic
            }
        } else if item.isVideo {
            details = await reader.video(url, file: basic, inspectHDR: inspectHDR)
        } else {
            details = await reader.image(url, file: basic)
        }
        guard revision == ticket, !Task.isCancelled else { return }
        report = details
    }
}

@MainActor
struct InspectorPanel: View {
    @ObservedObject var model: MediaInspectorModel
    @State private var detailed = false
    @State private var query = ""
    @State private var exportError: String?

    private struct FieldGroup: Identifiable {
        let title: String
        let fields: [InspectorField]
        var id: String { title }
    }

    private var groups: [FieldGroup] {
        guard let report = model.report else { return [] }
        let fields = detailed ? report.metadata : report.summary
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = search.isEmpty ? fields : fields.filter { field in
            [field.group, field.key, field.value].contains { $0.localizedCaseInsensitiveContains(search) }
        }
        let grouped = Dictionary(grouping: visible, by: \.group)
        var seen = Set<String>()
        return visible.compactMap { field in
            guard seen.insert(field.group).inserted else { return nil }
            return FieldGroup(title: field.group, fields: grouped[field.group] ?? [])
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("详细信息").font(.headline)
                Spacer()
                if model.loading { ProgressView().controlSize(.small) }
                Menu {
                    if let report = model.report {
                        let url = URL(fileURLWithPath: report.path)
                        Button("复制文件名") { Self.copy(url.lastPathComponent) }
                        Button("复制文件路径") { Self.copy(report.path) }
                        Button("在 Finder 中显示") {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                        }
                        Divider()
                    }
                    Button("复制当前列表") { copyVisible() }
                    Button("导出全部信息为 JSON…") { export() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("信息操作")
                .disabled(model.report == nil || model.loading)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            Picker("信息范围", selection: $detailed) {
                Text("概览").tag(false)
                Text("原始字段").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索字段或值", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).accessibilityLabel("清除搜索")
                }
            }
            .padding(7)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let report = model.report {
                        let sections = groups
                        if sections.isEmpty && !model.loading {
                            Text(query.isEmpty ? "没有可显示的字段" : "未找到匹配字段")
                                .font(.callout).foregroundStyle(.secondary).padding(.vertical, 12)
                        }
                        ForEach(sections) { group in
                            Section {
                                ForEach(group.fields) { field in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(verbatim: field.key).font(.caption).foregroundStyle(.secondary)
                                        Text(verbatim: field.value)
                                            .font(.callout)
                                            .textSelection(.enabled)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 5)
                                    .contextMenu {
                                        Button("复制字段值") { Self.copy(field.value) }
                                        Button("复制字段和值") { Self.copy("\(field.key)\t\(field.value)") }
                                    }
                                }
                            } header: {
                                Text(verbatim: group.title).font(.subheadline.bold())
                                    .padding(.top, 17).padding(.bottom, 4)
                            }
                        }
                        ForEach(report.notes.indices, id: \.self) { i in
                            Text(report.notes[i]).font(.caption).foregroundStyle(.secondary).padding(.top, 10)
                        }
                        if report.truncated {
                            Text("部分原始字段已达到长度或数量上限。")
                                .font(.caption).foregroundStyle(.secondary).padding(.top, 10)
                        }
                    } else if !model.loading {
                        Text("选取文件以查看信息").font(.callout).foregroundStyle(.secondary).padding(.top, 16)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .id(model.report?.path)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .alert("导出失败", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("好") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private func copyVisible() {
        Self.copy(groups.map { group in
            ([group.title] + group.fields.map { "\($0.key)\t\($0.value)" }).joined(separator: "\n")
        }.joined(separator: "\n\n"))
    }

    @MainActor private func export() {
        guard let report = model.report else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = URL(fileURLWithPath: report.path).lastPathComponent + ".json"
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destination = panel.url else { return }
            Task { @MainActor in
                do {
                    try await Task.detached(priority: .utility) {
                        let encoder = JSONEncoder()
                        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                        try encoder.encode(report).write(to: destination, options: .atomic)
                    }.value
                } catch {
                    exportError = error.localizedDescription
                }
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }
}
