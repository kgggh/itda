# 잇다 (Itda)

macOS에서 한글 파일명이 자소 분리(NFD)로 깨지는 걸 자소 합치기(NFC)로 고쳐주는 도구.
외장 드라이브·USB·오래된 백업 등에서 옮겨온 파일이 Finder에 `ㅎㅏㄴㄱㅡㄹ.txt`처럼 보일 때 씁니다.

메뉴바 앱, 데스크탑 드롭 패널(위젯 모양), Finder 우클릭(빠른 동작), 폴더 자동 감시, CLI까지
하나의 엔진(`ItdaKit`)을 공유하는 진입점 여러 개로 구성되어 있습니다.

## 요구 사항

- **macOS 14 Sonoma 이상** — `onChange(of:)` 신버전 API, 심볼 애니메이션(`symbolEffect`)
  등 Sonoma에서 새로 생긴 SwiftUI API를 써서, 이보다 낮은 macOS에서는 빌드도 실행도
  되지 않습니다. 더 낮은 버전까지 지원하려면 해당 API들을 대체해야 합니다
- **Apple Silicon, Intel 모두 지원** — `./Tools/make-app.sh release`가 유니버설
  바이너리(arm64 + x86_64)로 빌드합니다. Rosetta 설치 여부와 무관하게 둘 다 네이티브로 동작
- macOS 전용입니다. Windows·Linux 버전은 없고, 애초에 이 문제(파일명 자소 분리)가
  macOS/APFS 쪽 현상이라 다른 OS에서는 필요하지도 않습니다

## 왜 필요한가

APFS는 한글 파일명을 NFD(자소 분리: `ㅎ+ㅏ+ㄴ+ㄱ+...`)로도 NFC(자소 합치기: 완성형 음절
하나)로도 저장할 수 있고, 둘을 같은 이름으로 취급합니다. 문제는 **macOS의 `URL`이 어떤
경로를 넣어도 항상 NFD로 되돌린다는 것** — 그래서 보통의 "이름 바꾸기" 코드는 아무것도
바꾸지 못한 채 성공한 것처럼 보입니다. Windows나 리눅스, 웹 업로드로 넘어가면 그제서야
자소가 분리된 채로 깨져 보입니다.

잇다는 `URL`을 거치지 않고 `readdir(3)` / `rename(2)`를 직접 호출해서 이 문제를 피합니다.

## 설치

### 다운로드해서 바로 쓰기 (추천 — 코드 몰라도 됨)

