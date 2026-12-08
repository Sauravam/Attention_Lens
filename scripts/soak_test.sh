#!/usr/bin/env bash
set -euo pipefail

# Attention Lens v1.7 — 30-Minute Soak & Memory/Overlay Verification Script
# Usage:
#   ./scripts/soak_test.sh                    # Full 1800s (30m) soak on connected ADB device
#   ./scripts/soak_test.sh --duration 300     # Custom duration in seconds
#   ./scripts/soak_test.sh --smoke            # Fast 15s hardware smoke cycle

PKG="com.attentionlens.attention_lens"
DURATION_SECS=1800
SAMPLE_INTERVAL=60
SMOKE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --duration)
      DURATION_SECS="$2"
      shift 2
      ;;
    --smoke)
      SMOKE=1
      DURATION_SECS=15
      SAMPLE_INTERVAL=5
      shift
      ;;
    *)
      echo "Unknown flag: $1" >&2
      exit 1
      ;;
  esac
done

if ! adb get-state >/dev/null 2>&1; then
  echo "ERROR: No ADB device connected. Connect physical device with USB debugging enabled and re-run." >&2
  exit 2
fi

DEVICE_SERIAL="$(adb get-serialno)"
DEVICE_MODEL="$(adb shell getprop ro.product.model | tr -d '\r')"
ANDROID_VER="$(adb shell getprop ro.build.version.release | tr -d '\r')"
OUT_DIR="build/soak_reports/$(date +%Y%m%d_%H%M%S)"
mkdir -p "$OUT_DIR"
CSV="$OUT_DIR/soak_samples.csv"
echo "timestamp,elapsed_s,total_pss_kb,java_heap_kb,native_heap_kb,overlay_windows,strictmode_hits,leakcanary_hits" > "$CSV"

echo "==> Starting Attention Lens soak test on $DEVICE_MODEL ($DEVICE_SERIAL, Android $ANDROID_VER) for ${DURATION_SECS}s"
adb logcat -c
adb shell dumpsys batterystats --reset >/dev/null 2>&1 || true

# Launch Attention Lens cleanly
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
sleep 2

START_TS=$(date +%s)
CYCLE=0

while true; do
  NOW_TS=$(date +%s)
  ELAPSED=$(( NOW_TS - START_TS ))
  if (( ELAPSED >= DURATION_SECS )); then
    break
  fi

  CYCLE=$(( CYCLE + 1 ))
  case $(( CYCLE % 5 )) in
    1)
      # Exercise Quick Settings / Notification shade (must NEVER be covered)
      adb shell cmd statusbar expand-notifications >/dev/null 2>&1 || true
      sleep 1
      adb shell cmd statusbar collapse >/dev/null 2>&1 || true
      ;;
    2)
      # Exercise Android Settings & Accessibility screen
      adb shell am start -a android.settings.ACCESSIBILITY_SETTINGS >/dev/null 2>&1 || true
      sleep 2
      ;;
    3)
      # Exercise Dialer / System Essential app
      adb shell am start -a android.intent.action.DIAL >/dev/null 2>&1 || true
      sleep 2
      ;;
    4)
      # Return to Attention Lens Dashboard & trigger home gesture
      adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1 || true
      sleep 2
      adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
      ;;
    0)
      # Test Chrome if installed
      adb shell monkey -p com.android.chrome -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1 || true
      sleep 2
      ;;
  esac

  # Sample meminfo + window overlay check + StrictMode/LeakCanary logcat counts
  MEM_DUMP="$(adb shell dumpsys meminfo "$PKG" 2>/dev/null || true)"
  TOTAL_PSS="$(echo "$MEM_DUMP" | awk '/TOTAL PSS:/ {print $3; exit} /TOTAL:/ {print $2; exit}' | tr -d '\r')"
  JAVA_HEAP="$(echo "$MEM_DUMP" | awk '/Java Heap:/ {print $3; exit}' | tr -d '\r')"
  NATIVE_HEAP="$(echo "$MEM_DUMP" | awk '/Native Heap:/ {print $3; exit}' | tr -d '\r')"

  OVERLAY_COUNT="$(adb shell dumpsys window windows 2>/dev/null | grep -c "$PKG.*2038\|$PKG.*2032" || true)"
  STRICT_HITS="$(adb logcat -d 2>/dev/null | grep -c "StrictMode" || true)"
  LEAK_HITS="$(adb logcat -d 2>/dev/null | grep -c "LeakCanary" || true)"

  echo "$(date -Iseconds),$ELAPSED,${TOTAL_PSS:-0},${JAVA_HEAP:-0},${NATIVE_HEAP:-0},${OVERLAY_COUNT:-0},$STRICT_HITS,$LEAK_HITS" >> "$CSV"
  echo "[t=${ELAPSED}s] PSS=${TOTAL_PSS:-0}KB overlays=${OVERLAY_COUNT:-0} strictmode=$STRICT_HITS leakcanary=$LEAK_HITS"

  if (( ELAPSED + SAMPLE_INTERVAL >= DURATION_SECS )); then
    REMAINING=$(( DURATION_SECS - ELAPSED ))
    [[ $REMAINING -gt 0 ]] && sleep "$REMAINING"
    break
  fi
  sleep "$SAMPLE_INTERVAL"
done

adb shell dumpsys batterystats "$PKG" > "$OUT_DIR/batterystats.txt" 2>/dev/null || true
adb shell dumpsys window windows > "$OUT_DIR/windows_end.txt" 2>/dev/null || true
adb shell dumpsys meminfo "$PKG" > "$OUT_DIR/meminfo_end.txt" 2>/dev/null || true
adb logcat -d > "$OUT_DIR/logcat_end.txt" 2>/dev/null || true

echo "==> Soak complete. Artifacts written to $OUT_DIR/"
