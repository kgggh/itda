import Foundation

/// 정규화를 거치지 않는 파일시스템 접근.
///
/// `URL`과 `FileManager`는 macOS에서 경로를 NFD로 재분해한다. `URL(fileURLWithPath:)`로
/// NFC 이름을 넣어도 `.path`는 분해된 형태로 돌아오므로, NFC 이름을 **만들어내는** 코드가
/// URL을 거치면 아무것도 바뀌지 않는다. 그래서 여기서는 경로를 raw UTF-8 `String`으로만 다룬다.
public enum RawFS {
    public struct Entry {
        public let name: String
        public let isDirectory: Bool
        public let isSymlink: Bool
    }

    /// `readdir(3)` 그대로. 이름의 바이트를 보존한다.
    public static func entries(of directory: String) -> [Entry] {
        guard let handle = directory.withCString({ opendir($0) }) else { return [] }
        defer { closedir(handle) }

        var result: [Entry] = []
        while let dirent = readdir(handle) {
            let name = withUnsafeBytes(of: dirent.pointee.d_name) { buffer -> String? in
                let bytes = buffer.prefix(Int(dirent.pointee.d_namlen))
                let decoded = String(decoding: bytes, as: UTF8.self)
                // 디코딩이 바이트를 바꿔버리면(비 UTF-8 이름) 건드리지 않는 게 안전하다.
                return decoded.exactBytes.count == bytes.count ? decoded : nil
            }
            guard let name, name != ".", name != ".." else { continue }

            var isDirectory = dirent.pointee.d_type == UInt8(DT_DIR)
            var isSymlink = dirent.pointee.d_type == UInt8(DT_LNK)
            if dirent.pointee.d_type == UInt8(DT_UNKNOWN) {
                // 일부 네트워크 볼륨은 d_type을 안 채운다.
                if let st = lstat(join(directory, name)) {
                    isDirectory = (st.st_mode & S_IFMT) == S_IFDIR
                    isSymlink = (st.st_mode & S_IFMT) == S_IFLNK
                }
            }
            result.append(Entry(name: name, isDirectory: isDirectory, isSymlink: isSymlink))
        }
        return result
    }

    public static func lstat(_ path: String) -> stat? {
        var st = stat()
        let ok = path.withCString { Foundation.lstat($0, &st) }
        return ok == 0 ? st : nil
    }

    public static func exists(_ path: String) -> Bool { lstat(path) != nil }

    /// 성공하면 nil, 실패하면 에러 메시지.
    public static func rename(_ from: String, _ to: String) -> String? {
        let ok = from.withCString { src in to.withCString { dst in Foundation.rename(src, dst) } }
        guard ok != 0 else { return nil }
        return String(cString: strerror(errno))
    }

    public static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }

    public static func parent(of path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return "." }
        return slash == trimmed.startIndex ? "/" : String(trimmed[trimmed.startIndex..<slash])
    }

    public static func lastComponent(of path: String) -> String {
        let trimmed = path.hasSuffix("/") && path.count > 1 ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return trimmed }
        return String(trimmed[trimmed.index(after: slash)...])
    }

    /// 디스크에 저장된 **진짜** 이름.
    ///
    /// 드래그&드롭이나 CLI 인자로 들어온 경로는 이미 NFD로 뭉개져 있을 수 있다. APFS는 정규화
    /// 비구분이라 그 경로로도 파일은 열리지만, 그 이름을 그대로 믿고 "바꿀 게 있나" 판정하면
    /// 이미 NFC인 파일을 바꿔야 한다고 착각한다. 부모 디렉토리를 읽어 inode로 되짚어 확인한다.
    public static func trueName(of path: String) -> String? {
        guard let target = lstat(path) else { return nil }
        let candidates = entries(of: parent(of: path))
        let wanted = lastComponent(of: path)

        // 바이트가 그대로 일치하면 그게 답이다.
        if candidates.contains(where: { $0.name.isExactly(wanted) }) { return wanted }

        // 아니면 정규화해서 같아 보이는 것들 중 inode가 맞는 것.
        for entry in candidates where entry.name == wanted {
            if let st = lstat(join(parent(of: path), entry.name)),
               st.st_ino == target.st_ino, st.st_dev == target.st_dev {
                return entry.name
            }
        }
        return wanted
    }
}

extension stat {
    var fileID: FileID { FileID(device: st_dev, inode: st_ino) }
}
