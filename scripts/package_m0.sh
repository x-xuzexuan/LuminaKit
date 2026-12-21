#!/usr/bin/env bash
set -euo pipefail

mkdir -p dist

echo "=== 1. Packaging LuminaKit.dylib ==="
DYLIB_PRODUCTS=".build-ios/Build/Products/Release-iphoneos"
echo "Products in $DYLIB_PRODUCTS:"
find "$DYLIB_PRODUCTS" -maxdepth 4

DYLIB_BIN=""
for CANDIDATE in \
  "$DYLIB_PRODUCTS/PackageFrameworks/LuminaKit.framework/LuminaKit" \
  "$DYLIB_PRODUCTS/LuminaKit.framework/LuminaKit" \
  "$DYLIB_PRODUCTS/libLuminaKit.dylib" \
  "$DYLIB_PRODUCTS/LuminaKit"; do
  if [ -f "$CANDIDATE" ]; then
    DYLIB_BIN="$CANDIDATE"
    break
  fi
done

if [ -z "$DYLIB_BIN" ]; then
  echo "ERROR: Could not locate built LuminaKit dynamic library binary under $DYLIB_PRODUCTS"
  exit 1
fi

cp "$DYLIB_BIN" dist/LuminaKit.dylib
install_name_tool -id "@rpath/LuminaKit.dylib" dist/LuminaKit.dylib
file dist/LuminaKit.dylib
otool -L dist/LuminaKit.dylib

if ! file dist/LuminaKit.dylib | grep -q "arm64"; then
  echo "ERROR: dist/LuminaKit.dylib is not arm64"
  exit 1
fi

echo ""
echo "=== 2. Packaging LuminaKitResources.bundle ==="
rm -rf dist/LuminaKitResources.bundle
cp -R Resources/LuminaKitResources.bundle dist/LuminaKitResources.bundle
test -f dist/LuminaKitResources.bundle/Info.plist
ls -la dist/LuminaKitResources.bundle

echo ""
echo "=== 3. Packaging LuminaMotionDemo-unsigned.ipa ==="
APP_PATH=".build-demo/Build/Products/Release-iphoneos/LuminaMotionDemo.app"
if [ ! -d "$APP_PATH" ]; then
  echo "ERROR: LuminaMotionDemo.app not found at $APP_PATH"
  find .build-demo/Build/Products -maxdepth 3 || true
  exit 1
fi

file "$APP_PATH/LuminaMotionDemo"
if ! file "$APP_PATH/LuminaMotionDemo" | grep -q "arm64"; then
  echo "ERROR: LuminaMotionDemo executable is not arm64"
  exit 1
fi

test -f "$APP_PATH/Info.plist"
test -d "$APP_PATH/LuminaKitResources.bundle"

STAGE_DIR=".build-demo/ipa-stage"
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR/Payload"
cp -R "$APP_PATH" "$STAGE_DIR/Payload/LuminaMotionDemo.app"

rm -f dist/LuminaMotionDemo-unsigned.ipa
(cd "$STAGE_DIR" && zip -qry "$OLDPWD/dist/LuminaMotionDemo-unsigned.ipa" Payload)

echo "IPA contents summary:"
unzip -l dist/LuminaMotionDemo-unsigned.ipa

echo ""
echo "=== 4. Generating SHA256SUMS.txt ==="
(cd dist && shasum -a 256 LuminaKit.dylib LuminaMotionDemo-unsigned.ipa LuminaKitResources.bundle/Info.plist > SHA256SUMS.txt)
cat dist/SHA256SUMS.txt
