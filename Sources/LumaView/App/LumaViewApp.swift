import AppKit
import Combine
import SwiftUI

@main
enum LumaViewApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = ViewerDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ViewerDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = BrowserModel()
    private(set) var window: NSWindow?
    private var observer: AnyCancellable?
    private var keys: Any?
    private var liveSpacePressed = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenus()
        configureAppearance()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1170, height: 760),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 840, height: 490)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.toolbarStyle = .unified
        window.center()
        _ = window.setFrameAutosaveName("LumaView.main")
        window.contentViewController = NSHostingController(rootView: ViewerRoot(model: model))
        window.delegate = self
        self.window = window
        let toolbar = NSToolbar(identifier: "LumaView.tools")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        syncWindow()
        observer = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.syncWindow() }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyUp, event.keyCode == 49, self.liveSpacePressed {
                self.releaseLiveSpace()
                return nil
            }
            if event.type == .keyDown, event.keyCode == 49, event.isARepeat, self.liveSpacePressed {
                return nil
            }
            guard event.type == .keyDown, event.window === self.window, self.window?.attachedSheet == nil,
                  !(self.window?.firstResponder is NSTextView),
                  !(self.window?.firstResponder is NSSlider),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            else { return event }
            switch event.keyCode {
            case 49 where self.model.selected?.isLivePhoto == true:
                if !event.isARepeat {
                    self.liveSpacePressed = true
                    self.model.livePhoto.beginHold()
                }
            case 123: self.model.select(self.model.index - 1)
            case 124: self.model.select(self.model.index + 1)
            default: return event
            }
            return nil
        }
        Task.detached(priority: .utility) { LivePhotoContents.removeAbandonedDirectories() }
        showWindow()
        if let path = CommandLine.arguments.dropFirst().first, !path.hasPrefix("-") {
            model.open(URL(fileURLWithPath: path))
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let url = urls.first(where: \.isFileURL) { model.open(url); showWindow() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if let keys { NSEvent.removeMonitor(keys) }
        model.livePhoto.select(nil)
    }

    func windowDidResignKey(_ notification: Notification) { releaseLiveSpace() }

    private func releaseLiveSpace() {
        liveSpacePressed = false
        model.livePhoto.endHold()
    }

    private func syncWindow() {
        window?.title = model.selected?.url.lastPathComponent ?? "LumaView"
        window?.subtitle = model.folder?.lastPathComponent ?? ""
        window?.representedURL = model.selected?.url
        window?.toolbar?.validateVisibleItems()
    }

    private func showWindow() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
