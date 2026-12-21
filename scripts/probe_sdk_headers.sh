#!/usr/bin/env bash
set -euo pipefail

mkdir -p dist
REPORT="dist/sdk-probe-report.txt"
: > "$REPORT"

log() {
  echo "$@" | tee -a "$REPORT"
}

log "=== Host macOS & Xcode Version ==="
sw_vers | tee -a "$REPORT"
xcodebuild -version | tee -a "$REPORT"

log ""
log "=== iOS SDK Version (xcrun) ==="
SDK_VER=$(xcrun --sdk iphoneos --show-sdk-version)
SDK_BUILD=$(xcrun --sdk iphoneos --show-sdk-build-version)
SDK_PATH=$(xcrun --sdk iphoneos --show-sdk-path)
log "iphoneos SDK version: $SDK_VER"
log "iphoneos SDK build:   $SDK_BUILD"
log "iphoneos SDK path:    $SDK_PATH"

log ""
log "=== Installed SDKs (xcodebuild -showsdks -json) ==="
xcodebuild -showsdks -json > dist/sdks.json
cat dist/sdks.json | tee -a "$REPORT"

log ""
log "=== UIKit Liquid Glass Header Probe ==="
UIKIT_HEADERS="$SDK_PATH/System/Library/Frameworks/UIKit.framework/Headers"
if [ -d "$UIKIT_HEADERS" ]; then
  grep -rnE "UIGlassEffect|UIGlassContainerEffect|glassButtonConfiguration|prominentGlassButtonConfiguration|clearGlassButtonConfiguration|UICornerConfiguration|isInteractive" "$UIKIT_HEADERS" | head -n 120 | tee -a "$REPORT" || true
  log ""
  log "--- Matching UIKit Public Headers (Glass / Tab / Lens / Platter / Liquid / Segment / Slider) ---"
  ls -1 "$UIKIT_HEADERS" | grep -iE "glass|tab|lens|platter|liquid|slider|segment" | tee -a "$REPORT" || true
  log ""
  log "--- iOS 26/27 Additions in TabBar / UISlider / UISegmentedControl Headers ---"
  grep -rnE "API_AVAILABLE\(ios\((26|27)|UITabAccessory|tabBarMinimizeBehavior|UISearchTab|Glass|glass|Platter|Lens|Liquid|sliderStyle|trackConfiguration" \
    "$UIKIT_HEADERS"/UITab*.h "$UIKIT_HEADERS"/UISearchTab*.h "$UIKIT_HEADERS"/UISlider.h "$UIKIT_HEADERS"/UISegmentedControl.h 2>/dev/null | head -n 200 | tee -a "$REPORT" || true
  for HDR in UIGlassEffect.h UICornerConfiguration.h; do
    if [ -f "$UIKIT_HEADERS/$HDR" ]; then
      log ""
      log "--- Full Header: $HDR ---"
      cat "$UIKIT_HEADERS/$HDR" | tee -a "$REPORT"
    fi
  done
  for HDR in UITabBar.h UITabBarController.h UISearchTab.h; do
    if [ -f "$UIKIT_HEADERS/$HDR" ]; then
      log ""
      log "--- Header Extract (26/27 & key APIs): $HDR ---"
      grep -nE -C 1 "API_AVAILABLE\(ios\((26|27)|class|interface|property|selectedItem|items|delegate|tabs|tabBar|bottomAccessory|Minimize|Search|appearance|Glass|glass|scrollEdge|standardAppearance|translucent" "$UIKIT_HEADERS/$HDR" | head -n 120 | tee -a "$REPORT" || true
    fi
  done
else
  log "WARNING: UIKit headers not found at $UIKIT_HEADERS"
fi

log ""
log "=== SwiftUI / UIKit SwiftInterface Liquid Glass Probe ==="
for MOD in UIKit SwiftUI; do
  MOD_DIR="$SDK_PATH/System/Library/Frameworks/${MOD}.framework/Modules/${MOD}.swiftmodule"
  if [ -d "$MOD_DIR" ]; then
    log "--- ${MOD}.swiftinterface matches ---"
    grep -rnE "UIGlassEffect|UIGlassContainerEffect|func glass\(|func prominentGlass\(|func clearGlass\(|GlassEffectContainer|func glassEffect\(|glassProminent" "$MOD_DIR" | head -n 120 | tee -a "$REPORT" || true
  fi
done

log ""
log "=== Probe Complete ==="
