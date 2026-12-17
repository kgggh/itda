import Foundation
import ItdaKit
import Combine

/// 이름을 바꾸지 못한 파일 하나. 개발자가 아닌 사람이 읽고 바로 조치할 수 있게 쓴다.
struct JobProblem: Identifiable {
    enum Kind {
        /// macOS가 잇다의 폴더 접근을 막음(EPERM). 시스템 설정에서 풀어야 한다.
        case permission
        /// 파일·폴더 자체가 쓰기 잠금(EACCES). Finder의 정보 가져오기에서 풀어야 한다.
        case locked
        /// 같은 이름의 다른 파일이 이미 있음.
        case duplicate
        /// 그 사이 옮겨지거나 지워짐.
        case missing
        case readOnly
        case inUse
        case other
    }

    let id = UUID()
    let name: String
    /// 파일이 있던 폴더. 홈은 ~로 줄인다.
    let folder: String
    let folderPath: String
    let kind: Kind
    /// 사람이 읽는 이유 한 줄.
    let reason: String
    /// 어떻게 하면 되는지 한 줄. 없으면 nil.
    let hint: String?
}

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
    /// 바꾸지 못한 파일들(충돌·실패). 설정의 기록에서 보여준다.
    var problems: [JobProblem] = []
    /// 자동 감시가 돌린 작업인지.
    let automatic: Bool
    /// 되돌리기 작업인지. 헤드라인을 "합침" 대신 "되돌림"으로 쓴다.
    var isUndo = false

    /// 되돌리기는 바뀐 게 없어도 결과를 알려준다.
    var isEmpty: Bool { !isUndo && renamed == 0 && collisions == 0 && failures == 0 }

    var headline: String {
        if renamed > 0 {
            if isUndo { return "\(renamed)개 원래 이름으로 되돌림" }
            return "\(renamed)개 \(form == .nfc ? "합침" : "분리함")"
        }
        if problemCount > 0 { return isUndo ? "\(problemCount)개 되돌리지 못함" : "\(problemCount)개 바꾸지 못함" }
        if isUndo { return "되돌릴 파일이 없음 (옮겨졌거나 지워짐)" }
        return "바꿀 게 없음"
    }

    var problemCount: Int { collisions + failures }

    /// 일부만 실패했을 때 헤드라인 옆에 붙이는 말.
    var detail: String? {
        guard renamed > 0, problemCount > 0 else { return nil }
        return "\(problemCount)개는 바꾸지 못함"
    }

    /// 권한 문제가 하나라도 있는지. 있으면 시스템 설정을 여는 버튼을 보여준다.
    var needsPermission: Bool { problems.contains { $0.kind == .permission } }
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
                                     problems: Self.problems(in: report),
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

    /// 실패·충돌을 사람이 읽을 문장으로. 시스템 오류 문구(영어)는 흔한 것만 우리말로 바꾼다.
    nonisolated static func problems(in report: ItdaReport) -> [JobProblem] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return report.results.compactMap { result in
            let kind: JobProblem.Kind
            let reason: String
            let hint: String?
            switch result.outcome {
            case .renamed:
                return nil
            case .collision(let name):
                kind = .duplicate
                reason = "같은 이름(\(name))의 다른 파일이 이미 있어서 건너뛰었어요."
                hint = "둘 중 하나의 이름을 바꾼 뒤 다시 해 보세요."
            case .failed(let raw):
                (kind, reason, hint) = explain(raw)
            }
            let folder = result.directory
            return JobProblem(name: result.name.precomposedStringWithCanonicalMapping,
                              folder: folder.hasPrefix(home) ? "~" + folder.dropFirst(home.count) : folder,
                              folderPath: folder,
                              kind: kind, reason: reason, hint: hint)
        }
    }

    nonisolated static func explain(_ raw: String) -> (JobProblem.Kind, String, String?) {
        if raw.contains("Operation not permitted") {
            return (.permission, "macOS가 잇다의 이 폴더 접근을 막았어요.",
                    "아래 [권한 설정 열기]에서 잇다를 켜 주세요. 파일에 '잠금'이 걸려 있다면 Finder에서 정보 가져오기(⌘I) → 잠금을 꺼 주세요.")
        }
        if raw.contains("Permission denied") {
            return (.locked, "이 폴더가 쓰기 잠금이라 이름을 바꿀 수 없어요.",
                    "Finder에서 이 폴더를 선택하고 정보 가져오기(⌘I) → 공유 및 권한에서 내 계정을 '읽기 및 쓰기'로 바꿔 주세요.")
        }
        if raw.contains("No such file") || raw.contains("파일을 찾을 수 없음") {
            return (.missing, "그 사이 파일이 옮겨졌거나 지워졌어요.", nil)
        }
        if raw.contains("Read-only file system") {
            return (.readOnly, "읽기 전용 디스크라 이름을 바꿀 수 없어요.", "디스크의 잠금이나 공유 설정을 확인해 주세요.")
        }
        if raw.contains("Resource busy") {
            return (.inUse, "다른 앱이 이 파일을 쓰고 있어요.", "그 앱을 닫고 다시 해 보세요.")
        }
        return (.other, "이름을 바꾸지 못했어요. (\(raw))", nil)
    }

    /// 되돌릴 수 있는 가장 최근 작업의 파일 수. 메뉴 문구에 쓴다.
    var undoableCount: Int? {
        guard let id = undoableSession else { return nil }
        return UndoLog.shared.session(id: id)?.count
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
                let summary = JobSummary(form: Settings.shared.form,
                                         renamed: report.renamedCount,
                                         collisions: 0,
                                         failures: report.failureCount,
                                         undoSessionID: nil,
                                         sampleNames: [],
                                         problems: Self.problems(in: report),
                                         automatic: false,
                                         isUndo: true)
                self.lastJob = summary
                self.history.insert(summary, at: 0)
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
