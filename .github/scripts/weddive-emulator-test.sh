#!/usr/bin/env bash
# weddive 0.1.2 (com.walid.agent) on a headless API 34 emulator.
#
# Deterministic and model-free: adb only, no API key, no network model call.
# Each numbered step gets its own logcat capture, a uiautomator dump and a
# screenshot. A step that fails is recorded with the exact error text; nothing
# is retried more than twice and nothing is papered over.
#
# Produces artifacts/: shots/*.png, logs/*.log, mouse.mp4, SUMMARY.txt
set -uo pipefail
export LC_ALL=C.UTF-8

PKG=com.walid.agent
ACT="$PKG/.MainActivity"
SVC="$PKG/com.walid.agent.AgentAccessibilityService"
OUT=artifacts
SHOTS="$OUT/shots"
LOGS="$OUT/logs"
SUMMARY="$OUT/SUMMARY.txt"
mkdir -p "$SHOTS" "$LOGS"
: > "$SUMMARY"

say()  { echo "$*" | tee -a "$SUMMARY"; }
res()  { printf '%-4s | %-34s | %s\n' "$1" "$2" "$3" | tee -a "$SUMMARY"; }
lc()   { adb logcat -d -v threadtime > "$LOGS/$1.log" 2>/dev/null; say "logcat   : logs/$1.log ($(wc -l < "$LOGS/$1.log") lines)"; }
lcc()  { adb logcat -c >/dev/null 2>&1 || true; }
shot() {
  adb exec-out screencap -p > "$SHOTS/$1.png" 2>/dev/null
  local n=0; [ -f "$SHOTS/$1.png" ] && n=$(stat -c%s "$SHOTS/$1.png")
  say "screenshot: shots/$1.png ($n bytes)"
}
uix() {
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml "$LOGS/$1.xml" >/dev/null 2>&1
  say "ui dump  : logs/$1.xml"
  python3 .github/scripts/uitap.py texts "$LOGS/$1.xml" 2>/dev/null | tee -a "$SUMMARY"
}
tap() {  # tap <regex> <label>
  local i c
  for i in 1 2 3 4 5; do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
    c=$(python3 .github/scripts/uitap.py tap /tmp/ui.xml "$1" 2>/dev/null)
    if [ -n "${c:-}" ]; then
      set -- $c
      adb shell input tap "$1" "$2"
      say "tap      : '$3' at $1,$2"
      return 0
    fi
    sleep 1
  done
  say "tap      : NOT FOUND ($2; pattern $1)"
  return 1
}
field() {  # tap the text field
  local i c
  for i in 1 2 3; do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
    c=$(python3 .github/scripts/uitap.py cls /tmp/ui.xml 'EditText' 2>/dev/null)
    if [ -n "${c:-}" ]; then
      set -- $c
      adb shell input tap "$1" "$2"
      say "tap      : text field at $1,$2"
      return 0
    fi
    sleep 1
  done
  say "tap      : text field NOT FOUND"
  return 1
}
clearfield() {
  adb shell input keyevent KEYCODE_MOVE_END >/dev/null 2>&1
  local i
  for i in $(seq 1 30); do adb shell input keyevent KEYCODE_DEL >/dev/null 2>&1; done
}
type_cmd() {  # type_cmd "<text with spaces>" -> field, text, send
  field || return 1
  clearfield
  adb shell input text "$(printf '%s' "$1" | sed 's/ /%s/g')"
  say "typed    : $1"
  sleep 1
  tap 'أرسل|صيفط|إرسال|Send' 'send button' || adb shell input keyevent KEYCODE_ENTER
  sleep 3
}
foreground() {
  adb shell dumpsys activity activities 2>/dev/null \
    | grep -m2 -E 'mResumedActivity|topResumedActivity' | sed 's/^ */    /' | tee -a "$SUMMARY"
}
net_lines() {  # show the app's own lines about a topic
  grep -a -E "$1" "$LOGS/$2.log" 2>/dev/null | tail -"${3:-15}" | sed 's/^ */    /' | tee -a "$SUMMARY"
}

say "== weddive emulator probe =="
say "when     : $(date -u +%FT%TZ)"
say "device   : $(adb shell getprop ro.product.model 2>/dev/null | tr -d '\r') | API $(adb shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r') | $(adb shell wm size 2>/dev/null | tr -d '\r')"
say "packages : $(adb shell pm list packages 2>/dev/null | grep -iE 'instagram|chrome|youtube|settings|launcher' | tr -d '\r' | tr '\n' ' ')"