1. **[최신 릴리스 다운로드](https://github.com/kgggh/itda/releases/latest)** 페이지에서
   `Itda-x.x.x.zip`을 받습니다 (Assets 펼치면 보입니다)
2. 받은 zip은 보통 더블클릭 없이도 자동으로 풀립니다 (`Itda.app`이 나타남).
   안 풀리면 더블클릭
3. `Itda.app`을 **Applications 폴더(응용 프로그램)로 드래그**
4. 아래 "처음 실행할 때" 안내대로 한 번만 허용하면 끝

터미널을 쓸 수 있다면 한 번에 (파일명에 버전이 들어가 있어서, 최신 릴리스 URL을
API로 찾아 받습니다 — 그래서 버전이 올라가도 이 명령 그대로 써도 됩니다):
```bash
curl -L "$(curl -s https://api.github.com/repos/kgggh/itda/releases/latest | grep browser_download_url | cut -d '"' -f4)" -o Itda.zip
ditto -x -k Itda.zip /Applications
```

### 빌드하기 (개발자용 — Xcode 없이, Command Line Tools만으로)

```bash
git clone https://github.com/kgggh/itda.git
cd itda
./Tools/make-app.sh release      # build/Itda.app 생성
cp -R build/Itda.app /Applications/
```

### 처음 실행할 때 — "확인되지 않은 개발자" 경고

이 앱은 Apple 개발자 서명(유료 인증서)이 없는 임시(ad-hoc) 서명 상태로 배포됩니다.
App Store가 아니라 직접 받은 `.app`이라 macOS Gatekeeper가 한 번 막습니다.

**macOS 15 Sequoia 이상 — 시스템 설정에서 풀기 (직접 재현해서 확인한 방법)**

Sequoia부터는 Apple이 더 엄격해져서, 우클릭 → 열기나 격리 속성 제거만으로는 더 이상
충분하지 않습니다 (`xattr -d com.apple.quarantine`로 지워도 `spctl --assess`가 계속
`rejected`를 돌려주는 걸 직접 확인했습니다). 아래 순서를 거쳐야 합니다.

1. 평소처럼 `/Applications`의 Itda.app을 더블클릭 → `"Itda"을(를) 열지 않음` 경고가
   뜨면 **완료** 눌러서 닫기 (이 시도 자체가 다음 단계에서 버튼이 나타나게 만드는
   트리거입니다)
2. **시스템 설정 → 개인정보 보호 및 보안**으로 이동
3. 아래로 스크롤하면 "보안" 항목에 "'Itda'이(가) 확인되지 않은 개발자의 앱이라
   차단되었습니다" 문구와 함께 **그래도 열기** 버튼이 보입니다 — 클릭
4. 암호나 Touch ID를 요구하는 확인 대화상자가 한 번 더 뜨면 통과
5. 이후로는 평소처럼 더블클릭으로 바로 실행됩니다

**macOS 14 Sonoma 이하**에서는 `/Applications`의 Itda.app을 **우클릭 → 열기** →
경고 대화상자에서 **열기** 선택, 혹은 터미널에서 아래 명령만으로도 충분했을 가능성이
높습니다 (해당 버전에서 직접 확인하지는 않았습니다).

```bash
xattr -d com.apple.quarantine /Applications/Itda.app
```

### 권한

처음 데스크탑·다운로드·문서 폴더나 외장 드라이브의 파일을 다룰 때 macOS가 접근 권한을
물어봅니다. 허용해야 이름을 바꿀 수 있습니다. 나중에 바꾸려면:

**시스템 설정 → 개인정보 보호 및 보안 → 파일 및 폴더 → Itda**

## 쓰는 법

네 가지 진입점 모두 같은 엔진을 쓰고, 모두 되돌리기가 됩니다.

- **메뉴바**: 아이콘을 클릭해 메뉴를 열거나, 파일을 아이콘 위로 바로 끌어다 놓기
- **드롭 패널**: 설정에서 켜면 데스크탑에 작은 위젯 모양 패널이 뜹니다. 파일/폴더를
  끌어다 놓으면 바로 변환. (진짜 WidgetKit 위젯은 파일을 받을 수 없어서, 그 자리를
  대신하는 떠 있는 패널입니다)
- **Finder 우클릭**: 설정에서 "Finder 우클릭 메뉴 설치"를 누르면 파일/폴더
  우클릭 → 빠른 동작 → **자소 합치기**가 생깁니다
- **폴더 자동 감시**: 설정에서 다운로드 폴더 등을 등록하면, 새 파일이 생길 때마다
  조용해지고 2.5초 뒤 자동으로 합칩니다. 받는 중인 파일(`.crdownload` 등)은 건드리지 않음
- **CLI**: `itda --check ~/Downloads`로 미리보고 `itda ~/Downloads`로 적용

```
itda [옵션] <경로...>

  -n, --check        미리보기만. 파일을 건드리지 않음
      --nfd          자소 분리 방향 (기본은 합치기)
      --no-recursive 하위 폴더로 내려가지 않음
      --undo [ID]    되돌리기. ID 생략 시 가장 최근 실행
      --list         되돌릴 수 있는 실행 목록
```

모든 변경은 `~/Library/Application Support/Itda/undo`에 세션 단위로 기록되고,
메뉴바 메뉴나 `itda --undo`로 되돌릴 수 있습니다.

## 업데이트

메뉴바 → 설정 → 정보 탭에서 "지금 확인"을 누르면 GitHub Releases의 최신 태그와 비교합니다.
새 버전이 있으면 릴리스 페이지를 열어줄 뿐, 자동으로 바꿔치기하지는 않습니다 — 서명 없는
앱은 새로 받는 순간 격리 속성이 다시 붙어서, 자동 교체가 되더라도 위의 설치 안내를 한 번
더 거쳐야 하기 때문입니다. "새 버전 자동 확인"을 끄면 하루 한 번의 자동 확인도 멈춥니다.

## 개발

```bash
swift build          # 라이브러리 + CLI + 앱
swift test           # ItdaKit 단위 테스트
./Tools/make-app.sh   # Itda.app 조립 (디버그)
./Tools/make-app.sh release   # 유니버설 바이너리로 릴리스 빌드
```

구성:
- `Sources/ItdaKit` — 엔진. 스캔·이름 변경·되돌리기. `URL`을 쓰지 않고 raw 경로로 동작
- `Sources/itda` — CLI
- `Sources/ItdaApp` — 메뉴바 앱, 드롭 패널, 폴더 감시, Finder 연동, 업데이트 확인
- `Tools/make-app.sh` — Xcode 없이 `.app` 번들 조립 (아이콘 렌더링 포함)

## 라이선스

[MIT](LICENSE)
