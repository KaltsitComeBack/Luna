import AppKit

@MainActor
extension ViewerDelegate: NSToolbarDelegate, NSToolbarItemValidation, NSMenuItemValidation {
    private enum Action: String, CaseIterable {
        case open, rotate, edit, trash, reveal, info, more

        var descriptor: (String, String) {
            switch self {
            case .open: return ("打开文件或文件夹", "folder")
            case .rotate: return ("顺时针旋转视图", "rotate.right")
            case .edit: return ("用「预览」编辑", "slider.horizontal.3")
            case .trash: return ("移至废纸篓", "trash")
            case .reveal: return ("在 Finder 中显示", "magnifyingglass")
            case .info: return ("显示或隐藏详细信息", "sidebar.right")
            case .more: return ("更多操作", "ellipsis.circle")
            }
        }
        var id: NSToolbarItem.Identifier { .init("luma." + rawValue) }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Action.allCases.map(\.id) + [.flexibleSpace, .space]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace] + Action.allCases.map(\.id)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard let action = Action.allCases.first(where: { $0.id == id }) else { return nil }
        let item: NSToolbarItem
        if action == .more {
            let more = NSMenuToolbarItem(itemIdentifier: id)
            more.menu = fileMenu(more: true)
            item = more
        } else {
            item = NSToolbarItem(itemIdentifier: id)
            item.target = self
            item.action = #selector(tool(_:))
        }
        item.label = action.descriptor.0
        item.toolTip = item.label
        item.image = NSImage(systemSymbolName: action.descriptor.1, accessibilityDescription: item.label)
        return item
    }

    @objc private func tool(_ sender: NSToolbarItem) {
        switch Action.allCases.first(where: { $0.id == sender.itemIdentifier }) {
        case .open: openFile()
        case .rotate: rotate()
        case .edit: editImage()
        case .trash: trashFile()
        case .reveal: revealFile()
        case .info: showInfo()
        default: break
        }
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        switch Action.allCases.first(where: { $0.id == item.itemIdentifier }) {
        case .rotate: return model.selected?.isVideo == false
        case .edit: return model.selected?.kind == .image
        case .trash: return model.selected != nil && !model.mutating
        case .reveal: return model.selected != nil
        default: return true
        }
    }

    @objc private func openFile() { model.openPanel() }
    @objc private func rotate() { model.images.rotateClockwise() }
    @objc private func editImage() { model.editInPreview() }
    @objc private func trashFile() { model.trash() }
    @objc private func revealFile() { model.reveal() }
    @objc private func copyFile() { model.copyFile() }
    @objc private func renameFile() { model.rename() }
    @objc private func reload() { model.refresh() }
    @objc private func showInfo() { model.showingInfo.toggle() }
    @objc private func fit() { model.images.fit() }
    @objc private func original() { model.images.actualSize() }

    @objc private func appearance(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: "appearance")
        configureAppearance()
    }

    func configureAppearance() {
        switch UserDefaults.standard.integer(forKey: "appearance") {
        case 1: NSApp.appearance = NSAppearance(named: .aqua)
        case 2: NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(appearance(_:)):
            menuItem.state = menuItem.tag == UserDefaults.standard.integer(forKey: "appearance") ? .on : .off
        case #selector(showInfo):
            menuItem.state = model.showingInfo ? .on : .off
        case #selector(reload): return model.folder != nil
        case #selector(editImage): return model.selected?.kind == .image
        case #selector(fit), #selector(original), #selector(rotate):
            return model.selected?.isVideo == false
        case #selector(renameFile), #selector(trashFile): return model.selected != nil && !model.mutating
        case #selector(copyFile), #selector(revealFile): return model.selected != nil
        default: break
        }
        return true
    }

    @discardableResult
    private func command(_ menu: NSMenu, _ name: String, _ action: Selector, _ key: String = "",
                         _ modifiers: NSEvent.ModifierFlags = [.command]) -> NSMenuItem {
        let item = menu.addItem(withTitle: name, action: action, keyEquivalent: key)
        item.target = self
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private func fileMenu(more: Bool) -> NSMenu {
        let menu = NSMenu(title: "文件")
        if !more {
            command(menu, "打开…", #selector(openFile), "o")
            menu.addItem(.separator())
        }
        command(menu, "复制文件", #selector(copyFile), "c", [.command, .shift])
        command(menu, "重命名…", #selector(renameFile), "r", [.command, .shift])
        command(menu, "在 Finder 中显示", #selector(revealFile), "f", [.command, .shift])
        command(menu, "用「预览」编辑", #selector(editImage))
        command(menu, "移至废纸篓…", #selector(trashFile), "\u{8}")
        menu.addItem(.separator())
        command(menu, "重新读取文件夹", #selector(reload), "r")
        if more { menu.addItem(withTitle: "外观", action: nil, keyEquivalent: "").submenu = appearanceMenu() }
        else { menu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w") }
        return menu
    }

    private func appearanceMenu() -> NSMenu {
        let menu = NSMenu(title: "外观")
        for (tag, name) in ["跟随系统", "浅色", "深色"].enumerated() {
            command(menu, name, #selector(appearance(_:))).tag = tag
        }
        return menu
    }

    func buildMenus() {
        let bar = NSMenu()
        func add(_ submenu: NSMenu) {
            bar.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "").submenu = submenu
        }
        let app = NSMenu(title: "LumaView")
        app.addItem(withTitle: "关于 LumaView", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "隐藏 LumaView", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "退出 LumaView", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        add(app)
        add(fileMenu(more: false))
        let edit = NSMenu(title: "编辑")
        for (title, selector, key) in [("剪切", "cut:", "x"), ("复制", "copy:", "c"), ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        add(edit)
        let view = NSMenu(title: "显示")
        command(view, "适应窗口", #selector(fit), "0")
        command(view, "实际像素", #selector(original), "1")
        command(view, "顺时针旋转视图", #selector(rotate), "]")
        command(view, "详细信息", #selector(showInfo), "i")
        view.addItem(withTitle: "外观", action: nil, keyEquivalent: "").submenu = appearanceMenu()
        let full = view.addItem(withTitle: "切换全屏", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        full.keyEquivalentModifierMask = [.command, .control]
        add(view)
        let windows = NSMenu(title: "窗口")
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        add(windows)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = bar
    }
}
