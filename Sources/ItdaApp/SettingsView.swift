import SwiftUI
import AppKit
import ItdaKit

enum SettingsTab: Hashable { case general, watching, history, about }

/// 메뉴나 드롭 패널에서 설정 창의 특정 탭을 바로 열 때 쓴다.
@MainActor
final class SettingsNavigation: ObservableObject {
    static let shared = SettingsNavigation()
    @Published var tab: SettingsTab = .general
}

struct SettingsView: View {
    @ObservedObject private var navigation = SettingsNavigation.shared
    @ObservedObject private var settings = Settings.shared
    @ObservedObject private var controller = ItdaController.shared

    @State private var quickActionInstalled = QuickActionInstaller.isInstalled
    @State private var quickActionError: String?

    var body: some View {
        TabView(selection: $navigation.tab) {
            general.tabItem { Label("일반", systemImage: "gearshape") }.tag(SettingsTab.general)
            watching.tabItem { Label("자동 감시", systemImage: "eye") }.tag(SettingsTab.watching)
            history.tabItem { Label("기록", systemImage: "clock") }.tag(SettingsTab.history)
            about.tabItem { Label("정보", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .frame(width: 460, height: 420)
    }

    // MARK: - 일반

    private var general: some View {
        Form {
            Section("변환") {
                Picker("기본 방향", selection: $settings.form) {
                    Text("자소 합치기 (NFC)").tag(ItdaForm.nfc)
                    if settings.showReverseDirection {
                        Text("자소 분리 (NFD)").tag(ItdaForm.nfd)
                    }
                }
                .disabled(!settings.showReverseDirection)

                Toggle("역방향(자소 분리)도 메뉴에 표시", isOn: $settings.showReverseDirection)
                    .onChange(of: settings.showReverseDirection) { _, enabled in
                        if !enabled { settings.form = .nfc }
                    }

                Toggle("폴더를 놓으면 하위 폴더까지", isOn: $settings.recursive)
                Toggle("숨김 파일도 포함", isOn: $settings.includeHidden)
            }

            Section("진입점") {
                Toggle("드롭 패널 표시", isOn: $settings.dropletVisible)
                Toggle("드롭 패널을 항상 위에", isOn: $settings.dropletAlwaysOnTop)
                    .disabled(!settings.dropletVisible)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Finder 우클릭 메뉴")
                        Text(quickActionInstalled ? "설치됨 — 우클릭 → 빠른 동작" : "설치되어 있지 않음")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(quickActionInstalled ? "제거" : "설치") { toggleQuickAction() }
                }

                if let quickActionError {
                    Text(quickActionError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func toggleQuickAction() {
        quickActionError = nil
        do {
            if quickActionInstalled {
                try QuickActionInstaller.uninstall()
            } else {
                try QuickActionInstaller.install()
            }
            quickActionInstalled = QuickActionInstaller.isInstalled
        } catch {
            quickActionError = error.localizedDescription
        }
    }

    // MARK: - 자동 감시

    private var watching: some View {
        Form {
            Section {
                Toggle("감시 폴더에서 자동으로 합치기", isOn: $settings.watchEnabled)
                Toggle("외장 드라이브를 꽂으면 훑어보기", isOn: $settings.watchExternalVolumes)
            } footer: {
                Text("새로 생기거나 바뀐 파일만 봅니다. 받는 중인 파일(.crdownload 등)은 건드리지 않습니다.")
                    .font(.caption)
            }

            Section("감시 폴더") {
                if settings.watchedFolders.isEmpty {
                    Text("아직 없습니다. 자주 쓰는 폴더만 넣는 걸 권합니다.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                ForEach(settings.watchedFolders, id: \.self) { path in
                    HStack {
                        Image(systemName: "folder")
                            .foregroundStyle(.secondary)
                        Text(displayPath(path))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button {
                            settings.removeWatchedFolder(path)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                    }
                }

                HStack {
                    Button("폴더 추가…") { addFolder() }
                    Spacer()
                    Button("다운로드") { settings.addWatchedFolder(home("Downloads")) }
                    Button("데스크탑") { settings.addWatchedFolder(home("Desktop")) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func home(_ component: String) -> String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(component).path
    }

    private func displayPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "자동으로 감시할 폴더를 고르세요"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { settings.addWatchedFolder(url.path) }
    }

    // MARK: - 정보

    private var about: some View {
        Form {
            Section("버전") {
                LabeledContent("잇다", value: ItdaVersion.current)
                Toggle("새 버전 자동 확인", isOn: $settings.checkForUpdates)
                HStack {
                    Button("지금 확인") { Updater.shared.check(userInitiated: true) }
                    Spacer()
                    Link("GitHub", destination: URL(string: "https://github.com/\(ItdaVersion.repository)")!)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 기록

    private var history: some View {
        Form {
            Section {
                if controller.history.isEmpty {
                    Text("아직 한 작업이 없습니다.")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                ForEach(controller.history.prefix(20)) { job in
                    HistoryRow(job: job)
                }
            } header: {
                Text("최근 작업")
            } footer: {
                if controller.undoableSession != nil {
                    HStack {
                        Spacer()
                        Button("방금 바꾼 이름 원래대로") { controller.undoLast() }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

/// 기록 한 줄. 바꾸지 못한 파일이 있으면 펼쳐서 파일마다 이유와 해결 방법을 보여준다.
private struct HistoryRow: View {
    let job: JobSummary
    @State private var expanded = true

    var body: some View {
        if job.problems.isEmpty {
            summary
        } else {
            DisclosureGroup(isExpanded: $expanded) {
                ForEach(job.problems) { problem in
                    ProblemRow(problem: problem)
                }
                if job.needsPermission {
                    Button("권한 설정 열기") {
                        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders"
                        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
                    }
                }
            } label: {
                summary
            }
        }
    }

    private var summary: some View {
        HStack {
            if !job.problems.isEmpty {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
            }
            Text(job.detail.map { "\(job.headline) · \($0)" } ?? job.headline)
            if job.automatic {
                Text("자동")
                    .font(.caption2)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Color.secondary.opacity(0.15)))
            }
            Spacer()
            Text(job.at, style: .time)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ProblemRow: View {
    let problem: JobProblem

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(problem.name).fontWeight(.medium)
                Spacer()
                Button("Finder에서 보기") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: problem.folderPath)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            Text(problem.folder)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(problem.reason)
                .font(.callout)
            if let hint = problem.hint {
                Text(hint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}
