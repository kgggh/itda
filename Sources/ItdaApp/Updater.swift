import Foundation
import AppKit
import ItdaKit

/// GitHub Releases로 새 버전을 확인하고, 원하면 그 자리에서 내려받아 교체한다.
///
/// 앱이 직접(URLSession) 내려받은 파일에는 격리(quarantine) 속성이 붙지 않으므로, 처음 설치 때처럼
/// 다시 "그래도 열기"를 거칠 필요가 없다. 혹시 붙어 있어도 교체 전에 지운다.
/// 앱 폴더에 쓸 수 없거나 앱이 격리된 임시 경로(App Translocation)에서 돌고 있으면 릴리스 페이지로 안내한다.
@MainActor
final class Updater {
    static let shared = Updater()

    struct Release {
        let version: String
        let tag: String
        let pageURL: URL
        let notes: String
        /// 릴리스에 첨부된 앱 zip. 없으면 자동 설치를 못 하고 페이지만 열어준다.
        let downloadURL: URL?
    }

    private var progressPanel: NSPanel?

    @Published private(set) var isChecking = false

    private var checkInterval: TimeInterval { 24 * 60 * 60 }

    /// 앱을 켤 때. 하루에 한 번만, 설정이 켜져 있을 때만, 조용히.
    func checkOnLaunchIfDue() {
        guard Settings.shared.checkForUpdates else { return }
        if let last = Settings.shared.lastUpdateCheck,
           Date().timeIntervalSince(last) < checkInterval { return }
        check(userInitiated: false)
    }

    func check(userInitiated: Bool) {
        guard !isChecking else { return }
        isChecking = true

        Task {
            defer { isChecking = false }
            Settings.shared.lastUpdateCheck = Date()

            do {
                guard let release = try await fetchLatest() else {
                    if userInitiated { presentUpToDate() }
                    return
                }
                if isNewer(release.version, than: ItdaVersion.current) {
                    present(release)
                } else if userInitiated {
                    presentUpToDate()
                }
            } catch {
                if userInitiated { presentFailure(error) }
            }
        }
    }

    // MARK: - 네트워크

    private func fetchLatest() async throws -> Release? {
        let endpoint = "https://api.github.com/repos/\(ItdaVersion.repository)/releases/latest"
        guard let url = URL(string: endpoint) else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Itda/\(ItdaVersion.current)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        // 릴리스가 아직 하나도 없으면 404. 오류로 볼 일은 아니다.
        if http.statusCode == 404 { return nil }
        guard http.statusCode == 200 else {
            throw NSError(domain: "Itda.Updater", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "GitHub이 \(http.statusCode)로 응답했습니다.",
            ])
        }

        struct Payload: Decodable {
            let tag_name: String
            let html_url: String
            let body: String?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]?
            struct Asset: Decodable {
                let name: String
                let browser_download_url: String
            }
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.draft != true, payload.prerelease != true,
              let page = URL(string: payload.html_url) else { return nil }

