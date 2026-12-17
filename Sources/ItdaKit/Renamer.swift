import Foundation

public struct FileID: Equatable, Sendable {
    public let device: dev_t
    public let inode: ino_t
}

public enum ItdaOutcome: Sendable, Equatable {
    case renamed(from: String, to: String)
    /// 같은 이름의 *다른* 파일이 이미 있어서 건너뜀. (exFAT/SMB 등 정규화 구분 볼륨에서 발생)
    case collision(name: String)
    case failed(reason: String)

    public var didChange: Bool {
        if case .renamed = self { return true }
        return false
    }
}

public struct ItdaResult: Sendable, Identifiable {
    public let path: String
    public let outcome: ItdaOutcome

    public var id: Data { path.exactBytes }
    public var name: String { RawFS.lastComponent(of: path) }
    public var directory: String { RawFS.parent(of: path) }
}

public struct ItdaReport: Sendable {
    public let results: [ItdaResult]
    /// 되돌리기에 쓸 세션 ID. 바뀐 게 없으면 nil.
    public let undoSessionID: String?

    public var renamedCount: Int { results.filter { $0.outcome.didChange }.count }
    public var collisionCount: Int {
        results.filter { if case .collision = $0.outcome { return true } else { return false } }.count
    }
    public var failureCount: Int {
        results.filter { if case .failed = $0.outcome { return true } else { return false } }.count
    }
    public var hasProblems: Bool { collisionCount > 0 || failureCount > 0 }
}

public enum ItdaRenamer {
    /// 변경 없이 미리보기만. 파일시스템을 건드리지 않는다.
    public static func preview(_ items: [ItdaItem]) -> [ItdaResult] {
        items.map { item in
            if let blocker = collisionBlocker(for: item) {
                return ItdaResult(path: item.currentPath, outcome: .collision(name: blocker))
            }
            return ItdaResult(path: item.currentPath,
                              outcome: .renamed(from: item.currentName, to: item.proposedName))
        }
    }

    /// 실제로 이름을 바꾼다. `items`는 깊은 경로가 먼저 오도록 정렬되어 있어야 한다.
    @discardableResult
    public static func apply(_ items: [ItdaItem], log: UndoLog? = UndoLog.shared) -> ItdaReport {
        guard !items.isEmpty else { return ItdaReport(results: [], undoSessionID: nil) }

        let session = log?.beginSession()
        var results: [ItdaResult] = []
        results.reserveCapacity(items.count)

        for item in items {
            results.append(ItdaResult(path: item.currentPath, outcome: rename(item, session: session)))
        }

        let changed = results.contains { $0.outcome.didChange }
        if let session {
            if changed { log?.endSession(session) } else { log?.discard(session) }
        }
        return ItdaReport(results: results, undoSessionID: changed ? session?.id : nil)
    }

    // MARK: - 내부

    /// 목표 이름 자리에 *다른* 파일이 이미 있으면 그 이름을 돌려준다.
    private static func collisionBlocker(for item: ItdaItem) -> String? {
        guard let target = RawFS.lstat(item.proposedPath) else { return nil }  // 비어 있음 → 충돌 아님
        guard let current = RawFS.lstat(item.currentPath) else { return nil }
        // APFS는 정규화 비구분이라 목표 경로가 '자기 자신'으로 해석된다. inode가 같으면 충돌이 아니다.
        return target.fileID == current.fileID ? nil : item.proposedName
    }

    private static func rename(_ item: ItdaItem, session: UndoLog.Session?) -> ItdaOutcome {
        if let blocker = collisionBlocker(for: item) {
            return .collision(name: blocker)
        }

        let from = item.currentPath
        let target = item.proposedPath
        // 2단계로 거친다. 정규화 비구분 볼륨에서 한 번에 바꾸는 건 '같은 이름으로 바꾸기'가 되어
        // 조용히 무시될 수 있다. rename 두 번은 비용이 거의 없다.
        let temp = RawFS.join(item.parentPath, ".itda-tmp-\(UUID().uuidString)")

        // 중간에 죽어도 복구할 수 있도록 rename 전에 기록한다.
        session?.record(original: from, temp: temp, target: target)

        if let error = RawFS.rename(from, temp) {
            return .failed(reason: error)
        }
        if let error = RawFS.rename(temp, target) {
            // 원위치로 되돌린다. 그것마저 실패하면 임시 이름이 남으므로 알려준다.
            if RawFS.rename(temp, from) != nil {
                return .failed(reason: "\(error) — 임시 이름으로 남았습니다: \(RawFS.lastComponent(of: temp))")
            }
            return .failed(reason: error)
        }

        session?.confirmLast()
        return .renamed(from: item.currentName, to: item.proposedName)
    }
}
