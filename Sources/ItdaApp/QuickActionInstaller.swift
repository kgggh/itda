import Foundation
import AppKit
import ItdaKit

/// Finder 우클릭 → "빠른 동작"에 들어가는 Automator 워크플로를 깔고 지운다.
///
/// Xcode 없이 Finder 확장을 만들 수는 없지만, `~/Library/Services`의 `.workflow` 번들은
/// plist 두 개일 뿐이라 앱이 직접 써넣으면 된다. 워크플로는 앱 번들 안의 `itda` CLI를 부르므로
/// 되돌리기 기록도 앱과 같은 곳에 쌓인다.
enum QuickActionInstaller {
    static let serviceName = "자소 합치기"

    static var installedURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Services/\(serviceName).workflow")
    }

    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: installedURL.appendingPathComponent("Contents/document.wflow").path)
    }

    /// 앱 번들에 같이 들어 있는 CLI. `Tools/make-app.sh`가 여기에 복사한다.
    /// 파일명이 `itda-cli`인 이유: macOS는 대소문자를 구분하지 않아 `itda`로 두면 앱 본체 `Itda`를 덮어쓴다.
    static var bundledCLI: URL? {
        let candidate = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/itda-cli")
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }

    enum InstallError: LocalizedError {
        case cliMissing
        case writeFailed(String)

        var errorDescription: String? {
            switch self {
            case .cliMissing:
                return "앱 번들 안에서 itda-cli 실행 파일을 찾지 못했습니다. Tools/make-app.sh로 다시 빌드하세요."
            case .writeFailed(let reason):
                return reason
            }
        }
    }

    // MARK: - 설치

    static func install() throws {
        guard let cli = bundledCLI else { throw InstallError.cliMissing }

        let contents = installedURL.appendingPathComponent("Contents")
        do {
            try? FileManager.default.removeItem(at: installedURL)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try write(infoPlist(), to: contents.appendingPathComponent("Info.plist"))
            try write(workflow(cliPath: cli.path), to: contents.appendingPathComponent("document.wflow"))
        } catch let error as InstallError {
            throw error
        } catch {
            throw InstallError.writeFailed(error.localizedDescription)
        }

        flushServicesCache()
    }

    static func uninstall() throws {
        try? FileManager.default.removeItem(at: installedURL)
        flushServicesCache()
    }

    /// 서비스 메뉴를 다시 읽게 한다. 안 하면 재로그인 전까지 안 보일 수 있다.
    private static func flushServicesCache() {
        let pbs = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
        guard FileManager.default.isExecutableFile(atPath: pbs.path) else { return }
        let task = Process()
        task.executableURL = pbs
        task.arguments = ["-flush"]
        try? task.run()
    }

    private static func write(_ plist: [String: Any], to url: URL) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                     format: .xml,
                                                     options: 0)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - plist 내용

    private static func infoPlist() -> [String: Any] {
        [
            "NSServices": [[
                "NSMenuItem": ["default": serviceName],
                "NSMessage": "runWorkflowAsService",
                "NSIconName": "NSActionTemplate",
                "NSBackgroundColorName": "background",
                // 파일과 폴더 모두 받는다.
                "NSSendFileTypes": ["public.item"],
                // Finder에서만 보이게. 다른 앱의 우클릭 메뉴까지 어지럽히지 않는다.
                "NSRequiredContext": ["NSApplicationIdentifier": "com.apple.finder"],
            ]],
        ]
    }

    /// Automator "셸 스크립트 실행" 액션 하나짜리 워크플로.
    private static func workflow(cliPath: String) -> [String: Any] {
        [
            "AMApplicationBuild": "534",
            "AMApplicationVersion": "2.10",
            "AMDocumentVersion": "2",
            "connectors": [String: Any](),
            "actions": [[
                "isViewVisible": 1,
                "action": [
                    "ActionBundlePath": "/System/Library/Automator/Run Shell Script.action",
                    "ActionName": "Run Shell Script",
                    "ActionParameters": [
                        "COMMAND_STRING": script(cliPath: cliPath),
                        "CheckedForUserDefaultShell": 1,
                        "inputMethod": 1,          // 선택 항목을 인자로 넘긴다
                        "shell": "/bin/zsh",
                        "source": "",
                    ],
                    "AMAccepts": [
                        "Container": "List",
                        "Optional": 1,
                        "Types": ["com.apple.cocoa.string"],
                    ],
                    "AMProvides": [
                        "Container": "List",
                        "Types": ["com.apple.cocoa.string"],
                    ],
                    "AMActionVersion": "2.0.3",
                    "AMApplication": ["Automator"],
                    "AMParameterProperties": [
                        "COMMAND_STRING": [String: Any](),
                        "CheckedForUserDefaultShell": [String: Any](),
                        "inputMethod": [String: Any](),
                        "shell": [String: Any](),
                        "source": [String: Any](),
                    ],
                    "BundleIdentifier": "com.apple.RunShellScript",
                    "CFBundleVersion": "2.0.3",
                    "Class Name": "RunShellScriptAction",
                    "CanShowSelectedItemsWhenRun": 0,
                    "CanShowWhenRun": 1,
                    "Category": ["AMCategoryUtilities"],
                    "InputUUID": UUID().uuidString,
                    "OutputUUID": UUID().uuidString,
                    "UUID": UUID().uuidString,
                    "UnlocalizedApplications": ["Automator"],
                    "conversionLabel": 0,
                    "isViewVisible": 1,
                    "location": "309.000000:305.000000",
                    "nibPath": "/System/Library/Automator/Run Shell Script.action/Contents/Resources/Base.lproj/main.nib",
                ],
            ]],
            "workflowMetaData": [
                "applicationBundleID": "com.apple.finder",
                "applicationBundleIDsByPath": ["/System/Library/CoreServices/Finder.app": "com.apple.finder"],
                "applicationPath": "/System/Library/CoreServices/Finder.app",
                "applicationPaths": ["/System/Library/CoreServices/Finder.app"],
                "inputTypeIdentifier": "com.apple.Automator.fileSystemObject",
                "outputTypeIdentifier": "com.apple.Automator.nothing",
                "presentationMode": 15,
                "processesInput": 0,
                "serviceApplicationBundleID": "com.apple.finder",
                "serviceApplicationPath": "/System/Library/CoreServices/Finder.app",
                "serviceInputTypeIdentifier": "com.apple.Automator.fileSystemObject",
                "serviceOutputTypeIdentifier": "com.apple.Automator.nothing",
                "serviceProcessesInput": 0,
                "systemImageName": "NSActionTemplate",
                "useAutomaticInputType": 0,
                "workflowTypeIdentifier": "com.apple.Automator.servicesMenu",
            ],
        ]
    }

    /// 선택한 항목을 CLI에 넘기고, 결과를 알림으로 띄운다.
    /// Quick Action은 출력을 보여주지 않으므로 알림이 유일한 피드백이다.
    ///
    /// CLI 경로는 설치 당시 절대경로를 박아두지 않고, 실행될 때마다 번들 ID로 다시 찾는다.
    /// 안 그러면 `Itda.app`을 `/Applications`로 옮기거나 새 버전으로 바꿔치기한 순간
    /// Quick Action이 존재하지 않는 경로를 가리키게 된다. 그 조회가 실패할 때만
    /// 설치 당시 경로로 폴백한다.
    private static func script(cliPath: String) -> String {
        let quoted = cliPath.replacingOccurrences(of: "'", with: "'\\''")
        return """
        APP="$(osascript -e 'POSIX path of (path to application id "app.itda.Itda")' 2>/dev/null)"
        BIN="${APP%/}/Contents/MacOS/itda-cli"
        [ -x "$BIN" ] || BIN='\(quoted)'
        [ -x "$BIN" ] || { \
        osascript -e 'display notification "Itda.app을 찾을 수 없습니다" with title "자소 합치기"'; exit 1; }
        OUT="$("$BIN" --quiet "$@" 2>&1)"
        osascript -e 'on run argv
        display notification (item 1 of argv) with title "자소 합치기"
        end run' "$OUT" >/dev/null 2>&1
        """
    }
}
