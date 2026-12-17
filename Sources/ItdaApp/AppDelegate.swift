import AppKit
import SwiftUI
import Combine
import ItdaKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var shared: AppDelegate?

    private var statusItem: StatusItemController?
    private var droplet: DropletPanel?
    private var watcher: FolderWatcher?
    private var settingsWindow: NSWindow?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        // 메뉴바 전용. Dock에도 Cmd-Tab에도 나오지 않는다.
        NSApp.setActivationPolicy(.accessory)

        statusItem = StatusItemController()
        watcher = FolderWatcher()
        watcher?.restart()

        Settings.shared.$dropletVisible
            .sink { [weak self] visible in
                Task { @MainActor in self?.setDropletVisible(visible) }
            }
            .store(in: &cancellables)

        Settings.shared.$dropletAlwaysOnTop
            .sink { [weak self] _ in
                Task { @MainActor in self?.droplet?.applyLevel() }
            }
            .store(in: &cancellables)

        UndoLog.shared.pruneSessions(olderThan: 30)
        Updater.shared.checkOnLaunchIfDue()
    }

    func applicationWillTerminate(_ notification: Notification) {
        droplet?.rememberFrame()
    }

    /// 메뉴바 앱이므로 Dock 아이콘 클릭 같은 재활성화 경로는 없다. 설정만 열어준다.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return true
    }

    // MARK: - 드롭 패널

    private func setDropletVisible(_ visible: Bool) {
        if visible {
            if droplet == nil { droplet = DropletPanel() }
            droplet?.applyLevel()
            droplet?.orderFront(nil)
        } else {
            droplet?.rememberFrame()
            droplet?.orderOut(nil)
        }
    }

    // MARK: - 설정 창

    func showSettings(tab: SettingsTab? = nil) {
        if let tab { SettingsNavigation.shared.tab = tab }
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
                styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered,
                defer: false)
            window.title = "잇다 설정"
            window.contentView = NSHostingView(rootView: SettingsView())
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
