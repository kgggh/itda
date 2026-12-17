import AppKit
import SwiftUI
import ItdaKit

/// 데스크탑에 떠 있는 위젯 모양의 드롭 패널.
///
/// 진짜 WidgetKit 위젯은 파일 드롭을 받을 수 없다(위젯에 드래그 수신 API가 없음).
/// 그래서 위젯처럼 보이고 움직이는 작은 패널로 같은 경험을 만든다.
final class DropletPanel: NSPanel {
    static let defaultSize = NSSize(width: 184, height: 184)

    init() {
        super.init(contentRect: NSRect(origin: .zero, size: Self.defaultSize),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered,
                   defer: false)

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        // 모든 스페이스에 따라다니고, 미션 컨트롤 윈도우 순환에는 끼지 않는다. 위젯처럼 굴게.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

        let hosting = NSHostingView(rootView: DropletView())
        hosting.frame = NSRect(origin: .zero, size: Self.defaultSize)
        contentView = hosting

        applyLevel()
        restoreFrame()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func applyLevel() {
        level = Settings.shared.dropletAlwaysOnTop ? .floating : .normal
    }

    // MARK: 위치 기억

    private func restoreFrame() {
        if let saved = Settings.shared.dropletFrame {
            setFrame(NSRectFromString(saved), display: false)
            if !isOnScreen { moveToDefaultCorner() }
        } else {
            moveToDefaultCorner()
        }
    }

    private var isOnScreen: Bool {
        NSScreen.screens.contains { $0.visibleFrame.intersects(frame) }
    }

    private func moveToDefaultCorner() {
        guard let visible = NSScreen.main?.visibleFrame else { return }
        setFrameOrigin(NSPoint(x: visible.maxX - Self.defaultSize.width - 24,
                               y: visible.maxY - Self.defaultSize.height - 24))
    }

    func rememberFrame() {
        Settings.shared.dropletFrame = NSStringFromRect(frame)
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        rememberFrame()
    }
}

// MARK: - 패널 내용

struct DropletView: View {
    @ObservedObject private var controller = ItdaController.shared
    @ObservedObject private var settings = Settings.shared
    @State private var isTargeted = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(isTargeted ? Color.accentColor : Color.primary.opacity(0.12),
                              lineWidth: isTargeted ? 2.5 : 1)

            VStack(spacing: 10) {
                // 아이콘은 늘 "잇". 결과(성공·실패)는 아래 글자로만 알린다.
                Text("잇")
                    .font(.custom("AppleSDGothicNeo-Bold", size: 36))
                    .foregroundStyle(isTargeted ? Color.accentColor : .secondary)
                    .opacity(controller.isRunning ? 0.4 : 1)
                    .animation(controller.isRunning
                               ? .easeInOut(duration: 0.6).repeatForever(autoreverses: true) : .default,
                               value: controller.isRunning)

                Text(headline)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)

                Text(subheadline)
                    .font(.system(size: 11))
                    .foregroundStyle(hasProblems ? Color.orange : .secondary)
                    .onTapGesture {
                        if hasProblems { AppDelegate.shared?.showSettings(tab: .history) }
                    }
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(height: 28, alignment: .top)
            }
            .padding(.horizontal, 14)
        }
        .frame(width: DropletPanel.defaultSize.width, height: DropletPanel.defaultSize.height)
        .animation(.easeOut(duration: 0.15), value: isTargeted)
        .animation(.easeOut(duration: 0.2), value: controller.lastJob?.id)
        .dropDestination(for: URL.self) { urls, _ in
            controller.runOnDroppedURLs(urls)
            return true
        } isTargeted: { isTargeted = $0 }
        .contextMenu {
            Button("설정…") { AppDelegate.shared?.showSettings() }
            if let session = controller.undoableSession {
                Button("방금 바꾼 이름 원래대로") { controller.undoLast() }
                    .help("세션 \(session)")
            }
            Divider()
            Button("패널 숨기기") { settings.dropletVisible = false }
            Button("항상 위에 표시") { settings.dropletAlwaysOnTop.toggle() }
            Divider()
            Button("잇다 종료") { NSApp.terminate(nil) }
        }
    }

    private var headline: String {
        if controller.isRunning { return "처리 중…" }
        if isTargeted { return "여기에 놓기" }
        return settings.form.koreanLabel
    }

    private var hasProblems: Bool {
        !controller.isRunning && !isTargeted && (controller.lastJob?.problemCount ?? 0) > 0
    }

    private var subheadline: String {
        if controller.isRunning { return "" }
        if isTargeted { return "파일·폴더 모두 가능" }
        guard let job = controller.lastJob else { return "파일을 끌어다 놓으세요" }
        if job.problemCount > 0 {
            return job.renamed > 0
                ? "\(job.renamed)개 바꿈 · \(job.problemCount)개 못 바꿈\n눌러서 이유 보기"
                : "\(job.headline)\n눌러서 이유 보기"
        }
        if job.renamed > 0, let first = job.sampleNames.first {
            return job.renamed == 1 ? first : "\(job.headline)"
        }
        return job.headline
    }
}
