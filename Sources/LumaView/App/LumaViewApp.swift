import AppKit
import Combine
import SwiftUI

@main
enum LumaViewApp {
    static let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Luna"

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
    let chrome = WindowChrome()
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
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.acceptsMouseMovedEvents = true
        window.center()
        _ = window.setFrameAutosaveName("LumaView.main")
        let host = NSHostingController(rootView: ViewerRoot(model: model, chrome: chrome))
        host.safeAreaRegions = []
        window.contentViewController = host
        window.delegate = self
        self.window = window
        syncWindow()
        observer = model.objectWillChange.sink { [weak self] in
            DispatchQueue.main.async { self?.syncWindow() }
        }
        keys = NSEvent.addLocalMonitorForEvents(matching: [
            .keyDown, .keyUp, .mouseMoved, .scrollWheel, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
            .leftMouseUp, .rightMouseUp, .otherMouseUp
        ]) { [weak self] event in
            guard let self else { return event }
            if event.window === self.window, event.type == .mouseMoved || event.type == .scrollWheel {
                self.chrome.move(at: event.locationInWindow)
                return event
            }
            switch event.type {
            case .leftMouseUp, .rightMouseUp, .otherMouseUp:
                self.chrome.releaseMouse(at: event.window === self.window ? event.locationInWindow : nil)
                return event
            case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
                if event.window === self.window { self.chrome.dragging = true }
                return event
            default: break
            }
            if event.type == .keyUp, event.keyCode == 49, self.liveSpacePressed {
                self.releaseLiveSpace()
                return nil
            }
            if event.type == .keyDown, event.keyCode == 49, event.isARepeat, self.liveSpacePressed {
                return nil
            }
            if event.type == .keyDown, event.window === self.window,
               event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
               event.charactersIgnoringModifiers == "c", !(self.window?.firstResponder is NSTextView) {
                let text = self.model.images.selectedText
                if !text.isEmpty {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(text, forType: .string)
                    return nil
                }
            }
            guard event.type == .keyDown, event.window === self.window, self.window?.attachedSheet == nil,
                  !(self.window?.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            else { return event }
            if self.model.selected?.isVideo == true, let session = self.chrome.video, session.isReady {
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "w": session.seek(by: -3); return nil
                case "d": session.seek(by: 3); return nil
                default: break
                }
            }
            guard !(self.window?.firstResponder is NSSlider) else { return event }
            switch event.keyCode {
            case 49 where self.model.selected?.isLivePhoto == true:
                if !event.isARepeat {
                    self.liveSpacePressed = true
                    self.model.livePhoto.beginHold()
                }
            case 49 where self.model.selected?.isVideo == true:
                if !event.isARepeat { self.chrome.video?.togglePlayback() }
            case 53 where self.model.images.closeText(): break
            case 123, 124, 125, 126:
                guard !self.model.images.hasSelectedText else { return event }
                let backward = event.keyCode == 123 || event.keyCode == 126
                self.model.select(self.model.index + (backward ? -1 : 1))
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

    func windowDidResignKey(_ notification: Notification) {
        releaseLiveSpace()
        chrome.resignKey()
    }

    func windowWillEnterFullScreen(_ notification: Notification) { chrome.fullScreen = true }
    func windowDidExitFullScreen(_ notification: Notification) { chrome.fullScreen = false }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { chrome.fullScreen = false }

    private func releaseLiveSpace() {
        liveSpacePressed = false
        model.livePhoto.endHold()
    }

    private func syncWindow() {
        window?.title = model.selected?.url.lastPathComponent ?? LumaViewApp.displayName
        window?.representedURL = model.selected?.url
    }

    private func showWindow() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
