import AppKit

/// GUI를 띄우지 않고 끝내는 숨은 플래그들. Settings 화면의 버튼과 같은 동작을
/// 터미널에서, 혹은 설치 스크립트에서 돌릴 수 있게 한다.
@MainActor
func runHeadlessCommandIfAny() -> Bool {
    let args = Set(CommandLine.arguments.dropFirst())
    if args.contains("--install-quick-action") {
        do {
            try QuickActionInstaller.install()
            print("설치됨: \(QuickActionInstaller.installedURL.path)")
        } catch {
            FileHandle.standardError.write(Data("실패: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        return true
    }
    if args.contains("--uninstall-quick-action") {
        do {
            try QuickActionInstaller.uninstall()
            print("제거됨")
        } catch {
            FileHandle.standardError.write(Data("실패: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
        return true
    }
    return false
}

// SwiftUI의 `App` 대신 AppKit으로 직접 올린다. 메뉴바 전용 앱이라 씬이 필요 없고,
// Xcode 없이 SPM으로 빌드해서 번들로 조립하는 구조와도 맞다. (Tools/make-app.sh)
@MainActor
func launch() {
    if runHeadlessCommandIfAny() { exit(0) }

    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    // ARC가 델리게이트를 놓지 않도록 붙잡아 둔다. NSApplication은 델리게이트를 weak로 잡는다.
    objc_setAssociatedObject(application, "itda.delegate", delegate, .OBJC_ASSOCIATION_RETAIN)
    application.run()
}

MainActor.assumeIsolated { launch() }
