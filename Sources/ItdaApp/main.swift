import AppKit

// SwiftUI의 `App` 대신 AppKit으로 직접 올린다. 메뉴바 전용 앱이라 씬이 필요 없고,
// Xcode 없이 SPM으로 빌드해서 번들로 조립하는 구조와도 맞다. (Tools/make-app.sh)
@MainActor
func launch() {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    // ARC가 델리게이트를 놓지 않도록 붙잡아 둔다. NSApplication은 델리게이트를 weak로 잡는다.
    objc_setAssociatedObject(application, "itda.delegate", delegate, .OBJC_ASSOCIATION_RETAIN)
    application.run()
}

MainActor.assumeIsolated { launch() }
