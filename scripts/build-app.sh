#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-release}"

if [[ "$MODE" != "debug" && "$MODE" != "release" ]]; then
  echo "usage: $0 [debug|release]" >&2
  exit 1
fi

RUST_DIR="$ROOT_DIR/rust"
SWIFT_DIR="$ROOT_DIR/swift"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Folio.app"

echo "==> Building Rust core ($MODE)"
if [[ "$MODE" == "release" ]]; then
  (cd "$RUST_DIR" && cargo build --release --lib)
  RUST_TARGET_DIR="$RUST_DIR/target/release"
else
  (cd "$RUST_DIR" && cargo build --lib)
  RUST_TARGET_DIR="$RUST_DIR/target/debug"
fi

echo "==> Generating UniFFI Swift bindings"
BINDGEN_TMP="$BUILD_DIR/uniffi-gen"
rm -rf "$BINDGEN_TMP"
mkdir -p "$BINDGEN_TMP"

(cd "$RUST_DIR" && cargo run --bin uniffi-bindgen -- generate \
  --library "$RUST_TARGET_DIR/libfolio_core.dylib" \
  --language swift \
  --out-dir "$BINDGEN_TMP")

FFI_DIR="$SWIFT_DIR/Sources/FolioCoreFFI"
BINDINGS_DIR="$SWIFT_DIR/Sources/Folio/Bindings"
mkdir -p "$FFI_DIR" "$BINDINGS_DIR"

cp "$BINDGEN_TMP/folio_coreFFI.h" "$FFI_DIR/folio_coreFFI.h"
cp "$BINDGEN_TMP/folio_coreFFI.modulemap" "$FFI_DIR/module.modulemap"
cp "$BINDGEN_TMP/folio_core.swift" "$BINDINGS_DIR/folio_core.swift"

echo "==> Building Swift application ($MODE)"
STATIC_LIB="$RUST_TARGET_DIR/libfolio_core.a"
(cd "$SWIFT_DIR" && swift build -c "$MODE" -Xlinker "$STATIC_LIB")
SWIFT_BIN="$SWIFT_DIR/.build/$MODE/Folio"

echo "==> Assembling Folio.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$SWIFT_BIN" "$APP_BUNDLE/Contents/MacOS/Folio"
printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

swift "$ROOT_DIR/scripts/generate-icon.swift" "$ROOT_DIR/assets/AppIcon.png" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Folio</string>
    <key>CFBundleExecutable</key>
    <string>Folio</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.folio.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Folio</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.photography</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key>
            <string>Media Files</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
            <key>LSItemContentTypes</key>
            <array>
                <string>public.image</string>
                <string>public.movie</string>
                <string>public.audio</string>
                <string>public.folder</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
EOF

echo "==> Signing Folio.app (ad-hoc)"
codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true

echo "==> Built: $APP_BUNDLE"
