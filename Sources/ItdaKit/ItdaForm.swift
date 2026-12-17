import Foundation

/// 유니코드 정규화 형태. 한글 파일명 "자소 분리"는 NFD 저장이 원인이다.
public enum ItdaForm: String, Sendable, CaseIterable {
    /// 자소 합치기. `한` 처럼 완성형 코드포인트로 결합. (U+D55C)
    case nfc
    /// 자소 분리. `ㅎ + ㅏ + ㄴ` 처럼 자모로 분해. (U+1112 U+1161 U+11AB)
    case nfd

    public func apply(to s: String) -> String {
        switch self {
        case .nfc: return s.precomposedStringWithCanonicalMapping
        case .nfd: return s.decomposedStringWithCanonicalMapping
        }
    }

    public var koreanLabel: String {
        switch self {
        case .nfc: return "자소 합치기"
        case .nfd: return "자소 분리"
        }
    }
}

extension String {
    /// 바이트 단위 표현.
    ///
    /// Swift의 `String ==`는 유니코드 정규화를 무시한다. NFD `한글`과 NFC `한글`은
    /// `==`로 같다고 나오므로, "이름이 실제로 바뀌는가"를 판정할 때는 반드시 이쪽을 써야 한다.
    /// `Set<String>`·`Dictionary<String, _>`의 키도 같은 이유로 둘을 한 칸에 합쳐버린다.
    public var exactBytes: Data { Data(utf8) }

    public func isExactly(_ other: String) -> Bool { exactBytes == other.exactBytes }

    /// 이 이름이 주어진 형태로 바뀌어야 하는지. 바뀔 게 없으면 nil.
    func itdaTarget(_ form: ItdaForm) -> String? {
        let converted = form.apply(to: self)
        return converted.isExactly(self) ? nil : converted
    }

    /// 사람이 읽을 수 있는 코드포인트 덤프. 디버깅/미리보기용.
    public var itdaCodepoints: String {
        unicodeScalars.map { String(format: "U+%04X", $0.value) }.joined(separator: " ")
    }
}
