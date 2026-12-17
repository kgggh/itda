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
    echo '```'
    echo "xattr -d com.apple.quarantine Itda.app   # 다운로드 후 격리 속성 제거"
    echo '```'
    echo
    echo "또는 \`Itda.app\`을 우클릭 → 열기. 자세한 설치 안내는 README를 참고하세요."
} > "$NOTES_FILE"

gh release create "$TAG" "$ZIP" \
    --repo "$REPO" \
    --title "Itda $VERSION" \
    --notes-file "$NOTES_FILE" \
    $DRAFT_FLAG

echo "▸ 완료: https://github.com/$REPO/releases/tag/$TAG"
