import Foundation

public enum ItdaVersion {
    /// 릴리스할 때 이 값과 GitHub 태그(`v1.0.0`)를 맞춘다.
    public static let current = "1.0.0"

    /// 업데이트 확인에 쓸 GitHub 저장소. `Tools/release.sh`가 같은 값을 쓴다.
    public static var repository = "kgggh/itda"
}
