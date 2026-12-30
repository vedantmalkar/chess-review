#!/bin/sh
set -eu

project_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
cache_dir="$project_dir/.build/local-cache"
app_dir="$project_dir/Chess Review.app"
contents="$app_dir/Contents"
mkdir -p "$cache_dir"

export CLANG_MODULE_CACHE_PATH="$cache_dir"
swift build --package-path "$project_dir" --cache-path "$cache_dir" --disable-sandbox -c release
bin_dir=$(swift build --package-path "$project_dir" --cache-path "$cache_dir" --disable-sandbox -c release --show-bin-path)
mkdir -p "$contents/MacOS" "$contents/Resources"
cp "$bin_dir/ChessReview" "$contents/MacOS/"
cp "$project_dir/Sources/ChessReview/Resources/Blunder.icns" "$contents/Resources/"
ditto "$bin_dir/ChessReview_ChessReview.bundle" "$contents/Resources/ChessReview_ChessReview.bundle"

cat > "$contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ChessReview</string>
    <key>CFBundleIdentifier</key><string>local.chessreview</string>
    <key>CFBundleName</key><string>Chess Review</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>Blunder</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$app_dir"
printf '%s\n' "$app_dir"
