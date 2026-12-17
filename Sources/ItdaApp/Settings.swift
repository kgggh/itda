import Foundation
import ItdaKit
import Combine

/// UserDefaults 기반 설정. 샌드박스가 아니므로 폴더는 그냥 경로로 저장한다.
final class Settings: ObservableObject {
    static let shared = Settings()

    private enum Key {
        static let form = "form"
        static let recursive = "recursive"
        static let includeHidden = "includeHidden"
        static let showReverseDirection = "showReverseDirection"
        static let dropletVisible = "dropletVisible"
        static let dropletAlwaysOnTop = "dropletAlwaysOnTop"
        static let dropletFrame = "dropletFrame"
        static let watchEnabled = "watchEnabled"
        static let watchedFolders = "watchedFolders"
        static let watchExternalVolumes = "watchExternalVolumes"
        static let checkForUpdates = "checkForUpdates"
        static let lastUpdateCheck = "lastUpdateCheck"
    }

    private let defaults = UserDefaults.standard

    private init() {}

    /// `UserDefaults.register(defaults:)`는 쓰지 않는다. 클래스는 저장 프로퍼티 초기화가
    /// `init()` 본문보다 먼저 실행되므로, 거기서 등록해봐야 모든 `@Published` 기본값이
    /// 등록 전에 읽혀서 전부 무시된다(Bool은 키가 없으면 조용히 `false`). 대신 읽을 때마다
    /// 폴백을 명시한다.
    private static func bool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? fallback
    }

    /// 기본 변환 방향. 역방향(자소 분리)은 설정에서 켜야 UI에 나온다.
    @Published var form: ItdaForm = ItdaForm(rawValue: UserDefaults.standard.string(forKey: Key.form) ?? "") ?? .nfc {
        didSet { defaults.set(form.rawValue, forKey: Key.form) }
    }
    @Published var showReverseDirection: Bool = Settings.bool(Key.showReverseDirection, false) {
        didSet { defaults.set(showReverseDirection, forKey: Key.showReverseDirection) }
    }
    @Published var recursive: Bool = Settings.bool(Key.recursive, true) {
        didSet { defaults.set(recursive, forKey: Key.recursive) }
    }
    @Published var includeHidden: Bool = Settings.bool(Key.includeHidden, false) {
        didSet { defaults.set(includeHidden, forKey: Key.includeHidden) }
    }

    // MARK: 드롭 패널

    @Published var dropletVisible: Bool = Settings.bool(Key.dropletVisible, true) {
        didSet { defaults.set(dropletVisible, forKey: Key.dropletVisible) }
    }
    @Published var dropletAlwaysOnTop: Bool = Settings.bool(Key.dropletAlwaysOnTop, true) {
        didSet { defaults.set(dropletAlwaysOnTop, forKey: Key.dropletAlwaysOnTop) }
    }
    var dropletFrame: String? {
        get { defaults.string(forKey: Key.dropletFrame) }
        set { defaults.set(newValue, forKey: Key.dropletFrame) }
    }

    // MARK: 자동 감시

    @Published var watchEnabled: Bool = Settings.bool(Key.watchEnabled, false) {
        didSet { defaults.set(watchEnabled, forKey: Key.watchEnabled) }
    }
    @Published var watchedFolders: [String] = UserDefaults.standard.stringArray(forKey: Key.watchedFolders) ?? [] {
        didSet { defaults.set(watchedFolders, forKey: Key.watchedFolders) }
    }
    @Published var watchExternalVolumes: Bool = Settings.bool(Key.watchExternalVolumes, false) {
        didSet { defaults.set(watchExternalVolumes, forKey: Key.watchExternalVolumes) }
    }

    // MARK: 업데이트

    @Published var checkForUpdates: Bool = Settings.bool(Key.checkForUpdates, true) {
        didSet { defaults.set(checkForUpdates, forKey: Key.checkForUpdates) }
    }
    var lastUpdateCheck: Date? {
        get { defaults.object(forKey: Key.lastUpdateCheck) as? Date }
        set { defaults.set(newValue, forKey: Key.lastUpdateCheck) }
    }

    // MARK: 파생

    var scanOptions: ScanOptions {
        ScanOptions(form: form, recursive: recursive, includeHidden: includeHidden)
    }

    func addWatchedFolder(_ path: String) {
        guard !watchedFolders.contains(where: { $0.isExactly(path) }) else { return }
        watchedFolders.append(path)
    }

    func removeWatchedFolder(_ path: String) {
        watchedFolders.removeAll { $0.isExactly(path) }
    }
}
