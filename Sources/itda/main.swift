import Foundation
import ItdaKit

// MARK: - 인자 파싱

struct CLIOptions {
    var form: ItdaForm = .nfc
    var paths: [String] = []
    var dryRun = false
    var recursive = true
    var includeHidden = false
    var descendIntoBundles = false
    var quiet = false
    var json = false
}

enum Command {
    case normalize(CLIOptions)
    case undo(sessionID: String?)
    case list
    case help
    case version
}

struct CLIError: Error { let message: String }

func parse(_ argv: [String]) -> Result<Command, CLIError> {
    var opts = CLIOptions()
    var it = argv.makeIterator()
    var pendingUndo: (requested: Bool, id: String?) = (false, nil)
    var listRequested = false

    while let arg = it.next() {
        switch arg {
        case "-h", "--help": return .success(.help)
        case "-V", "--version": return .success(.version)
        case "-n", "--check", "--dry-run": opts.dryRun = true
        case "--nfd", "--split": opts.form = .nfd
        case "--nfc", "--join": opts.form = .nfc
        case "--no-recursive": opts.recursive = false
        case "--hidden": opts.includeHidden = true
        case "--bundles": opts.descendIntoBundles = true
        case "-q", "--quiet": opts.quiet = true
        case "--json": opts.json = true
        case "--list": listRequested = true
        case "--undo":
            pendingUndo.requested = true
        default:
            if arg.hasPrefix("--undo=") {
                pendingUndo = (true, String(arg.dropFirst("--undo=".count)))
            } else if arg.hasPrefix("-") {
                return .failure(CLIError(message: "알 수 없는 옵션: \(arg)"))
            } else if pendingUndo.requested && pendingUndo.id == nil {
                // `--undo <id>` 형태. 경로처럼 보이면 세션 id가 아니다.
                if arg.contains("/") { opts.paths.append(arg) }
                else { pendingUndo.id = arg }
            } else {
                opts.paths.append(arg)
            }
        }
    }

    if listRequested { return .success(.list) }
    if pendingUndo.requested { return .success(.undo(sessionID: pendingUndo.id)) }
    if opts.paths.isEmpty { return .failure(CLIError(message: "경로를 하나 이상 지정하세요.")) }
    return .success(.normalize(opts))
}

// MARK: - 출력

let isTTY = isatty(STDOUT_FILENO) == 1
func dim(_ s: String) -> String { isTTY ? "\u{1B}[2m\(s)\u{1B}[0m" : s }
func green(_ s: String) -> String { isTTY ? "\u{1B}[32m\(s)\u{1B}[0m" : s }
func yellow(_ s: String) -> String { isTTY ? "\u{1B}[33m\(s)\u{1B}[0m" : s }
func red(_ s: String) -> String { isTTY ? "\u{1B}[31m\(s)\u{1B}[0m" : s }

func printReport(_ results: [ItdaResult], dryRun: Bool, quiet: Bool, json: Bool) {
    if json {
        let payload = results.map { r -> [String: String] in
            switch r.outcome {
            case .renamed(let from, let to):
                return ["path": r.path, "status": dryRun ? "would-rename" : "renamed",
                        "from": from, "to": to]
            case .collision(let name):
                return ["path": r.path, "status": "collision", "blocked_by": name]
            case .failed(let reason):
                return ["path": r.path, "status": "failed", "reason": reason]
            }
        }
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]),
           let text = String(data: data, encoding: .utf8) {
            print(text)
        }
        return
    }

    if !quiet {
        for r in results {
            let dir = r.directory
            switch r.outcome {
            case .renamed(let from, let to):
                print("  \(green(dryRun ? "→" : "✓")) \(to)")
                print("    \(dim(from))  \(dim("in \(dir)"))")
            case .collision(let name):
                print("  \(yellow("⚠")) \(r.name)")
                print("    \(dim("같은 이름의 다른 파일이 이미 있음: \(name)"))")
            case .failed(let reason):
                print("  \(red("✗")) \(r.name)")
                print("    \(dim(reason))")
            }
        }
        if !results.isEmpty { print("") }
    }

    let renamed = results.filter { $0.outcome.didChange }.count
    let collisions = results.filter { if case .collision = $0.outcome { return true } else { return false } }.count
    let failures = results.filter { if case .failed = $0.outcome { return true } else { return false } }.count

    var parts: [String] = []
    if renamed > 0 { parts.append(dryRun ? "\(renamed)개 변경 예정" : green("\(renamed)개 변경됨")) }
    if collisions > 0 { parts.append(yellow("\(collisions)개 충돌")) }
    if failures > 0 { parts.append(red("\(failures)개 실패")) }
    print(parts.isEmpty ? dim("바꿀 이름 없음. 이미 다 합쳐져 있습니다.") : parts.joined(separator: ", "))
}

