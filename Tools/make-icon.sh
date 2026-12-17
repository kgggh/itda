#!/bin/bash
# 앱 아이콘(.icns)을 그린다. 디자인 툴 없이 CoreGraphics로 직접 렌더링한다.
#   ./Tools/make-icon.sh <출력 경로.icns>
set -euo pipefail

OUT="${1:?출력 경로를 지정하세요}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

cat > "$WORK/icon.swift" <<'SWIFT'
import AppKit

// "잇" 글자를 그린다. 자소를 잇는다(=합친다)는 앱 이름 그대로.
let size = 1024
guard let context = CGContext(data: nil, width: size, height: size,
                              bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { exit(1) }

let graphics = NSGraphicsContext(cgContext: context, flipped: false)
NSGraphicsContext.current = graphics

let canvas = NSRect(x: 0, y: 0, width: size, height: size)
// macOS 앱 아이콘 표준 여백(약 10%)
let plate = canvas.insetBy(dx: CGFloat(size) * 0.095, dy: CGFloat(size) * 0.095)
let radius = plate.width * 0.2237   // Big Sur 이후 스쿼클에 가까운 비율

let shape = NSBezierPath(roundedRect: plate, xRadius: radius, yRadius: radius)
let gradient = NSGradient(colors: [
    NSColor(srgbRed: 0.28, green: 0.47, blue: 0.98, alpha: 1),
    NSColor(srgbRed: 0.15, green: 0.30, blue: 0.84, alpha: 1),
])
gradient?.draw(in: shape, angle: -90)

// 위쪽 하이라이트
NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSGradient(colors: [NSColor(white: 1, alpha: 0.22), NSColor(white: 1, alpha: 0)])?
    .draw(in: NSRect(x: plate.minX, y: plate.midY, width: plate.width, height: plate.height / 2),
          angle: -90)
NSGraphicsContext.restoreGraphicsState()

let glyph = "잇" as NSString
let fontSize = plate.height * 0.58
let font = NSFont(name: "AppleSDGothicNeo-Bold", size: fontSize)
    ?? NSFont.systemFont(ofSize: fontSize, weight: .bold)
let attributes: [NSAttributedString.Key: Any] = [
    .font: font,
    .foregroundColor: NSColor.white,
]
let bounds = glyph.size(withAttributes: attributes)
glyph.draw(at: NSPoint(x: plate.midX - bounds.width / 2,
                       y: plate.midY - bounds.height / 2),
           withAttributes: attributes)

NSGraphicsContext.current = nil
guard let image = context.makeImage() else { exit(1) }
let rep = NSBitmapImageRep(cgImage: image)
guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
SWIFT

swiftc -O "$WORK/icon.swift" -o "$WORK/icon" 2>/dev/null
"$WORK/icon" "$WORK/base.png"

ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for spec in "16 16x16" "32 16x16@2x" "32 32x32" "64 32x32@2x" \
            "128 128x128" "256 128x128@2x" "256 256x256" "512 256x256@2x" \
            "512 512x512" "1024 512x512@2x"; do
    set -- $spec
    sips -z "$1" "$1" "$WORK/base.png" --out "$ICONSET/icon_$2.png" >/dev/null
done

mkdir -p "$(dirname "$OUT")"
iconutil --convert icns "$ICONSET" --output "$OUT"
