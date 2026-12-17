import Foundation
import ItdaKit
import Combine

/// 한 번의 작업 결과. UI에 띄우고 히스토리에 쌓는다.
struct JobSummary: Identifiable {
    let id = UUID()
    let at = Date()
    let form: ItdaForm
    let renamed: Int
    let collisions: Int
    let failures: Int
    let undoSessionID: String?
    let sampleNames: [String]
    /// 자동 감시가 돌린 작업인지.
    let automatic: Bool

    var isEmpty: Bool { renamed == 0 && collisions == 0 && failures == 0 }

    var headline: String {
        if renamed > 0 { return "\(renamed)개 \(form == .nfc ? "합침" : "분리함")" }
        if failures > 0 { return "\(failures)개 실패" }
        if collisions > 0 { return "\(collisions)개 충돌" }
        return "바꿀 게 없음"
    }

    var detail: String? {
        var parts: [String] = []
        if collisions > 0 { parts.append("충돌 \(collisions)") }
        if failures > 0 { parts.append("실패 \(failures)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// 모든 진입점(메뉴바 / 드롭 패널 / 폴더 감시 / Quick Action)이 거쳐 가는 단일 실행기.
@MainActor
final class ItdaController: ObservableObject {
    static let shared = ItdaController()

    @Published private(set) var isRunning = false
    @Published private(set) var lastJob: JobSummary?
    @Published private(set) var history: [JobSummary] = []
    /// 되돌릴 수 있는 가장 최근 세션.
    @Published private(set) var undoableSession: String?

    private let queue = DispatchQueue(label: "app.itda.worker", qos: .userInitiated)
    private let settings = Settings.shared

    private init() {
        undoableSession = UndoLog.shared.sessions(limit: 1).first?.id
    }

    // MARK: - 실행

    func run(paths: [String],
             form: ItdaForm? = nil,
             recursive: Bool? = nil,
             automatic: Bool = false) {
        guard !paths.isEmpty else { return }
        let options = ScanOptions(form: form ?? settings.form,
                                  recursive: recursive ?? settings.recursive,
                                  includeHidden: settings.includeHidden)
        isRunning = true

        queue.async { [weak self] in
            let items = ItdaScanner.scan(paths, options: options)
            let report = ItdaRenamer.apply(items)
            let sample = report.results.compactMap { result -> String? in
                if case .renamed(_, let to) = result.outcome { return to }
                return nil
            }
            let summary = JobSummary(form: options.form,
                                     renamed: report.renamedCount,
                                     collisions: report.collisionCount,
                                     failures: report.failureCount,
                                     undoSessionID: report.undoSessionID,
                                     sampleNames: Array(sample.prefix(4)),
                                     automatic: automatic)
            Task { @MainActor in self?.finish(summary) }
        }
    }

    func runOnDroppedURLs(_ urls: [URL], form: ItdaForm? = nil) {
        // URL의 `.path`는 NFD로 분해되어 있지만, 엔진이 부모 디렉토리를 되짚어 진짜 이름을 찾는다.
        run(paths: urls.map(\.path), form: form)
    }

    private func finish(_ summary: JobSummary) {
        isRunning = false
        lastJob = summary
        if !summary.isEmpty {
            history.insert(summary, at: 0)
            history = Array(history.prefix(20))
        }
        if let session = summary.undoSessionID { undoableSession = session }
    }

    // MARK: - 되돌리기

    func undoLast() {
        guard let session = undoableSession else { return }
        isRunning = true
        queue.async { [weak self] in
            let report = UndoLog.shared.undo(sessionID: session)
            let next = UndoLog.shared.sessions(limit: 1).first?.id
            Task { @MainActor in
                guard let self else { return }
                self.isRunning = false
                self.undoableSession = next
                self.lastJob = JobSummary(form: Settings.shared.form,
                                          renamed: report.renamedCount,
                                          collisions: 0,
                                          failures: report.failureCount,
                                          undoSessionID: nil,
                                          sampleNames: [],
                                          automatic: false)
                self.history.insert(
                    JobSummary(form: Settings.shared.form,
                               renamed: report.renamedCount,
                               collisions: 0,
                               failures: report.failureCount,
                               undoSessionID: nil,
                               sampleNames: ["되돌림"],
                               automatic: false),
                    at: 0)
            }
        }
    }

    // MARK: - 미리보기

    /// 감시 폴더에 지금 몇 개가 분리된 채로 있는지. 메뉴바 상태 표시에 쓴다.
    func pendingCount(in paths: [String], completion: @escaping (Int) -> Void) {
        let options = settings.scanOptions
        queue.async {
            let count = ItdaScanner.scan(paths, options: options).count
            Task { @MainActor in completion(count) }
        }
    }
}
