import Foundation
import AppKit
import ItdaKit

/// GitHub Releases로 새 버전을 확인한다.
///
/// 교체까지 자동으로 하지는 않는다. 서명되지 않은 앱은 내려받는 순간 격리(quarantine) 속성이
/// 다시 붙어서, 자동으로 바꿔치기해봐야 사용자가 또 한 번 허용해줘야 한다. 그래서 릴리스
/// 페이지를 열어주는 데까지만 한다. (README의 설치 안내와 같은 흐름)
@MainActor
final class Updater {
    static let shared = Updater()

    struct Release {
        let version: String
        let tag: String
        let pageURL: URL
        let notes: String
    }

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
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard payload.draft != true, payload.prerelease != true,
              let page = URL(string: payload.html_url) else { return nil }

        return Release(version: payload.tag_name.hasPrefix("v")
                        ? String(payload.tag_name.dropFirst()) : payload.tag_name,
                       tag: payload.tag_name,
                       pageURL: page,
                       notes: payload.body ?? "")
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
        alert.informativeText = release.notes.isEmpty
            ? "현재 \(ItdaVersion.current) 사용 중입니다."
            : "현재 \(ItdaVersion.current) 사용 중입니다.\n\n\(release.notes.prefix(400))"
        alert.addButton(withTitle: "릴리스 페이지 열기")
        alert.addButton(withTitle: "나중에")
        alert.addButton(withTitle: "업데이트 확인 끄기")

        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(release.pageURL)
        case .alertThirdButtonReturn: Settings.shared.checkForUpdates = false
        default: break
        }
    }

    private func presentUpToDate() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "최신 버전입니다"
        alert.informativeText = "Itda \(ItdaVersion.current)"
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
