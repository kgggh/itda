import Foundation

/// 이름 변경 기록. 되돌리기와, 2단계 rename 도중 죽었을 때의 복구에 쓴다.
///
/// 한 세션은 파일 두 개로 남는다.
/// - `<id>.jsonl` — 끝난 변경을 한 줄씩 append. 파일 수에 선형이다.
/// - `<id>.inflight.json` — 지금 2단계 rename 중인 **한 건**. 매번 덮어쓴다.
///   여기 뭔가 남아 있으면 임시 이름인 채로 중단됐다는 뜻이고, 되돌리기가 같이 정리한다.
public final class UndoLog {
    public static let shared = UndoLog()

    public struct Entry: Codable, Sendable {
        public let original: String
        public let temp: String
        public let target: String
    }

    public struct Snapshot: Sendable, Identifiable {
        public let id: String
        public let startedAt: Date
        /// 끝까지 성공한 변경들.
        public let entries: [Entry]
        /// 임시 이름인 채로 중단된 한 건.
        public let inflight: Entry?

        public var count: Int { entries.count + (inflight == nil ? 0 : 1) }
    }

    /// 한 번의 "자소 합치기" 실행 단위.
    public final class Session {
        public let id: String
        let startedAt: Date
        private let log: UndoLog
        private var handle: FileHandle?
        private var pending: Entry?
        private(set) var confirmedCount = 0

        init(log: UndoLog) {
            self.log = log
            self.startedAt = Date()
            self.id = Self.formatter.string(from: startedAt)
        }

        static let formatter: DateFormatter = {
            let f = DateFormatter()
            f.dateFormat = "yyyyMMdd-HHmmss-SSS"
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = .current
            return f
        }()

        /// rename을 시도하기 **전에** 기록한다. 중간에 죽어도 임시 이름을 되짚을 수 있도록.
        func record(original: String, temp: String, target: String) {
            let entry = Entry(original: original, temp: temp, target: target)
            pending = entry
            if let data = try? JSONEncoder().encode(entry) {
                try? data.write(to: log.inflightURL(id), options: .atomic)
            }
        }

        /// 2단계 rename이 끝까지 성공했을 때.
        func confirmLast() {
            guard let entry = pending else { return }
            pending = nil
            append(entry)
            try? FileManager.default.removeItem(at: log.inflightURL(id))
        }

        private func append(_ entry: Entry) {
            guard var line = try? JSONEncoder().encode(entry) else { return }
            line.append(0x0A)   // \n
            if handle == nil {
                let url = log.entriesURL(id)
                FileManager.default.createFile(atPath: url.path, contents: nil)
                handle = try? FileHandle(forWritingTo: url)
                try? handle?.seekToEnd()
            }
            try? handle?.write(contentsOf: line)
            confirmedCount += 1
        }

        func close() {
            try? handle?.close()
            handle = nil
        }
    }

    private let directory: URL

    public init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default
            .homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Itda/undo", isDirectory: true)
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
    }

    fileprivate func entriesURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).jsonl")
    }
    fileprivate func inflightURL(_ id: String) -> URL {
        directory.appendingPathComponent("\(id).inflight.json")
    }

    public func beginSession() -> Session { Session(log: self) }

    public func endSession(_ session: Session) { session.close() }

    public func discard(_ session: Session) {
        session.close()
        try? FileManager.default.removeItem(at: entriesURL(session.id))
        try? FileManager.default.removeItem(at: inflightURL(session.id))
    }

    // MARK: - 조회

    public func session(id: String) -> Snapshot? {
        let entriesFile = entriesURL(id)
        let inflightFile = inflightURL(id)
        let hasEntries = FileManager.default.fileExists(atPath: entriesFile.path)
        let inflight = (try? Data(contentsOf: inflightFile))
            .flatMap { try? JSONDecoder().decode(Entry.self, from: $0) }
        guard hasEntries || inflight != nil else { return nil }

        var entries: [Entry] = []
        if let data = try? Data(contentsOf: entriesFile) {
            let decoder = JSONDecoder()
            for line in data.split(separator: 0x0A) where !line.isEmpty {
                if let entry = try? decoder.decode(Entry.self, from: Data(line)) {
                    entries.append(entry)
                }
            }
        }
        return Snapshot(id: id,
                        startedAt: Session.formatter.date(from: id) ?? .distantPast,
                        entries: entries,
                        inflight: inflight)
    }

    /// 최신 세션부터.
    public func sessions(limit: Int = 20) -> [Snapshot] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                                 includingPropertiesForKeys: nil)) ?? []
        let ids = Set(files.compactMap { file -> String? in
            let name = file.lastPathComponent
            if name.hasSuffix(".jsonl") { return String(name.dropLast(6)) }
            if name.hasSuffix(".inflight.json") { return String(name.dropLast(14)) }
            return nil
        })
        return ids.sorted(by: >).prefix(limit).compactMap { session(id: $0) }
    }

    // MARK: - 되돌리기

    /// 한 세션을 되돌린다. 적용할 때와 반대 순서(얕은 경로 먼저)로 풀어야 경로가 유효하다.
    @discardableResult
    public func undo(sessionID: String) -> ItdaReport {
        guard let snapshot = session(id: sessionID) else {
            return ItdaReport(results: [], undoSessionID: nil)
        }

        // 중단된 건부터 치운다. 임시 이름으로 남아 있으니 가장 깊은 쪽일 가능성이 높다.
        var plan: [(current: String, back: String)] = []
        if let inflight = snapshot.inflight {
            let current = RawFS.exists(inflight.temp) ? inflight.temp : inflight.target
            plan.append((current, inflight.original))
        }
        plan += snapshot.entries.reversed().map { ($0.target, $0.original) }

        // 그 사이 옮겨지거나 지워진 파일은 되돌릴 대상이 아니다. 실패로 치면 기록이 지워지지 않아
        // 누를 때마다 같은 실패가 반복되므로 조용히 건너뛴다.
        plan = plan.filter { RawFS.exists($0.current) }

        var results: [ItdaResult] = []
        for step in plan {
            results.append(ItdaResult(path: step.current, outcome: restore(step.current, to: step.back)))
        }

        if results.allSatisfy({ $0.outcome.didChange }) {
            try? FileManager.default.removeItem(at: entriesURL(sessionID))
            try? FileManager.default.removeItem(at: inflightURL(sessionID))
        }
        return ItdaReport(results: results, undoSessionID: nil)
    }

    private func restore(_ current: String, to back: String) -> ItdaOutcome {
        guard RawFS.exists(current) else { return .failed(reason: "파일을 찾을 수 없음") }

        // 되돌리기도 2단계. 정규화 비구분 볼륨에서 안전하다.
        let temp = RawFS.join(RawFS.parent(of: back), ".itda-undo-\(UUID().uuidString)")
        if let error = RawFS.rename(current, temp) { return .failed(reason: error) }
        if let error = RawFS.rename(temp, back) {
            _ = RawFS.rename(temp, current)
            return .failed(reason: error)
        }
        return .renamed(from: RawFS.lastComponent(of: current), to: RawFS.lastComponent(of: back))
    }

    public func pruneSessions(olderThan days: Int = 30) {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        for snapshot in sessions(limit: .max) where snapshot.startedAt < cutoff {
            try? FileManager.default.removeItem(at: entriesURL(snapshot.id))
            try? FileManager.default.removeItem(at: inflightURL(snapshot.id))
        }
    }
}
