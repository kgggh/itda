import Testing
import Foundation
@testable import ItdaKit

/// 바이트 단위로 비교되는 파일 이름.
///
/// 그냥 `Set<String>`을 쓰면 Swift가 NFD/NFC를 같다고 봐서 테스트가 통과해버린다.
/// 실패 메시지에 어느 형태인지 같이 찍는다.
struct ExactName: Hashable, CustomStringConvertible {
    let raw: String
    init(_ raw: String) { self.raw = raw }

    static func == (a: ExactName, b: ExactName) -> Bool { a.raw.isExactly(b.raw) }
    func hash(into hasher: inout Hasher) { hasher.combine(raw.exactBytes) }

    var description: String {
        let isNFC = raw.isExactly(raw.precomposedStringWithCanonicalMapping)
        return "\(raw) [\(isNFC ? "NFC" : "NFD")]"
    }
}

/// 임시 디렉토리 하나를 쓰고 끝나면 지우는 테스트용 샌드박스.
/// swift-testing은 `@Test` 마다 스위트 인스턴스를 새로 만들므로 init/deinit이 setUp/tearDown 역할을 한다.
final class Sandbox {
    let root: URL
    let log: UndoLog

    init() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("itda-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        log = UndoLog(directory: root.appendingPathComponent("_undo"))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func nfd(_ s: String) -> String { s.decomposedStringWithCanonicalMapping }
    func nfc(_ s: String) -> String { s.precomposedStringWithCanonicalMapping }

    /// 이름을 일부러 NFD(자소 분리)로 저장한다. 소스 리터럴은 NFC라 그냥 쓰면 바꿀 게 없다.
    @discardableResult
    func touch(_ name: String, in dir: URL? = nil) throws -> URL {
        let url = (dir ?? root).appendingPathComponent(nfd(name))
        try Data("x".utf8).write(to: url)
        return url
    }

    @discardableResult
    func mkdir(_ name: String, in dir: URL? = nil) throws -> URL {
        let url = (dir ?? root).appendingPathComponent(nfd(name))
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 디스크에 저장된 실제 이름들. 되돌리기 검증은 바이트 단위로 봐야 의미가 있다.
    func names(in dir: URL? = nil) throws -> Set<ExactName> {
        // FileManager도 이름을 정규화할 수 있으므로 readdir을 직접 쓴다.
        Set(RawFS.entries(of: (dir ?? root).path)
            .map(\.name)
            .filter { $0 != "_undo" }
            .map(ExactName.init))
    }

    func joined(_ name: String) -> Set<ExactName> { [ExactName(nfc(name))] }
    func split(_ name: String) -> Set<ExactName> { [ExactName(nfd(name))] }

    func scan(_ options: ScanOptions = ScanOptions()) -> [ItdaItem] {
        ItdaScanner.scan([root], options: options)
    }

    @discardableResult
    func run(_ options: ScanOptions = ScanOptions()) -> ItdaReport {
        ItdaRenamer.apply(scan(options), log: log)
    }
}

// MARK: - 정규화 기본

@Suite("정규화 형태")
struct FormTests {
    @Test("NFC는 자소를 합치고 NFD는 분리한다")
    func conversion() {
        let decomposed = "한글".decomposedStringWithCanonicalMapping
        #expect(ItdaForm.nfc.apply(to: decomposed) == "한글")
        #expect(decomposed.unicodeScalars.count == 6)
        #expect("한글".unicodeScalars.count == 2)
    }

    @Test("이미 정규화된 이름은 변경 대상이 아니다")
    func noWorkWhenAlreadyNormalized() {
        #expect("한글".itdaTarget(.nfc) == nil)
        #expect("photo.jpg".itdaTarget(.nfc) == nil)
        #expect("한글".decomposedStringWithCanonicalMapping.itdaTarget(.nfc) != nil)
    }
}

// MARK: - 스캐너

@Suite("스캐너")
struct ScannerTests {
    @Test("분리된 이름만 골라낸다")
    func findsOnlyDecomposed() throws {
        let box = try Sandbox()
        try box.touch("한글파일.txt")
        try box.touch("photo.jpg")

        let names = Set(box.scan().map { ExactName($0.proposedName) })
        #expect(names == box.joined("한글파일.txt"))
    }

    @Test("깊은 경로가 먼저 온다")
    func deepestFirst() throws {
        let box = try Sandbox()
        let outer = try box.mkdir("바깥폴더")
        let inner = try box.mkdir("안쪽폴더", in: outer)
        try box.touch("깊은파일.txt", in: inner)

        let depths = box.scan().map(\.depth)
        #expect(depths == depths.sorted(by: >))
        #expect(depths.count == 3)
    }

    @Test("숨김 파일은 기본적으로 건너뛴다")
    func hiddenSkippedByDefault() throws {
        let box = try Sandbox()
        try box.touch(".숨김파일")

        #expect(box.scan().isEmpty)
        #expect(box.scan(ScanOptions(includeHidden: true)).count == 1)
    }

    @Test("--no-recursive는 바로 아래까지만 본다")
    func nonRecursive() throws {
        let box = try Sandbox()
        let dir = try box.mkdir("폴더")
        try box.touch("안쪽.txt", in: dir)

        let shallow = box.scan(ScanOptions(recursive: false))
        #expect(shallow.map { ExactName($0.currentName) } == [ExactName(box.nfd("폴더"))])
        #expect(box.scan().count == 2)
    }
}

// MARK: - 이름 변경

@Suite("이름 변경")
struct RenameTests {
    @Test("변경 후 디스크에 NFC로 저장된다")
    func producesNFCOnDisk() throws {
        let box = try Sandbox()
        try box.touch("한글파일.txt")

        let report = box.run()
        #expect(report.renamedCount == 1)
        #expect(try box.names() == box.joined("한글파일.txt"))
    }

    @Test("중첩 폴더를 바꿔도 내용에 계속 접근된다")
    func nestedTreeStaysReachable() throws {
        let box = try Sandbox()
        let outer = try box.mkdir("바깥폴더")
        let inner = try box.mkdir("안쪽폴더", in: outer)
        try box.touch("내용.txt", in: inner)

        box.run()

        let rebuilt = box.root
            .appendingPathComponent("바깥폴더")
            .appendingPathComponent("안쪽폴더")
            .appendingPathComponent("내용.txt")
        #expect(try String(contentsOf: rebuilt, encoding: .utf8) == "x")
        #expect(box.scan().isEmpty)
    }

    @Test("미리보기는 디스크를 건드리지 않는다")
    func previewIsReadOnly() throws {
        let box = try Sandbox()
        try box.touch("한글파일.txt")
        let before = try box.names()

        let results = ItdaRenamer.preview(box.scan())
        #expect(results.count == 1)
        #expect(results[0].outcome.didChange)
        #expect(try box.names() == before)
    }

    @Test("두 번 돌려도 같은 결과 (멱등)")
    func idempotent() throws {
        let box = try Sandbox()
        try box.touch("한글파일.txt")

        box.run()
        let second = box.run()
        #expect(second.renamedCount == 0)
        #expect(second.undoSessionID == nil)
    }

    @Test("공백·확장자·혼합 문자를 보존한다", arguments: [
        "한글 파일 이름.txt",
        "2024년_보고서_final(수정).pdf",
        "사진 2024-01-01 at 12.34.56.png",
        "제목 없는 폴더",
    ])
    func preservesSurroundingText(_ name: String) throws {
        let box = try Sandbox()
        try box.touch(name)
        box.run()
        #expect(try box.names() == box.joined(name))
    }
}

// MARK: - 되돌리기

@Suite("되돌리기")
struct UndoTests {
    @Test("원래 바이트까지 복원한다")
    func restoresOriginalBytes() throws {
        let box = try Sandbox()
        try box.touch("한글파일.txt")
        let original = try box.names()

        let session = try #require(box.run().undoSessionID)
        #expect(try box.names() != original)

        let undone = box.log.undo(sessionID: session)
        #expect(undone.failureCount == 0)
        #expect(try box.names() == original)
    }

    @Test("중첩 폴더는 얕은 쪽부터 풀어야 성공한다")
    func nestedUndo() throws {
        let box = try Sandbox()
        let outer = try box.mkdir("바깥폴더")
        let inner = try box.mkdir("안쪽폴더", in: outer)
        try box.touch("내용.txt", in: inner)
        let originalTop = try box.names()

        let session = try #require(box.run().undoSessionID)
        let undone = box.log.undo(sessionID: session)

        #expect(undone.failureCount == 0)
        #expect(try box.names() == originalTop)

        let restored = box.root
            .appendingPathComponent(box.nfd("바깥폴더"))
            .appendingPathComponent(box.nfd("안쪽폴더"))
        #expect(try box.names(in: restored) == box.split("내용.txt"))
    }

    @Test("성공한 되돌리기는 기록을 지운다")
    func sessionConsumed() throws {
        let box = try Sandbox()
        try box.touch("한글파일.txt")

        let session = try #require(box.run().undoSessionID)
        #expect(box.log.session(id: session) != nil)
        box.log.undo(sessionID: session)
        #expect(box.log.session(id: session) == nil)
    }

    @Test("그 사이 지워진 파일은 실패로 치지 않고 기록을 지운다")
    func missingFilesAreSkipped() throws {
        let box = try Sandbox()
        try box.touch("남는파일.txt")
        try box.touch("지울파일.txt")

        let session = try #require(box.run().undoSessionID)
        try FileManager.default.removeItem(at: box.root.appendingPathComponent(box.nfc("지울파일.txt")))

        let undone = box.log.undo(sessionID: session)
        #expect(undone.failureCount == 0)
        #expect(undone.renamedCount == 1)
        #expect(box.log.session(id: session) == nil)
    }

    @Test("상대 경로로 실행해도 기록은 절대 경로로 남는다")
    func relativePathsAreRecordedAbsolute() throws {
        let box = try Sandbox()
        try box.touch("상대경로.txt")
        let previous = FileManager.default.currentDirectoryPath
        FileManager.default.changeCurrentDirectoryPath(box.root.path)
        defer { FileManager.default.changeCurrentDirectoryPath(previous) }

        let items = ItdaScanner.scan(["./" + box.nfd("상대경로.txt")])
        let report = ItdaRenamer.apply(items, log: box.log)
        let session = try #require(report.undoSessionID)
        let entries = try #require(box.log.session(id: session)).entries
        #expect(entries.allSatisfy { $0.original.hasPrefix("/") })
    }

    @Test("기록 목록은 최신순이다")
    func listingIsNewestFirst() throws {
        let box = try Sandbox()
        try box.touch("첫번째.txt")
        let first = try #require(box.run().undoSessionID)
        try box.touch("두번째.txt")
        let second = try #require(box.run().undoSessionID)

        #expect(Array(box.log.sessions().map(\.id).prefix(2)) == [second, first])
    }
}
