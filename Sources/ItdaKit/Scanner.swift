import Foundation

/// 이름을 바꿔야 하는 항목 하나. 경로는 전부 raw UTF-8 `String`이다. (`RawFS` 참고)
public struct ItdaItem: Sendable, Identifiable, Hashable {
    public let parentPath: String
    public let currentName: String
    public let proposedName: String
    public let isDirectory: Bool
    /// `/` 개수. 깊은 것부터 처리해야 상위 폴더 rename 후에도 경로가 유효하다.
    public let depth: Int

    public var currentPath: String { RawFS.join(parentPath, currentName) }
    public var proposedPath: String { RawFS.join(parentPath, proposedName) }
    public var id: Data { currentPath.exactBytes }

    /// 화면 표시 전용. 이 URL의 `.path`는 NFD로 분해되므로 파일 조작에 쓰면 안 된다.
    public var displayURL: URL { URL(fileURLWithPath: currentPath) }
}

public struct ScanOptions: Sendable {
    public var form: ItdaForm = .nfc
    /// 폴더를 재귀적으로 훑을지.
    public var recursive: Bool = true
    /// `.DS_Store` 등 숨김 파일 포함 여부.
    public var includeHidden: Bool = false
    /// `.app`, `.rtfd` 같은 번들 내부까지 들어갈지. 코드 서명이 깨질 수 있어 기본은 끔.
    public var descendIntoBundles: Bool = false
    /// 아직 받는 중인 파일. 이름을 바꾸면 브라우저가 완료 처리에 실패할 수 있다.
    public var skipExtensions: Set<String> = ScanOptions.inProgressDownloads

    public static let inProgressDownloads: Set<String> = [
        "download", "crdownload", "part", "partial", "tmp", "temp", "!ut", "opdownload", "aria2",
    ]

    public init(form: ItdaForm = .nfc,
                recursive: Bool = true,
                includeHidden: Bool = false,
                descendIntoBundles: Bool = false,
                skipExtensions: Set<String> = ScanOptions.inProgressDownloads) {
        self.form = form
        self.recursive = recursive
        self.includeHidden = includeHidden
        self.descendIntoBundles = descendIntoBundles
        self.skipExtensions = skipExtensions
    }
}

public enum ItdaScanner {
    public static func scan(_ roots: [URL], options: ScanOptions = ScanOptions()) -> [ItdaItem] {
        scan(roots.map { $0.path }, options: options)
    }

    /// 변경이 필요한 항목을 모은다. 깊은 경로가 먼저 오도록 정렬되어 돌아온다.
    public static func scan(_ rootPaths: [String], options: ScanOptions = ScanOptions()) -> [ItdaItem] {
        var found: [Data: ItdaItem] = [:]

        for given in rootPaths {
            // 되돌리기 기록에 상대 경로가 남으면 다른 작업 폴더(예: 앱)에서 되돌릴 때 찾지 못한다.
            // 절대 경로로 바꾸되 바이트는 그대로 둔다(정규화하지 않는다).
            let rootPath = given.hasPrefix("/")
                ? given : FileManager.default.currentDirectoryPath + "/" + given
            guard let st = RawFS.lstat(rootPath), (st.st_mode & S_IFMT) != S_IFLNK else { continue }
            // 들어온 경로는 NFD로 뭉개져 있을 수 있으므로 디스크의 진짜 이름을 되짚는다.
            guard let trueName = RawFS.trueName(of: rootPath) else { continue }
            let parent = RawFS.parent(of: rootPath)
            let isDirectory = (st.st_mode & S_IFMT) == S_IFDIR

            // 루트 자신도 후보다.
            if let item = makeItem(parent: parent, name: trueName,
                                   isDirectory: isDirectory, options: options) {
                found[item.id] = item
            }

            guard isDirectory else { continue }
            walk(RawFS.join(parent, trueName), options: options, into: &found)
        }

        return found.values.sorted {
            $0.depth != $1.depth ? $0.depth > $1.depth : $0.currentPath < $1.currentPath
        }
    }

    private static func walk(_ directory: String,
                             options: ScanOptions,
                             into found: inout [Data: ItdaItem]) {
        for entry in RawFS.entries(of: directory) {
            if !options.includeHidden && entry.name.hasPrefix(".") { continue }

            if let item = makeItem(parent: directory, name: entry.name,
                                   isDirectory: entry.isDirectory, options: options) {
                found[item.id] = item
            }

            guard options.recursive, entry.isDirectory, !entry.isSymlink else { continue }
            if !options.descendIntoBundles && isBundle(entry.name) { continue }
            walk(RawFS.join(directory, entry.name), options: options, into: &found)
        }
    }

    private static func fileExtension(of name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return nil }
        return name[name.index(after: dot)...].lowercased()
    }

    /// `.app`, `.rtfd` 처럼 Finder가 단일 항목으로 취급하는 폴더. 내부를 건드리면 서명이 깨진다.
    private static func isBundle(_ name: String) -> Bool {
        let packaged: Set<String> = ["app", "rtfd", "bundle", "framework", "pkg", "photoslibrary",
                                     "fcpbundle", "logicx", "sparsebundle", "xcodeproj", "playground"]
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return false }
        return packaged.contains(name[name.index(after: dot)...].lowercased())
    }

    private static func makeItem(parent: String, name: String,
                                 isDirectory: Bool, options: ScanOptions) -> ItdaItem? {
        if !isDirectory, let ext = fileExtension(of: name),
           options.skipExtensions.contains(ext) { return nil }
        guard let target = name.itdaTarget(options.form) else { return nil }
        let path = RawFS.join(parent, name)
        return ItdaItem(parentPath: parent,
                        currentName: name,
                        proposedName: target,
                        isDirectory: isDirectory,
                        depth: path.reduce(0) { $1 == "/" ? $0 + 1 : $0 })
    }
}