        return Release(version: payload.tag_name.hasPrefix("v")
                        ? String(payload.tag_name.dropFirst()) : payload.tag_name,
                       tag: payload.tag_name,
                       pageURL: page,
                       notes: payload.body ?? "",
                       downloadURL: payload.assets?
                        .first { $0.name.hasPrefix("Itda") && $0.name.hasSuffix(".zip") }
                        .flatMap { URL(string: $0.browser_download_url) })
    }

    /// `1.2.10` > `1.2.9`가 되도록 숫자 단위로 비교한다.
    func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        let b = current.split(separator: ".").map { Int($0.prefix(while: \.isNumber)) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let left = index < a.count ? a[index] : 0
            let right = index < b.count ? b[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    // MARK: - 안내

    private func present(_ release: Release) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "새 버전 \(release.version)이 있습니다"
        let notes = Self.plainNotes(release.notes)
        alert.informativeText = notes.isEmpty
            ? "현재 \(ItdaVersion.current) 사용 중입니다."
            : "현재 \(ItdaVersion.current) 사용 중입니다.\n\n\(notes.prefix(400))"

        let canInstall = release.downloadURL != nil && installTarget() != nil
        alert.addButton(withTitle: canInstall ? "지금 업데이트" : "릴리스 페이지 열기")
        alert.addButton(withTitle: "나중에")
        alert.addButton(withTitle: "업데이트 확인 끄기")
        if canInstall { alert.informativeText += "\n\n업데이트하면 잇다가 잠깐 꺼졌다가 다시 켜집니다." }

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if canInstall { install(release) } else { NSWorkspace.shared.open(release.pageURL) }
        case .alertThirdButtonReturn: Settings.shared.checkForUpdates = false
        default: break
        }
    }

    /// 릴리스 노트에서 알림에 보여줄 부분만. 설치 안내(처음 설치하는 사람용)는 빼고 마크다운 기호를 걷어낸다.
    static func plainNotes(_ markdown: String) -> String {
        var lines: [String] = []
        for line in markdown.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## 설치") { break }
            if trimmed.hasPrefix("#") { continue }
            lines.append(line.replacingOccurrences(of: "**", with: "")
                            .replacingOccurrences(of: "`", with: ""))
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 설치

    /// 교체할 수 있는 앱 위치. 쓸 수 없는 곳이면 nil.
    private func installTarget() -> URL? {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app",
              !app.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path),
              FileManager.default.isWritableFile(atPath: app.path)
        else { return nil }
        return app
    }

    func install(_ release: Release) {
        guard let downloadURL = release.downloadURL, let target = installTarget() else {
            NSWorkspace.shared.open(release.pageURL); return
        }
        showProgress("잇다 \(release.version) 내려받는 중…")

        Task {
            do {
                let newApp = try await prepare(downloadURL, version: release.version, replacing: target)
                try relaunch(replacing: target, with: newApp)
            } catch {
                hideProgress()
                presentInstallFailure(error, release: release)
            }
        }
    }

    /// 내려받아 풀고, 정말 잇다의 그 버전인지 확인한 새 앱의 위치를 돌려준다.
    /// 교체할 앱과 같은 볼륨에 풀어서 마지막 교체가 이동(rename) 한 번으로 끝나게 한다.
    private func prepare(_ url: URL, version: String, replacing target: URL) async throws -> URL {
        let fm = FileManager.default
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask,
                              appropriateFor: target, create: true)

        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("Itda/\(ItdaVersion.current)", forHTTPHeaderField: "User-Agent")
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw Self.failure("내려받기가 \(http.statusCode)로 실패했습니다.")
        }
        let zip = work.appendingPathComponent("update.zip")
        try fm.moveItem(at: downloaded, to: zip)

        try await Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, work.path])
        let newApp = work.appendingPathComponent(target.lastPathComponent)
        guard let bundle = Bundle(url: newApp),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
        else { throw Self.failure("내려받은 파일이 잇다 \(version)이 아닙니다.") }

        // 혹시 격리 속성이 붙었으면 지운다. 안 그러면 새 앱을 열 때 macOS가 다시 막는다.
        try await Self.run("/usr/bin/xattr", ["-cr", newApp.path])
        return newApp
    }

    /// 잇다가 꺼지기를 기다렸다가 앱을 바꿔치고 다시 여는 스크립트를 띄우고 종료한다.
    /// 교체가 실패하면 원래 앱을 되돌려 놓고 그걸 다시 연다.
    private func relaunch(replacing target: URL, with newApp: URL) throws {
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        backup="$4/Itda-old.app"
        if mv "$2" "$backup"; then
            if mv "$3" "$2"; then rm -rf "$backup"; else mv "$backup" "$2"; fi
        fi
        open "$2"
        rm -rf "$4"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "itda-update",
                             String(ProcessInfo.processInfo.processIdentifier),
                             target.path, newApp.path, newApp.deletingLastPathComponent().path]
        try process.run()
        NSApp.terminate(nil)
    }

    nonisolated private static func run(_ tool: String, _ arguments: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 { continuation.resume() }
                else { continuation.resume(throwing: failure("\(tool) 실행에 실패했습니다.")) }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
    }

    nonisolated private static func failure(_ message: String) -> NSError {
        NSError(domain: "Itda.Updater", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    private func showProgress(_ message: String) {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 64),
                            styleMask: [.titled, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "잇다 업데이트"
        panel.level = .floating
        let spinner = NSProgressIndicator(frame: NSRect(x: 20, y: 22, width: 20, height: 20))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: message)
        label.frame = NSRect(x: 50, y: 22, width: 220, height: 20)
        panel.contentView?.addSubview(spinner)
        panel.contentView?.addSubview(label)
        panel.center()
        panel.orderFrontRegardless()
        progressPanel = panel
    }

    private func hideProgress() {
        progressPanel?.orderOut(nil)
        progressPanel = nil
    }

    private func presentInstallFailure(_ error: Error, release: Release) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "업데이트하지 못했습니다"
        alert.informativeText = "\(error.localizedDescription)\n\n릴리스 페이지에서 직접 내려받을 수 있습니다."
        alert.addButton(withTitle: "릴리스 페이지 열기")
        alert.addButton(withTitle: "닫기")
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(release.pageURL) }
    }

    private func presentUpToDate() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "최신 버전입니다"
        alert.informativeText = "잇다 \(ItdaVersion.current)"
        alert.addButton(withTitle: "확인")
        alert.runModal()
    }

    private func presentFailure(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "업데이트를 확인하지 못했습니다"
        alert.informativeText = error.localizedDescription
        alert.addButton(withTitle: "확인")
        alert.runModal()
    }
}