# ---------------------------------------------------------------- a. install
lcc
say ""
say "== a. install and launch =="
if adb install -r -g weddive.apk > "$LOGS/a_install.txt" 2>&1; then
  res PASS "a. install" "$(tr -d '\r' < "$LOGS/a_install.txt" | tail -1)"
  INSTALLED=1
else
  res FAIL "a. install" "$(tr -d '\r' < "$LOGS/a_install.txt" | tail -3 | tr '\n' ' ')"
  INSTALLED=0
fi
say "version  : $(adb shell dumpsys package "$PKG" 2>/dev/null | grep -m2 -E 'versionCode|versionName' | tr -d '\r' | tr '\n' ' ')"
adb shell am start -W -n "$ACT" > "$LOGS/a_start.txt" 2>&1
say "launch   : $(tr -d '\r' < "$LOGS/a_start.txt" | grep -E 'Status|TotalTime' | tr '\n' ' ')"
sleep 5
shot a1_app_home
uix a1_ui
lc a_logcat
say "app lines:"
net_lines 'weddive|com\.walid\.agent|AndroidRuntime|FATAL' a_logcat 20
if adb shell dumpsys activity activities 2>/dev/null | grep -aq 'com.walid.agent'; then
  res PASS "a. app on screen" "com.walid.agent appears in activity dumps"
  LAUNCHED=1
else
  res FAIL "a. app on screen" "com.walid.agent absent from activity dumps"
  LAUNCHED=0
fi

# ---------------------------------------------------- b. accessibility by adb
lcc
say ""
say "== b. accessibility service from adb =="
adb shell settings put secure enabled_accessibility_services "$SVC"
adb shell settings put secure accessibility_enabled 1
sleep 4
say "setting  : enabled_accessibility_services = $(adb shell settings get secure enabled_accessibility_services 2>/dev/null | tr -d '\r')"
say "setting  : accessibility_enabled = $(adb shell settings get secure accessibility_enabled 2>/dev/null | tr -d '\r')"
adb shell dumpsys accessibility > "$LOGS/b_dumpsys_accessibility.txt" 2>&1
say "dumpsys accessibility:"
grep -a -A4 -i 'Bound services' "$LOGS/b_dumpsys_accessibility.txt" | sed 's/^ */    /' | tee -a "$SUMMARY"
if grep -a -A4 -i 'Bound services' "$LOGS/b_dumpsys_accessibility.txt" | grep -aq "$PKG"; then
  res PASS "b. service bound" "listed under Bound services in dumpsys accessibility"
elif grep -aq "$PKG" "$LOGS/b_dumpsys_accessibility.txt"; then
  res INFO "b. service bound" "package appears in dumpsys accessibility, not under Bound services"
else
  res FAIL "b. service bound" "package absent from dumpsys accessibility"
fi
# relaunch so the app's own screen reflects the new state
adb shell am force-stop "$PKG"; sleep 1
adb shell am start -W -n "$ACT" >/dev/null 2>&1; sleep 5
shot b2_after_enable
uix b2_ui
lc b_logcat
say "app lines:"
net_lines 'AgentAccessibilityService|accessib|الوصول' b_logcat 15

# ------------------------------------------------------- c. overlay + cursor
lcc
say ""
say "== c. overlay permission and floating cursor =="
adb shell appops set "$PKG" SYSTEM_ALERT_WINDOW allow
say "appops   : $(adb shell appops get "$PKG" SYSTEM_ALERT_WINDOW 2>/dev/null | tr -d '\r')"
adb shell dumpsys window windows > "$LOGS/c_windows_before.txt" 2>&1
type_cmd "beyyen lmouse"
sleep 3
adb shell dumpsys window windows > "$LOGS/c_windows_after.txt" 2>&1
say "overlay  : windows mentioning $PKG before=$(grep -ac "$PKG" "$LOGS/c_windows_before.txt") after=$(grep -ac "$PKG" "$LOGS/c_windows_after.txt")"
grep -a "$PKG" "$LOGS/c_windows_after.txt" | head -8 | sed 's/^ */    /' | tee -a "$SUMMARY"
shot c1_after_mouse_command
uix c1_ui
lc c_logcat
say "app lines:"
net_lines 'Mouse|mouse|overlay|الماوس' c_logcat 15

