#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
echo "bunrecord 0.6 — build from source / 本地源码编译"
if [[ "$(uname -s)" != "Darwin" ]]; then echo "Requires macOS / 需要 macOS"; exit 1; fi
if ! xcode-select -p >/dev/null 2>&1; then
  echo "Install Apple's Command Line Tools first: xcode-select --install"
  exit 1
fi
DEST="$PWD/dist/bunrecord.app"
if [[ -e "$DEST" ]]; then
  echo "dist/bunrecord.app already exists. Move it aside first. / 请先移走旧构建。"
  exit 1
fi
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
APP="$BUILD/bunrecord.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp source/Info.plist "$APP/Contents/Info.plist"
cp assets/bunrecord.icns "$APP/Contents/Resources/bunrecord.icns"
FLAGS=(-swift-version 5 -O)
DEV="$(xcode-select -p)"
DIR="$DEV/usr/include/swift"
# Work around stale CLT module maps without modifying Apple's installed files.
if [[ -f "$DIR/module.modulemap" && -f "$DIR/bridging.modulemap" ]] &&
   grep -q '^module SwiftBridging {' "$DIR/module.modulemap" &&
   grep -q '^module SwiftBridging {' "$DIR/bridging.modulemap"; then
    echo "检测到 SwiftBridging 重复定义，正在应用临时编译修复（不会修改系统文件）…"
    sed '/^module SwiftBridging {/,/^}/d' "$DIR/module.modulemap" > "$BUILD/module.modulemap"
    cat > "$BUILD/overlay.json" <<OVERLAY
{
  "version": 0,
  "use-external-names": false,
  "roots": [{
    "type": "directory",
    "name": "$DIR",
    "contents": [{
      "type": "file",
      "name": "module.modulemap",
      "external-contents": "$BUILD/module.modulemap"
    }]
  }]
}
OVERLAY
    FLAGS+=(-vfsoverlay "$BUILD/overlay.json" -Xcc -ivfsoverlay -Xcc "$BUILD/overlay.json")
fi
echo "正在本地编译（无需启动 Adobe Creative Cloud）…"
if ! xcrun swiftc "${FLAGS[@]}" \
  -framework AppKit -framework AVFoundation -framework CoreVideo -framework ImageIO -framework UniformTypeIdentifiers \
  source/CanvasRecorder.swift -o "$APP/Contents/MacOS/CanvasRecorder"; then
    echo "编译没有成功，请将上面的错误截图发给我。"
    read -r -p "按回车退出…" _
    exit 1
fi
echo "正在验证停笔保护、自动暂停、语言切换和本地图片编码…"
if ! "$APP/Contents/MacOS/CanvasRecorder" --test-idle-clock || ! "$APP/Contents/MacOS/CanvasRecorder" --test-bridge-encoding; then
    echo "本机自测未通过，未替换你的旧版本。请将错误截图发给我。"
    read -r -p "按回车退出…" _
    exit 1
fi
/usr/bin/codesign --force --sign - "$APP"

BRIDGE="$HOME/Library/Application Support/bunrecord/bridge-v1"
mkdir -p "$BRIDGE"
chmod 700 "$BRIDGE"
if [[ ! -f "$BRIDGE/bridge.json" ]]; then
  TOKEN="$(/usr/bin/uuidgen)"
  (umask 077; printf '{"protocol":1,"token":"%s"}\n' "$TOKEN" > "$BRIDGE/bridge.json")
fi
mkdir -p "$PWD/dist"
mv "$APP" "$DEST"
echo "Built / 编译成功: $DEST"
echo "Connect the official UXP-loaded Bridge to / 连接 UXP 插件至:"
echo "$BRIDGE"
echo "Read README.md or README.zh-CN.md before launching."
