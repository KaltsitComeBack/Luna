import AppKit
import Combine
import FolderCore
import UniformTypeIdentifiers

@MainActor
final class BrowserModel: ObservableObject {
    @Published private(set) var files: [MediaFile] = []
    @Published private(set) var index = 0
    @Published private(set) var folder: URL?
    @Published private(set) var loading = false
    @Published private(set) var mutating = false
    @Published private(set) var revision = 0
    @Published var errorMessage: String?
    @Published var showingInfo = false
    @Published var showingBrowser = UserDefaults.standard.object(forKey: "mediaSidebar") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showingBrowser, forKey: "mediaSidebar") }
    }
    let images = ImageControls()
    let livePhoto = LivePhotoSession()
    var selected: MediaFile? { files.indices.contains(index) ? files[index] : nil }
    var previousAvailable: Bool { index > 0 }
    var nextAvailable: Bool { index + 1 < files.count }
    private var scan: Task<Void, Never>?
    private var generation = UUID()

    func openPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.image, .movie, .video, .folder,
            UTType(importedAs: "local.lumaview.livp"), UTType(importedAs: "com.adobe.flash.video")]
            + ["livp", "avi", "wmv", "flv"].compactMap { UTType(filenameExtension: $0) }
        panel.prompt = "打开"
        panel.begin { [weak self] result in
            if result == .OK, let url = panel.url { self?.open(url) }
        }
    }

    func open(_ requested: URL, preferred: URL? = nil, fallback: Int = 0) {
        guard requested.isFileURL else { return }
        let url = requested.standardizedFileURL
        let ticket = UUID()
        generation = ticket
        scan?.cancel()
        loading = true
        errorMessage = nil
        scan = Task {
            defer { if generation == ticket { loading = false } }
            do {
                let resource = try await Task.detached(priority: .userInitiated) {
                    try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey])
                }.value
                try Task.checkCancellation()
                let isFolder = resource.isDirectory == true
                let initial = isFolder ? nil : MediaFile(url: url)
                guard isFolder || (initial != nil && resource.isRegularFile == true) else { throw FolderError.unsupported }
                let directory = isFolder ? url : url.deletingLastPathComponent()
                let sameFolder = folder?.standardizedFileURL == directory.standardizedFileURL
                if !sameFolder {
                    files = initial.map { [$0] } ?? []
                    index = 0
                } else if let initial {
                    if let position = files.firstIndex(of: initial) { index = position }
                    else { files = [initial]; index = 0 }
                }
                folder = directory
                updateLivePhoto()
                let worker = Task.detached(priority: .userInitiated) { try MediaFolder.contents(of: directory) }
                let entries = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                // A direct Finder open may point to a hidden file which enumeration skips.
                var listing = entries
                if let initial, initial.url.lastPathComponent.hasPrefix("."), !listing.contains(initial) {
                    listing.append(initial)
                }
                let anchor = preferred ?? selected?.url
                files = listing
                index = listing.firstIndex { $0.url == anchor } ?? min(max(fallback, 0), max(0, listing.count - 1))
                updateLivePhoto()
                preload()
            } catch {
                if generation == ticket && !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }

    func refresh() {
        guard let folder else { return }
        livePhoto.select(nil)
        revision &+= 1
        open(folder, fallback: index)
    }

    func select(_ position: Int) {
        guard files.indices.contains(position), index != position else { return }
        index = position
        updateLivePhoto()
        preload()
    }

    private func updateLivePhoto() {
        livePhoto.select(selected?.isLivePhoto == true ? selected?.url : nil)
    }

    private func preload() {
        let neighbors = [index + 1, index - 1].compactMap { position -> URL? in
            guard files.indices.contains(position), files[position].kind == .image else { return nil }
            return files[position].url
        }
        ImagePipeline.shared.preload(neighbors)
    }

    func reveal() {
        guard let url = selected?.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func copyFile() {
        guard let url = selected?.url else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects([url as NSURL])
    }

    func editInPreview() {
        guard let item = selected, item.kind == .image,
              let editor = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Preview") else { return }
        NSWorkspace.shared.open([item.url], withApplicationAt: editor, configuration: .init()) { [weak self] _, error in
            if let error { Task { @MainActor in self?.errorMessage = error.localizedDescription } }
        }
    }

    func rename() {
        guard let url = selected?.url, let window = NSApp.keyWindow, !mutating else { return }
        let alert = NSAlert()
        let field = NSTextField(string: url.deletingPathExtension().lastPathComponent)
        field.frame.size = NSSize(width: 285, height: 24)
        alert.messageText = "重命名文件"
        alert.informativeText = "文件扩展名 .\(url.pathExtension) 将保留。"
        alert.accessoryView = field
        alert.addButton(withTitle: "重命名")
        alert.addButton(withTitle: "取消")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            do {
                let dest = try MediaFolder.renamedURL(for: url, stem: field.stringValue)
                guard dest != url else { return }
                self.changeFile(url, desired: dest) { try FileManager.default.moveItem(at: url, to: dest) }
            } catch { self.errorMessage = error.localizedDescription }
        }
    }

    func trash() {
        guard let url = selected?.url, let window = NSApp.keyWindow, !mutating else { return }
        let alert = NSAlert()
        alert.messageText = "将“\(url.lastPathComponent)”移至废纸篓？"
        alert.informativeText = "可以从 Finder 的废纸篓放回此文件。"
        alert.addButton(withTitle: "移至废纸篓")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            self.changeFile(url, desired: nil) { try FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        }
    }

    private func changeFile(_ url: URL, desired: URL?, operation: @escaping @Sendable () throws -> Void) {
        guard !mutating else { return }
        let ticket = generation
        mutating = true
        Task {
            defer { mutating = false }
            do {
                try await Task.detached(priority: .userInitiated, operation: operation).value
                if generation == ticket, let folder {
                    if selected?.url == url, let desired { open(desired) }
                    else { open(folder, preferred: selected?.url, fallback: index) }
                }
            } catch { errorMessage = error.localizedDescription }
        }
    }
}
