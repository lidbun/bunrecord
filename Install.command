#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
echo "bunrecord 0.6 · Quiet Interval · Photoshop 2025 本地录制工具"
if [[ "$(uname -s)" != "Darwin" ]]; then echo "请在 Mac 上运行。"; exit 1; fi
if ! xcode-select -p >/dev/null 2>&1; then
    echo "需要 Apple 官方 Command Line Tools 才能在本机编译。"
    echo "请运行 xcode-select --install，安装完成后重新打开此文件。"
    read -r -p "按回车退出…" _
    exit 1
fi
if pgrep -x CanvasRecorder >/dev/null 2>&1; then
    echo "请先退出正在运行的 bunrecord / Canvas Recorder（Command-Q），再重新运行安装程序。"
    read -r -p "按回车退出…" _
    exit 1
fi
# Upgrade only our existing local Bridge; do not invoke Creative Cloud or UPIA.
if pgrep -x "Adobe Photoshop 2025" >/dev/null 2>&1 ||
   pgrep -f '/Adobe Photoshop 2025.app/Contents/MacOS/Adobe Photoshop' >/dev/null 2>&1; then
  echo "请保存工作并完全退出 Photoshop 2025（Command-Q），再运行安装程序。"
  exit 1
fi
PLUGIN="$HOME/Library/Application Support/Adobe/UXP/Plugins/External/studio.lidbun.bunrecord.bridge_0.4.0"
if [[ ! -f "$PLUGIN/main.js" || ! -f "$PLUGIN/manifest.json" ]] ||
   ! grep -q '"id": "studio.lidbun.bunrecord.bridge"' "$PLUGIN/manifest.json"; then
  echo "未找到已安装的 bunrecord 0.4 Bridge。请把此日志发给我，未修改旧版本。"
  exit 1
fi
if [[ "$(/usr/bin/shasum -a 256 plugin/main.js | awk '{print $1}')" != "106bd208ecf09215586a865388011a158d591aeb71a8c8852e3f1f935553efc9" ]]; then
  echo "Bridge 更新文件校验失败，请重新下载。未修改旧版本。"
  exit 1
fi
OLDHASH=$(/usr/bin/shasum -a 256 "$PLUGIN/main.js" | awk '{print $1}')
case "$OLDHASH" in
  713400d14c2352154f26d0d07b2fe3e89d8a2716636d310274b707595bac6f9b|5fa6bf1653558b8a62af830e5dbcdcdc1373ab92f376be356128b7f1f49f1ddc|106bd208ecf09215586a865388011a158d591aeb71a8c8852e3f1f935553efc9) ;;
  *) echo "已有 Bridge 源码与已知 0.4–0.6 版本不同，停止更新以免覆盖你的修改。"; exit 1 ;;
esac
if grep -q '"zh_CN"' "$PLUGIN/manifest.json"; then
  echo "Bridge manifest 还包含不受支持的 zh_CN；请先完成此前的 manifest 修复。"
  exit 1
fi
if [[ ! -d "$HOME/Library/Application Support/bunrecord/bridge-v1" ]]; then
  echo "本地桥接文件夹不存在，请先完成 0.4 安装与连接。"
  exit 1
fi
DEST="$HOME/Applications/bunrecord.app"
BUILD="$(mktemp -d)"
trap 'rm -rf "$BUILD"' EXIT
APP="$BUILD/bunrecord.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$HOME/Applications"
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
# All compile/self-tests passed; retain the old app and bridge for rollback.
BRIDGE="$HOME/Library/Application Support/bunrecord/bridge-v1"
STAMP="$(date +%Y%m%d-%H%M%S)-$$"
PLUGIN_BACKUP="$HOME/Library/Application Support/bunrecord/plugin-backups/$STAMP"
mkdir -p "$PLUGIN_BACKUP"
cp -p "$PLUGIN/main.js" "$PLUGIN_BACKUP/main.js"
BACKUP=""
if [[ -e "$DEST" ]]; then
    BACKUP="$HOME/Applications/bunrecord-backup-$STAMP.app"
    mv "$DEST" "$BACKUP"
    echo "已备份旧版本：$BACKUP"
fi
if ! mv "$APP" "$DEST"; then
    [[ -z "$BACKUP" ]] || mv "$BACKUP" "$DEST"
    echo "替换 App 失败，已尝试恢复旧版。"
    exit 1
fi
if [[ "$OLDHASH" != "106bd208ecf09215586a865388011a158d591aeb71a8c8852e3f1f935553efc9" ]]; then
    if ! cp -p "$PLUGIN/main.js" "$PLUGIN/.bunrecord-main-$STAMP.tmp" ||
       ! cat plugin/main.js > "$PLUGIN/.bunrecord-main-$STAMP.tmp" ||
       ! cmp -s plugin/main.js "$PLUGIN/.bunrecord-main-$STAMP.tmp" ||
       ! mv -f "$PLUGIN/.bunrecord-main-$STAMP.tmp" "$PLUGIN/main.js"; then
        rm -f "$PLUGIN/.bunrecord-main-$STAMP.tmp"
        mv "$DEST" "$BUILD/failed.app"
        [[ -z "$BACKUP" ]] || mv "$BACKUP" "$DEST"
        echo "Bridge 更新失败，已尝试恢复旧 App。"
        exit 1
    fi
    echo "已更新短等待像素读取桥接（保留原插件 ID 和授权）。"
fi
echo "安装完成：$DEST"
echo "Bridge 源码备份：$PLUGIN_BACKUP"
echo "重新打开 Photoshop 2025；之前的 Bridge 文件夹授权仍然保留。"
echo "如果 Connection status 未连接，再手动 Connect to bunrecord 并选择：$BRIDGE"
echo "先用测试 PSD 检查 Capture frame，再设置 Interval 录制。"
open "$DEST"
