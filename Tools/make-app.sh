#!/bin/bash
# Itda.app 번들을 조립한다. Xcode 없이 Command Line Tools만으로 돌아간다.
#
#   ./Tools/make-app.sh            # 디버그 빌드
#   ./Tools/make-app.sh release    # 릴리스 빌드 + 유니버설 바이너리
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"
CONFIG="${1:-debug}"
APP="$ROOT/build/Itda.app"
VERSION="$(sed -n 's/.*current = "\(.*\)".*/\1/p' Sources/ItdaKit/Version.swift)"

echo "▸ Itda $VERSION ($CONFIG) 빌드"

if [ "$CONFIG" = "release" ]; then
    # `swift build --arch arm64 --arch x86_64`를 한 번에 돌리면 멀티 아키텍처 병합을
    # xcbuild(Xcode 전용)에 맡기는 빌드 시스템으로 전환돼서 Command Line Tools만으로는
    # 실패한다. 그래서 아키텍처마다 따로 빌드하고 lipo로 직접 합친다.
    echo "  (arm64, x86_64 각각 빌드 후 lipo로 병합)"
    swift build -c release --arch arm64
    swift build -c release --arch x86_64

    BIN_DIR="$ROOT/.build/universal-release"
    rm -rf "$BIN_DIR"
    mkdir -p "$BIN_DIR"
    for product in ItdaApp itda; do
        lipo -create \
            "$ROOT/.build/arm64-apple-macosx/release/$product" \
            "$ROOT/.build/x86_64-apple-macosx/release/$product" \
            -output "$BIN_DIR/$product"
    done
else
    swift build
    BIN_DIR="$ROOT/.build/debug"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/ItdaApp" "$APP/Contents/MacOS/Itda"
# CLI를 같이 넣는다. Finder 우클릭(Quick Action)이 이걸 부른다.
# 이름이 `itda`면 안 된다. macOS 파일시스템은 대소문자를 구분하지 않아서 위의 `Itda`를 덮어쓴다.
cp "$BIN_DIR/itda" "$APP/Contents/MacOS/itda-cli"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- 기본 이름은 파일 이름(Itda.app)과 같아야 한다. 그래야 Finder가 아래 .lproj의
         현지화 이름 "잇다"를 보여준다. 파일 이름은 Quick Action·설치 안내가 의존하므로 그대로 둔다. -->
    <key>CFBundleName</key><string>Itda</string>
    <key>CFBundleDisplayName</key><string>Itda</string>
    <key>CFBundleDevelopmentRegion</key><string>ko</string>
    <key>LSHasLocalizedDisplayName</key><true/>
    <key>CFBundleIdentifier</key><string>app.itda.Itda</string>
    <key>CFBundleExecutable</key><string>Itda</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <!-- 메뉴바 전용. Dock에 아이콘을 만들지 않는다. -->
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>잇다</string>
    <!-- 데스크탑·다운로드·문서 폴더 접근 시 사용자에게 보여줄 설명 -->
    <key>NSDesktopFolderUsageDescription</key>
    <string>데스크탑의 파일 이름에서 분리된 한글 자소를 합치려면 접근 권한이 필요합니다.</string>
    <key>NSDownloadsFolderUsageDescription</key>
    <string>다운로드 폴더의 파일 이름에서 분리된 한글 자소를 합치려면 접근 권한이 필요합니다.</string>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>문서 폴더의 파일 이름에서 분리된 한글 자소를 합치려면 접근 권한이 필요합니다.</string>
    <key>NSRemovableVolumesUsageDescription</key>
    <string>외장 드라이브의 파일 이름에서 분리된 한글 자소를 합치려면 접근 권한이 필요합니다.</string>
</dict>
</plist>
PLIST

# Finder·Launchpad·Spotlight는 .lproj가 있어야 CFBundleDisplayName을 보여준다.
for lang in ko en; do
    mkdir -p "$APP/Contents/Resources/$lang.lproj"
    printf '"CFBundleName" = "잇다";\n"CFBundleDisplayName" = "잇다";\n' \
        > "$APP/Contents/Resources/$lang.lproj/InfoPlist.strings"
done

"$ROOT/Tools/make-icon.sh" "$APP/Contents/Resources/AppIcon.icns"

# 서명 없이는 앱이 실행되지 않는 경우가 있어 임시(ad-hoc) 서명을 붙인다.
# 이걸로 Gatekeeper가 통과되지는 않는다. 설치 안내는 README 참고.
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "  (ad-hoc 서명 실패 — 계속 진행)"

echo "▸ 완료: $APP"
echo "  실행:   open '$APP'"
echo "  설치:   cp -R '$APP' /Applications/"