let helpText = """
itda — 한글 파일명 자소 분리/합치기 (macOS)

사용법:
  itda [옵션] <경로...>
  itda --undo [세션ID]
  itda --list

옵션:
  -n, --check        미리보기만. 파일을 건드리지 않음
      --nfd          자소 분리 방향 (기본은 합치기)
      --no-recursive 하위 폴더로 내려가지 않음
      --hidden       숨김 파일 포함
      --bundles      .app/.rtfd 같은 번들 내부까지 (서명이 깨질 수 있음)
  -q, --quiet        요약만 출력
      --json         결과를 JSON으로 출력
      --undo [ID]    되돌리기. ID 생략 시 가장 최근 실행
      --list         되돌릴 수 있는 실행 목록
  -V, --version      버전
  -h, --help         이 도움말

예시:
  itda --check ~/Downloads        # 뭐가 바뀔지 먼저 확인
  itda ~/Downloads /Volumes/USB   # 실제 적용
  itda --undo                     # 방금 한 거 되돌리기
"""

// MARK: - 실행

switch parse(Array(CommandLine.arguments.dropFirst())) {
case .failure(let error):
    FileHandle.standardError.write(Data("\(red("오류:")) \(error.message)\n\n\(helpText)\n".utf8))
    exit(2)

case .success(.help):
    print(helpText)

case .success(.version):
    print("itda \(ItdaVersion.current)")

case .success(.list):
    let sessions = UndoLog.shared.sessions()
    if sessions.isEmpty {
        print(dim("되돌릴 기록이 없습니다."))
    } else {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        for s in sessions {
            print("  \(s.id)  \(dim(f.string(from: s.startedAt)))  \(s.count)개 파일")
        }
        print("\n\(dim("되돌리기: itda --undo <세션ID>"))")
    }

case .success(.undo(let requestedID)):
    guard let id = requestedID ?? UndoLog.shared.sessions(limit: 1).first?.id else {
        print(dim("되돌릴 기록이 없습니다."))
        exit(0)
    }
    let report = UndoLog.shared.undo(sessionID: id)
    print("세션 \(id) 되돌리는 중…\n")
    printReport(report.results, dryRun: false, quiet: false, json: false)
    exit(report.failureCount > 0 ? 1 : 0)

case .success(.normalize(let opts)):
    let missing = opts.paths.filter { !RawFS.exists($0) }
    if !missing.isEmpty {
        FileHandle.standardError.write(Data(
            "\(red("오류:")) 경로를 찾을 수 없음: \(missing.joined(separator: ", "))\n".utf8))
        exit(2)
    }

    let scanOptions = ScanOptions(form: opts.form,
                                  recursive: opts.recursive,
                                  includeHidden: opts.includeHidden,
                                  descendIntoBundles: opts.descendIntoBundles)
    let items = ItdaScanner.scan(opts.paths, options: scanOptions)

    if opts.dryRun {
        printReport(ItdaRenamer.preview(items), dryRun: true, quiet: opts.quiet, json: opts.json)
        exit(0)
    }

    let report = ItdaRenamer.apply(items)
    printReport(report.results, dryRun: false, quiet: opts.quiet, json: opts.json)
    if let session = report.undoSessionID, !opts.quiet, !opts.json {
        print(dim("되돌리려면: itda --undo \(session)"))
    }
    exit(report.failureCount > 0 ? 1 : 0)
}
