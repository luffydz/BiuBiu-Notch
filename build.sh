#!/bin/bash
# 构建 BiuBiu Notch.app
set -euo pipefail
cd "$(dirname "$0")"

# APP_NAME 是可执行文件名（不带空格），DISPLAY_NAME 是 app 包名与显示名
APP_NAME="BiuBiuNotch"
DISPLAY_NAME="BiuBiu Notch"
BUILD="build"
APP="$BUILD/$DISPLAY_NAME.app"

rm -rf "$BUILD"
mkdir -p "$BUILD/tmp"
export TMPDIR="$PWD/$BUILD/tmp"

echo "==> 生成图标"
swiftc -O -disable-sandbox -module-cache-path "$PWD/$BUILD/modulecache" -o "$BUILD/icongen" Sources/IconGen.swift
"$BUILD/icongen" "$BUILD/icon_1024.png" >/dev/null

ICONSET="$BUILD/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z "$d" "$d" "$BUILD/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$BUILD/AppIcon.icns"

echo "==> 编译 App（arm64 + x86_64）"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SOURCES=(
  Sources/App.swift
  Sources/NotchController.swift
  Sources/NotchGeometry.swift
  Sources/Animator.swift
  Sources/NotchPanel.swift
  Sources/NotchViews.swift
  Sources/TaskItem.swift
  Sources/TaskStore.swift
  Sources/ClipboardStore.swift
  Sources/ClipboardPageView.swift
  Sources/AppSettings.swift
  Sources/SettingsView.swift
  Sources/HotKey.swift
  Sources/NowPlaying/NowPlayingModels.swift
  Sources/NowPlaying/NowPlayingMonitor.swift
  Sources/NowPlaying/LyricsProvider.swift
  Sources/NowPlaying/MediaRemoteControl.swift
  Sources/NowPlaying/MusicDebugProbe.swift
  Sources/NowPlaying/MusicSession.swift
  Sources/NowPlaying/MarqueeText.swift
  Sources/NowPlaying/SpectrumBars.swift
  Sources/NowPlaying/MusicPillView.swift
  Sources/NowPlaying/MusicPageView.swift
)
for ARCH in arm64 x86_64; do
  swiftc -O -parse-as-library -disable-sandbox \
    -module-cache-path "$PWD/$BUILD/modulecache" \
    -target "$ARCH-apple-macos14.0" \
    "${SOURCES[@]}" -framework Carbon \
    -o "$BUILD/$APP_NAME-$ARCH"
done
lipo -create "$BUILD/$APP_NAME-arm64" "$BUILD/$APP_NAME-x86_64" \
  -output "$APP/Contents/MacOS/$APP_NAME"

cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>zh_CN</string>
	<key>CFBundleExecutable</key>
	<string>$APP_NAME</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>local.biubiu-notch</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>$DISPLAY_NAME</string>
	<key>CFBundleDisplayName</key>
	<string>$DISPLAY_NAME</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.0</string>
	<key>CFBundleVersion</key>
	<string>1</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
	<key>NSHumanReadableCopyright</key>
	<string>本地自用</string>
</dict>
</plist>
PLIST

echo "==> 签名（本地 ad-hoc）"
codesign --force --sign - "$APP"

echo "==> 完成: $APP"