# ------------------------------------------------------- d. MediaProjection
lcc
say ""
say "== d. screen capture (MediaProjection consent) =="
uix d1_before_capture
if tap 'تصوير|Capture|capture' 'capture button'; then
  res INFO "d. capture button" "tapped"
else
  res FAIL "d. capture button" "no on-screen node matched تصوير/capture"
fi
sleep 4
uix d2_consent
shot d2_consent
tap 'Entire screen|الشاشة بأكملها' 'consent: Entire screen' || true
tap 'Start now|ابدأ الآن|ابدأ|Start|السماح|Allow' 'consent: Start now' || true
sleep 5
uix d3_after_consent
shot d3_after_consent
lc d_logcat
say "capture stages in logcat:"
net_lines 'مرحلة|CaptureService|VirtualDisplay|MediaProjection|SecurityException' d_logcat 25
if grep -aq 'مرحلة 4' "$LOGS/d_logcat.log"; then
  res PASS "d. VirtualDisplay" "logcat reached stage 4"
elif grep -aq 'مرحلة 3' "$LOGS/d_logcat.log"; then
  res INFO "d. VirtualDisplay" "logcat reached stage 3 (CaptureService started), not stage 4"
else
  res FAIL "d. VirtualDisplay" "no capture stage line in logcat"
fi

# --------------------------------------------------- e. instant command lane
lcc
say ""
say "== e. instant command, no model =="
type_cmd "hel instagram"
shot e1_hel_instagram
uix e1_ui
lc e1_logcat
say "foreground after 'hel instagram':"
foreground
say "app lines:"
net_lines 'بلا موديل|تدارت مباشرة|instant|OpenApp|resolve|قدرت|لقيت|خطأ' e1_logcat 20

lcc
type_cmd "sir l settings"
sleep 2
shot e2_sir_l_settings
uix e2_ui
lc e2_logcat
say "foreground after 'sir l settings':"
foreground
say "app lines:"
net_lines 'بلا موديل|تدارت مباشرة|instant|OpenApp|Settings|settings' e2_logcat 20
if adb shell dumpsys activity activities 2>/dev/null | grep -aq 'com.android.settings'; then
  res PASS "e. sir l settings" "com.android.settings is in the activity dumps"
else
  res FAIL "e. sir l settings" "settings not in the activity dumps"
fi

# ------------------------------------------------------------ f. recording
lcc
say ""
say "== f. screen recording of the mouse =="
adb shell screenrecord --time-limit 20 /sdcard/mouse.mp4 > "$LOGS/f_screenrecord.txt" 2>&1 &
REC=$!
sleep 4
type_cmd "beyyen lmouse"
sleep 2
adb shell input swipe 540 1500 760 1100 700
say "gesture  : swipe 540,1500 -> 760,1100 (trackpad drag)"
sleep 2
shot f1_mouse_moved
adb shell input tap 620 1300
say "gesture  : tap 620,1300 (click)"
sleep 2
shot f2_after_click
wait "$REC" 2>/dev/null || true
adb pull /sdcard/mouse.mp4 "$OUT/mouse.mp4" >/dev/null 2>&1
say "recording: mouse.mp4 ($(stat -c%s "$OUT/mouse.mp4" 2>/dev/null || echo 0) bytes)"
lc f_logcat

# ------------------------------------------------------------- redact + wrap
say ""
say "== redaction =="
python3 .github/scripts/redact.py "$OUT" | tee -a "$SUMMARY"

say ""
say "== what this emulator cannot prove =="
say "- MIUI/Xiaomi behaviour: this is AOSP API 34, not his phone's ROM. MIUI kills"
say "  background services and gates overlays its own way."
say "- Real Instagram: a google_apis image has no Instagram. The hel instagram"
say "  step proves the parse-and-dispatch path and what the app says when the"
say "  target package is missing, nothing about the app itself."
say "- His launcher, his accounts, his accessibility toggles."
say "- Voice: no microphone on this emulator; the RECORD_AUDIO path is untested."

say ""
say "== result =="
if [ "${INSTALLED:-0}" = "1" ] && [ "${LAUNCHED:-0}" = "1" ]; then
  say "install and launch ok; per-step outcomes above"
else
  say "install or launch failed; the rest of the run is evidence of that"
fi
{
  echo "### weddive emulator probe"
  echo '```'
  cat "$SUMMARY"
  echo '```'
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

[ "${INSTALLED:-0}" = "1" ] && [ "${LAUNCHED:-0}" = "1" ] && exit 0
exit 1
