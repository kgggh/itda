#!/bin/bash
# ItdaKit/Version.swift의 버전으로 유니버설 .app을 빌드해 zip으로 묶고,
# GitHub Release를 만들어 올린다. 앱의 "업데이트 확인"이 보는 게 바로 이 Release다.
#
#   ./Tools/release.sh            # v0.1.0 같은 태그로 릴리스 생성
#   ./Tools/release.sh --draft    # 초안으로만 (공개 전 확인용)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
VERSION="$(sed -n 's/.*current = "\(.*\)".*/\1/p' Sources/ItdaKit/Version.swift)"
REPO="$(sed -n 's/.*repository = "\(.*\)".*/\1/p' Sources/ItdaKit/Version.swift)"
TAG="v$VERSION"
DRAFT_FLAG=""
[ "${1:-}" = "--draft" ] && DRAFT_FLAG="--draft"

if ! command -v gh >/dev/null; then
    echo "gh(GitHub CLI)가 필요합니다: brew install gh" >&2
    exit 1
fi

if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    echo "오류: $REPO에 $TAG 릴리스가 이미 있습니다. Version.swift의 버전을 올리세요." >&2
    exit 1
fi

echo "▸ $REPO $TAG 릴리스 준비"

"$ROOT/Tools/make-app.sh" release

ZIP="$ROOT/build/Itda-$VERSION.zip"
rm -f "$ZIP"
# ditto가 cp보다 안전하다 — 심볼릭 링크·리소스 포크·확장 속성을 그대로 보존한다.
ditto -c -k --sequesterRsrc --keepParent "$ROOT/build/Itda.app" "$ZIP"

NOTES_FILE="$(mktemp)"
trap 'rm -f "$NOTES_FILE"' EXIT
{
    echo "## 설치"
    echo
    echo "서명되지 않은 앱이라 처음 열 때 macOS가 한 번 막습니다. macOS 15 Sequoia"
    echo "이상이면 더블클릭 → 경고 닫기 → **시스템 설정 → 개인정보 보호 및 보안**에서"
    echo "**그래도 열기**를 눌러야 합니다 (우클릭 → 열기나 \`xattr -d\`만으로는 부족합니다)."
    echo "자세한 단계는 README의 \"처음 실행할 때\" 절을 참고하세요."
} > "$NOTES_FILE"

gh release create "$TAG" "$ZIP" \
    --repo "$REPO" \
    --title "Itda $VERSION" \
    --notes-file "$NOTES_FILE" \
    $DRAFT_FLAG

echo "▸ 완료: https://github.com/$REPO/releases/tag/$TAG"
