import AppKit
import ItdaKit
import Combine

/// 메뉴바 아이콘. 클릭하면 메뉴, 파일을 끌어다 놓으면 바로 변환.
@MainActor
final class StatusItemController: NSObject {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let controller = ItdaController.shared
    private let settings = Settings.shared
    private var cancellables: Set<AnyCancellable> = []

    override init() {
        super.init()

        if let button = statusItem.button {
            button.image = Self.itdaGlyph
            button.toolTip = "잇다 — 파일을 여기에 끌어다 놓으세요"

            // 메뉴바 버튼 자체는 드래그를 안 받으므로 전용 뷰를 덮어씌운다.
            let dropView = StatusDropView(frame: button.bounds)
            dropView.autoresizingMask = [.width, .height]
            dropView.onDrop = { [weak self] urls in self?.controller.runOnDroppedURLs(urls) }
            dropView.onClick = { [weak self] in self?.openMenu() }
            dropView.onHighlight = { [weak button] active in
                button?.highlight(active)
            }
            button.addSubview(dropView)
        }

        controller.$lastJob
            .combineLatest(controller.$isRunning)
            .sink { [weak self] _, _ in self?.refreshIcon() }
            .store(in: &cancellables)
    }

    private func refreshIcon() {
        guard let button = statusItem.button else { return }
        // 메뉴바 아이콘은 늘 "잇". 작업 중일 때만 잠깐 바뀐다.
        // 실패는 메뉴를 열면 이유와 함께 보이므로, 아이콘을 경고로 바꿔 계속 남겨두지 않는다.
        button.image = controller.isRunning
            ? Self.symbol("arrow.triangle.2.circlepath")
            : Self.itdaGlyph
    }

    private static func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "잇다")
        image?.isTemplate = true
        return image
    }

    /// 앱 아이콘과 같은 "잇" 글자. 템플릿 이미지라 라이트/다크 메뉴바 색을 따른다.
    private static let itdaGlyph: NSImage = {
        let glyph = "잇" as NSString
        let font = NSFont(name: "AppleSDGothicNeo-Bold", size: 15)
            ?? NSFont.systemFont(ofSize: 15, weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let textSize = glyph.size(withAttributes: attributes)
        let size = NSSize(width: ceil(textSize.width), height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            glyph.draw(at: NSPoint(x: (rect.width - textSize.width) / 2,
                                   y: (rect.height - textSize.height) / 2),
                       withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "잇다"
        return image
    }()

    // MARK: - 메뉴

    private func openMenu() {
        let menu = buildMenu()
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil   // 다음 클릭 때 새로 만들도록
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        if let job = controller.lastJob, !job.isEmpty {
            let header = NSMenuItem(title: "최근: \(job.headline)", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            if let detail = job.detail, job.renamed > 0 {
                let item = NSMenuItem(title: "    \(detail)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            for name in job.sampleNames.prefix(3) {
                let item = NSMenuItem(title: "    \(name)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
            if !job.problems.isEmpty {
                add(menu, "    바꾸지 못한 파일 보기…", #selector(openHistory), key: "")
            }
            menu.addItem(.separator())
        }

        add(menu, "선택한 폴더 합치기…", #selector(chooseFolders), key: "o")

        if let session = controller.undoableSession {
            let count = controller.undoableCount.map { " (\($0)개)" } ?? ""
            let undo = add(menu, "방금 바꾼 이름 원래대로\(count)", #selector(undo), key: "z")
            undo.toolTip = "마지막으로 바꾼 파일 이름을 바꾸기 전으로 돌립니다. (기록 \(session))"
        }

        if settings.showReverseDirection {
            menu.addItem(.separator())
            let direction = NSMenuItem(title: "방향", action: nil, keyEquivalent: "")
            direction.isEnabled = false
            menu.addItem(direction)
            let join = add(menu, "    자소 합치기 (NFC)", #selector(useNFC), key: "")
            join.state = settings.form == .nfc ? .on : .off
            let split = add(menu, "    자소 분리 (NFD)", #selector(useNFD), key: "")
            split.state = settings.form == .nfd ? .on : .off
        }

        menu.addItem(.separator())

        let droplet = add(menu, "드롭 패널 표시", #selector(toggleDroplet), key: "d")
        droplet.state = settings.dropletVisible ? .on : .off

        if !settings.watchedFolders.isEmpty {
            let watch = add(menu, "폴더 자동 감시", #selector(toggleWatch), key: "")
            watch.state = settings.watchEnabled ? .on : .off
            watch.toolTip = settings.watchedFolders.joined(separator: "\n")
        }

        menu.addItem(.separator())
        add(menu, "설정…", #selector(openSettings), key: ",")
        add(menu, "잇다 종료", #selector(quit), key: "q")
        return menu
    }

    @discardableResult
    private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = true
        menu.addItem(item)
        return item
    }

    // MARK: - 액션

    @objc private func chooseFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "자소를 합칠 파일이나 폴더를 고르세요"
        panel.prompt = "합치기"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        controller.runOnDroppedURLs(panel.urls)
    }

    @objc private func undo() { controller.undoLast() }
    @objc private func useNFC() { settings.form = .nfc }
    @objc private func useNFD() { settings.form = .nfd }
    @objc private func toggleDroplet() { settings.dropletVisible.toggle() }
    @objc private func toggleWatch() { settings.watchEnabled.toggle() }
    @objc private func openSettings() { AppDelegate.shared?.showSettings() }
    @objc private func openHistory() { AppDelegate.shared?.showSettings(tab: .history) }
    @objc private func quit() { NSApp.terminate(nil) }
}

// MARK: - 메뉴바용 드롭 수신 뷰

/// `NSStatusBarButton`은 드래그를 받지 않는다. 버튼 위에 이 뷰를 덮어 드롭을 처리하고,
/// 클릭은 `onClick`으로 되돌려준다.
final class StatusDropView: NSView {
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    var onHighlight: ((Bool) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func rightMouseDown(with event: NSEvent) { onClick?() }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !urls(from: sender).isEmpty else { return [] }
        onHighlight?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { onHighlight?(false) }
    override func draggingEnded(_ sender: NSDraggingInfo) { onHighlight?(false) }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onHighlight?(false)
        let dropped = urls(from: sender)
        guard !dropped.isEmpty else { return false }
        onDrop?(dropped)
        return true
    }

    private func urls(from sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
    }
}
