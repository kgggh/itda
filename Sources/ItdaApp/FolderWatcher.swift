import Foundation
import AppKit
import ItdaKit
import Combine

/// 감시 폴더에 새로 생긴 분리된 이름을 자동으로 합친다.
///
/// FSEvents는 다운로드가 진행되는 동안에도 계속 울리므로, 조용해지고 나서 한 번만 훑는다.
/// 받는 중인 파일(`.crdownload` 등)은 스캐너가 걸러낸다.
@MainActor
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private var debounce: Timer?
    private var dirtyPaths: Set<String> = []
    private var cancellables: Set<AnyCancellable> = []
    private let settings = Settings.shared

    /// 이벤트가 멎고 이만큼 기다린 뒤에 훑는다.
    private let quietPeriod: TimeInterval = 2.5

    init() {
        settings.$watchEnabled
            .combineLatest(settings.$watchedFolders, settings.$watchExternalVolumes)
            .sink { [weak self] _, _, _ in
                Task { @MainActor in self?.restart() }
            }
            .store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(volumeMounted(_:)),
                              name: NSWorkspace.didMountNotification, object: nil)
    }

    deinit { Self.tearDown(stream) }

    // MARK: - 스트림

    func restart() {
        Self.tearDown(stream)
        stream = nil

        guard settings.watchEnabled else { return }
        let paths = settings.watchedFolders.filter { RawFS.exists($0) }
        guard !paths.isEmpty else { return }

        let context = UnsafeMutablePointer<FSEventStreamContext>.allocate(capacity: 1)
        context.initialize(to: FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil))
        defer { context.deallocate() }

        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes
                           | kFSEventStreamCreateFlagFileEvents
                           | kFSEventStreamCreateFlagNoDefer)

        guard let created = FSEventStreamCreate(
            kCFAllocatorDefault,
            { _, info, count, eventPaths, _, _ in
                guard let info,
                      let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String]
                else { return }
                let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
                let touched = Array(paths.prefix(count))
                Task { @MainActor in watcher.markDirty(touched) }
            },
            context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,
            flags
        ) else { return }

        FSEventStreamSetDispatchQueue(created, DispatchQueue.main)
        FSEventStreamStart(created)
        stream = created
    }

    nonisolated private static func tearDown(_ stream: FSEventStreamRef?) {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    // MARK: - 디바운스

    private func markDirty(_ paths: [String]) {
        // 파일 단위 이벤트가 오므로 부모 폴더로 묶는다. 우리가 방금 만든 임시 이름은 무시.
        for path in paths where !RawFS.lastComponent(of: path).hasPrefix(".itda-") {
            dirtyPaths.insert(RawFS.parent(of: path))
        }
        guard !dirtyPaths.isEmpty else { return }

        debounce?.invalidate()
        debounce = Timer.scheduledTimer(withTimeInterval: quietPeriod, repeats: false) { _ in
            Task { @MainActor in self.flush() }
        }
    }

    private func flush() {
        let paths = Array(dirtyPaths)
        dirtyPaths.removeAll()
        guard !paths.isEmpty else { return }
        // 이벤트가 알려준 폴더만 본다. 하위로 또 내려가면 같은 일을 여러 번 하게 된다.
        ItdaController.shared.run(paths: paths, recursive: false, automatic: true)
    }

    // MARK: - 외장 볼륨

    @objc private func volumeMounted(_ note: Notification) {
        guard settings.watchExternalVolumes,
              let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
        else { return }

        // 꽂자마자 긁으면 마운트가 덜 끝났을 수 있다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            ItdaController.shared.run(paths: [url.path], automatic: true)
        }
    }
}
