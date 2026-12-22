import AppKit
import SwiftUI

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    public let settings = AppSettings()
    public let islandUIState = IslandUIState()
    public private(set) var store: ScreenshotStore!

    private var notchController: NotchWindowController?
    private var previewController: ScreenshotPreviewController?
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private var screenObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Pure menu bar resident app: never show Dock icon.
        NSApp.setActivationPolicy(.accessory)

        let screenshotStore = ScreenshotStore(settings: settings)
        self.store = screenshotStore

        setupPreviewController(store: screenshotStore)
        setupNotchWindow(store: screenshotStore)
        bindSettingsAndStore(store: screenshotStore)
        setupStatusItem()
        observeSystemEvents()

        screenshotStore.startWatching()
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
            screenObserver = nil
        }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
        previewController?.close()
        store?.stopWatching()
        notchController?.stop()
    }

    private func setupPreviewController(store: ScreenshotStore) {
        let preview = ScreenshotPreviewController()
        preview.onCopy = { [weak store] item in
            store?.copyToClipboard(item)
        }
        preview.onRevealInFinder = { [weak store] item in
            store?.revealInFinder(item)
        }
        preview.onMoveToTrash = { [weak store] item in
            store?.moveToTrash(item)
        }
        self.previewController = preview

        store.onRequestPreview = { [weak self, weak store] item in
            guard let self, let store else { return }
            self.previewController?.show(item: item, within: store.items)
        }
    }

    private func setupNotchWindow(store: ScreenshotStore) {
        let controller = NotchWindowController(
            settings: settings,
            store: store,
            stateBox: islandUIState,
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            }
        )

        controller.onDisplayStateChanged = { [weak store] newState in
            switch newState {
            case .expanded:
                store?.cancelPeekDismissTimer()
            case .collapsed:
                store?.handleIslandCollapsed()
            case .peeking:
                break
            }
        }

        store.onRequestPeek = { [weak controller] in
            controller?.triggerPeekIfCollapsed()
        }
        store.onRequestEndPeek = { [weak controller] in
            controller?.endPeekIfStillPeeking()
        }

        controller.showAndStartMonitoring()
        notchController = controller
    }

    private func bindSettingsAndStore(store: ScreenshotStore) {
        settings.onWatchDirectoryChanged = { [weak store] newDirectory in
            store?.handleWatchDirectoryChanged(newDirectory)
        }
        settings.onMaxDisplayCountChanged = { [weak store] newLimit in
            store?.handleMaxDisplayCountChanged(newLimit)
        }
        settings.onWatchingPausedChanged = { [weak self, weak store] isPaused in
            store?.handleWatchingPausedChanged(isPaused)
            self?.updateStatusIcon()
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        updateStatusIcon()
        rebuildStatusMenu(menu)
    }

    private func observeSystemEvents() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.notchController?.recalculateGeometry()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notchController?.recalculateGeometry()
                if !self.settings.isWatchingPaused {
                    self.store?.startWatching()
                }
            }
        }
    }

    // MARK: - NSMenuDelegate

    public func menuNeedsUpdate(_ menu: NSMenu) {
        rebuildStatusMenu(menu)
    }

    private func rebuildStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let statusTitle = settings.isWatchingPaused
            ? "状态：已暂停监听"
            : "监听目录：\(settings.effectiveWatchDirectoryDisplayPath)"
        let statusLine = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        statusLine.isEnabled = false
        menu.addItem(statusLine)

        menu.addItem(.separator())

        let toggleTitle = settings.isWatchingPaused ? "恢复监听" : "暂停监听"
        let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(toggleWatching), keyEquivalent: "p")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let dirItem = NSMenuItem(title: "更改截图目录…", action: #selector(chooseScreenshotDirectory), keyEquivalent: "")
        dirItem.target = self
        menu.addItem(dirItem)

        let clearItem = NSMenuItem(title: "清空面板列表", action: #selector(clearPanelList), keyEquivalent: "")
        clearItem.target = self
        clearItem.isEnabled = !(store?.items.isEmpty ?? true)
        menu.addItem(clearItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        settings.refreshLaunchAtLoginStatus()
        let launchItem = NSMenuItem(title: "开机自启", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = settings.launchAtLogin ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 Catchbar", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    // MARK: - Menu Actions

    @objc private func toggleWatching() {
        settings.isWatchingPaused.toggle()
    }

    @objc private func clearPanelList() {
        store?.clearPanelList()
    }

    @objc private func toggleLaunchAtLogin() {
        settings.setLaunchAtLogin(!settings.launchAtLogin)
    }

    @objc public func chooseScreenshotDirectory() {
        let panel = NSOpenPanel()
        panel.title = "选择截图监听目录"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.effectiveWatchDirectory

        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url {
            settings.customDirectoryPath = url.path
        }
    }

    @objc public func openSettingsWindow() {
        if let existing = settingsWindow {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let rootView = SettingsView(settings: settings) { [weak self] in
            self?.chooseScreenshotDirectory()
        }
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Catchbar 设置"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        settingsWindow = window
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    private func updateStatusIcon() {
        guard let button = statusItem?.button else { return }
        let symbol = settings.isWatchingPaused ? "pause.circle" : "camera.viewfinder"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Catchbar")
        image?.isTemplate = true
        button.image = image
        button.toolTip = settings.isWatchingPaused
            ? "Catchbar（已暂停监听）"
            : "Catchbar — 刘海屏截图灵动岛"
    }
}
