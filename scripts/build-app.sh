#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${ROOT_DIR}/app"
EXT_DIR="${ROOT_DIR}/extension"
PROFILE="${1:-debug}"

if [[ "${PROFILE}" != "debug" && "${PROFILE}" != "release" ]]; then
  echo "Usage: $0 [debug|release]" >&2
  exit 1
fi

"${ROOT_DIR}/scripts/build-rust.sh" "${PROFILE}"

echo "==> [4/6] Building SwiftUI macOS executable (${PROFILE})..."
(cd "${APP_DIR}" && swift build -c "${PROFILE}")

BIN_PATH="${APP_DIR}/.build/${PROFILE}/QuestionTools"
APP_BUNDLE="${ROOT_DIR}/build/QuestionTools.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

echo "==> [5/6] Packaging ${APP_BUNDLE} (with AppIcon.icns & embedded Chrome extension)..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${BIN_PATH}" "${MACOS_DIR}/QuestionTools"

# 生成原生 macOS AppIcon.icns
TMP_ICON_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_ICON_DIR}"' EXIT
ICONSET_DIR="${TMP_ICON_DIR}/AppIcon.iconset"
mkdir -p "${ICONSET_DIR}"

python3 - "${ICONSET_DIR}" << 'PY'
import os, struct, sys, zlib

out_dir = sys.argv[1]

def render_png(size, path):
    pixels = bytearray()
    cx = cy = (size - 1) / 2.0
    pad = size * 0.06
    inner = size - 2 * pad
    r_corner = inner * 0.225
    half_box = inner / 2.0 - r_corner

    for y in range(size):
        pixels.append(0)
        for x in range(size):
            dx = max(0.0, abs(x - cx) - half_box)
            dy = max(0.0, abs(y - cy) - half_box)
            dist_corner = (dx * dx + dy * dy) ** 0.5
            if dist_corner > r_corner:
                pixels.extend((0, 0, 0, 0))
                continue

            t = (y - pad) / max(1.0, inner)
            r = int(32 * (1 - t) + 18 * t)
            g = int(52 * (1 - t) + 32 * t)
            b = int(84 * (1 - t) + 54 * t)

            # Subtle border highlight
            if r_corner - dist_corner < max(1.0, size * 0.015):
                r = min(255, r + 28)
                g = min(255, g + 28)
                b = min(255, b + 28)

            # Crisp white Q ring + emerald accent tail
            nx = (x - cx) / (inner * 0.30)
            ny = (y - cy) / (inner * 0.30)
            d = (nx * nx + ny * ny) ** 0.5
            is_ring = 0.62 <= d <= 1.0
            is_tail = (nx > 0.22 and ny > 0.22 and abs(nx - ny) < 0.26 and d <= 1.30)
            if is_tail:
                pixels.extend((46, 204, 128, 255))
            elif is_ring:
                pixels.extend((255, 255, 255, 255))
            else:
                pixels.extend((r, g, b, 255))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(pixels), 9)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)

specs = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]
for sz, name in specs:
    render_png(sz, os.path.join(out_dir, name))
PY

iconutil -c icns "${ICONSET_DIR}" -o "${RESOURCES_DIR}/AppIcon.icns"

# 内置 Chrome 扩展到 .app/Contents/Resources/chrome-extension
if [[ -d "${EXT_DIR}" ]]; then
  mkdir -p "${RESOURCES_DIR}/chrome-extension"
  rsync -a --exclude='.DS_Store' "${EXT_DIR}/" "${RESOURCES_DIR}/chrome-extension/"
fi

cat > "${CONTENTS_DIR}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>QuestionTools</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.questiontools.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>QuestionTools</string>
    <key>CFBundleDisplayName</key>
    <string>QuestionTools</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>QuestionTools 需要屏幕录制权限以识别当前窗口中的题目内容。</string>
    <key>NSAccessibilityUsageDescription</key>
    <string>QuestionTools 需要辅助功能权限以监听全局连点触发。</string>
</dict>
</plist>
EOF

echo "==> [6/6] Code signing ${APP_BUNDLE}..."
SIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
if [[ -z "${SIGN_IDENTITY}" ]]; then
  # 优先使用固定开发/发布证书签名，使 macOS 按 Bundle ID + 证书稳定记住权限，避免每次重编重授权限
  SIGN_IDENTITY="$(
    security find-identity -v -p codesigning 2>/dev/null \
      | awk '/"Developer ID Application:/ {print $2; exit}'
  )"
fi
if [[ -z "${SIGN_IDENTITY}" ]]; then
  SIGN_IDENTITY="$(
    security find-identity -v -p codesigning 2>/dev/null \
      | awk '/"Apple Development:/ {print $2; exit}'
  )"
fi
if [[ -z "${SIGN_IDENTITY}" ]]; then
  SIGN_IDENTITY="-"
  echo "    (No local Developer/Apple Development certificate found; falling back to ad-hoc signing)"
else
  SIGN_LABEL="$(
    security find-identity -v -p codesigning 2>/dev/null \
      | awk -v id="${SIGN_IDENTITY}" '$2 == id {sub(/^.*"/, ""); sub(/"$/, ""); print; exit}'
  )"
  echo "    Using signing identity: ${SIGN_LABEL:-$SIGN_IDENTITY}"
fi

codesign --force --deep --sign "${SIGN_IDENTITY}" "${APP_BUNDLE}"

echo "==> Build complete: ${APP_BUNDLE}"
