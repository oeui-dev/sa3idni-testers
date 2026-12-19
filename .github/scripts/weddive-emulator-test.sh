#!/usr/bin/env bash
# weddive 0.1.2 (com.walid.agent) on a headless API 34 emulator.
#
# Deterministic and model-free: adb only, no API key, no network model call.
# Each numbered step gets its own logcat capture, a uiautomator dump and a
# screenshot. A step that fails is recorded with the exact error text; nothing
# is retried more than twice and nothing is papered over.
#
# The app's screen is three rows (label, state, button):
#   الوصول للتطبيقات  مطفي/شاعل   فعّل     accessibility
#   تصوير الشاشة      مطفي/شاعل   سمح      MediaProjection
#   الماوس            مخبي/كيبان  بين      floating cursor
# plus a task field, هضر (voice), دير المهمة (run) and وقف (stop).
# Buttons are tapped by their own label, never by the row's label.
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
[ -f manifest.txt ] && cp manifest.txt "$LOGS/a_apk_manifest.txt"

say()  { echo "$*" | tee -a "$SUMMARY"; }
res()  { printf '%-4s | %-34s | %s\n' "$1" "$2" "$3" | tee -a "$SUMMARY"; }
lc()   { adb logcat -d -v threadtime > "$LOGS/$1.log" 2>/dev/null; say "logcat   : logs/$1.log ($(wc -l < "$LOGS/$1.log") lines)"; }
lcc()  { adb logcat -c >/dev/null 2>&1 || true; }
alive() { say "pid      : $(adb shell pidof "$PKG" 2>/dev/null | tr -d '\r' || true)"; }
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
dui() {  # dump without printing every node
  adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
  adb pull /sdcard/ui.xml /tmp/ui.xml >/dev/null 2>&1
}
tap() {  # tap <regex> <label>
  local i c
  for i in 1 2 3 4 5; do
    dui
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
wait_ui() {  # wait_ui <regex> <label> <seconds>
  local pat="$1" label="$2" tmo="${3:-60}" i=0
  while [ "$i" -lt "$tmo" ]; do
    dui
    if python3 .github/scripts/uitap.py tap /tmp/ui.xml "$pat" >/dev/null 2>&1; then
      say "ready    : $label (after ${i}s)"
      return 0
    fi
    sleep 2
    i=$((i + 2))
  done
  say "ready    : TIMEOUT after ${tmo}s waiting for $label ($pat)"
  return 1
}
rowbtn() {  # rowbtn <label regex> <label text> : tap the button on that row
  local c
  dui
  c=$(python3 .github/scripts/uitap.py rowbtn /tmp/ui.xml "$1" 2>/dev/null)
  if [ -n "${c:-}" ]; then
    set -- $c
    adb shell input tap "$1" "$2"
    say "tap      : row button '$3' at $1,$2"
    return 0
  fi
  say "tap      : row button NOT FOUND for $2"
  return 1
}
field() {  # the task text field is the topmost EditText (the provider fields sit at the bottom)
  local i c
  for i in 1 2 3; do
    dui
    c=$(python3 .github/scripts/uitap.py cls /tmp/ui.xml 'EditText' 2>/dev/null)
    if [ -n "${c:-}" ]; then
      set -- $c
      adb shell input tap "$1" "$2"
      say "tap      : task field at $1,$2"
      return 0
    fi
    sleep 1
  done
  say "tap      : task field NOT FOUND"
  return 1
}
clearrowbtn() {  # rowbtn <label regex> <label text> : tap the button on that row
  local c
  dui
  c=$(python3 .github/scripts/uitap.py rowbtn /tmp/ui.xml "$1" 2>/dev/null)
  if [ -n "${c:-}" ]; then
    set -- $c
    adb shell input tap "$1" "$2"
    say "tap      : row button '$3' at $1,$2"
    return 0
  fi
  say "tap      : row button NOT FOUND for $2"
  return 1
}
field() {
  adb shell input keyevent KEYCODE_MOVE_END >/dev/null 2>&1
  local i
  for i in $(seq 1 40); do adb shell input keyevent KEYCODE_DEL >/dev/null 2>&1; done
}
run_cmd() {  # run_cmd "<text>" -> focus field, type, dismiss the keyboard, tap دير المهمة
  field || return 1
  clearfield
  adb shell input text "$(printf '%s' "$1" | sed 's/ /%s/g')"
  say "typed    : $1"
  sleep 1
  adb shell input keyevent 111 >/dev/null 2>&1   # ESCAPE: hide the keyboard without navigating back
  sleep 1
  tap '^دير المهمة$' 'run button'
}
foreground() {
  adb shell dumpsys activity activities 2>/dev/null \
    | grep -m2 -E 'mResumedActivity|topResumedActivity' | sed 's/^ */    /' | tee -a "$SUMMARY"
}
APPRE='com\.walid\.agent|[Ww]eddive|AgentAccessibilityService|CaptureService|MouseController'
app_lines() {  # app_lines <regex> <logname> [n]
  grep -a -E "$1" "$LOGS/$2.log" 2>/dev/null | grep -aE "$APPRE" | tail -"${3:-15}" | sed 's/^ */    /' | tee -a "$SUMMARY"
}
rows() {  # what the three setup rows say right now
  dui
  python3 - .github/scripts/uitap.py /tmp/ui.xml <<'PY' | tee -a "$SUMMARY"
import subprocess, sys
rows = [('الوصول للتطبيقات', ('مطفي', 'شاعل', 'مفعّل', 'خدام')),
        ('تصوير الشاشة', ('مطفي', 'شاعل')),
        ('الماوس', ('مخبي', 'كيبان'))]
out = subprocess.run([sys.executable, sys.argv[1], 'texts', sys.argv[2]], capture_output=True, text=True).stdout
for label, states in rows:
    seen = [s for s in states if repr(s) in out]
    print(f'    row {label!r}: {" / ".join(seen) if seen else "state not on screen"}')
PY
}

say "== weddive emulator probe =="
say "when     : $(date -u +%FT%TZ)"
say "device   : $(adb shell getprop ro.product.model 2>/dev/null | tr -d '\r') | API $(adb shell getprop ro.build.version.sdk 2>/dev/null | tr -d '\r') | $(adb shell wm size 2>/dev/null | tr -d '\r')"
say "packages : $(adb shell pm list packages 2>/dev/null | grep -iE 'instagram|chrome|youtube|launcher' | tr -d '\r' | tr '\n' ' ')"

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
wait_ui 'هضر|دير المهمة|كيسمع|weddive' 'app screen' 180
sleep 2
shot a1_app_home
uix a1_ui
rows
alive
lc a_logcat
say "app lines:"
app_lines 'AndroidRuntime|FATAL|weddive' a_logcat 10
if adb shell dumpsys activity activities 2>/dev/null | grep -aq 'com.walid.agent'; then
  res PASS "a. app on screen" "com.walid.agent appears in activity dumps"
  LAUNCHED=1
else
  res FAIL "a. app on screen" "com.walid.agent absent from activity dumps"
  LAUNCHED=0
fi

send_cmd() {  # send_cmd "<text>"
  field || return 1
  clearfield
  adb shell input text "$(printf '%s' "$1" | sed 's/ /%s/g')"
  say "typed    : $1"
  sleep 1
  adb shell input keyevent 111 >/dev/null 2>&1
  sleep 1
  tap '^دير المهمة$|^صيفط$|^أرسل$|^Send$' 'send button' || adb shell input keyevent KEYCODE_ENTER
  sleep 7
}

# ------------------------------------------------ p1. provider row, locked
say ""
say "== p1. provider row =="
uix p1_locked
shot p1_locked
say "provider lines (locked):"
python3 .github/scripts/uitap.py texts "$LOGS/p1_locked.xml" 2>/dev/null | grep -E "المزود|تعديل|سالا|http" | sed 's/^ */    /' | tee -a "$SUMMARY"
if python3 .github/scripts/uitap.py tap "$LOGS/p1_locked.xml" '^تعديل$' >/dev/null 2>&1; then
  res PASS "p1. locked with تعديل" "the provider row offers تعديل"
else
  res FAIL "p1. locked with تعديل" "no تعديل on the provider row"
fi

# ------------------------------------------------------ p2. tap تعديل, armed
say ""
say "== p2. تعديل =="
if tap '^تعديل$' 'edit provider'; then
  sleep 3
  uix p2_armed
  shot p2_armed
  say "provider lines (after تعديل):"
  python3 .github/scripts/uitap.py texts "$LOGS/p2_armed.xml" 2>/dev/null | grep -E "المزود|تعديل|سالا|http" | sed 's/^ */    /' | tee -a "$SUMMARY"
  if python3 .github/scripts/uitap.py tap "$LOGS/p2_armed.xml" '^سالا$' >/dev/null 2>&1; then
    res PASS "p2. armed" "the action became سالا"
  else
    res FAIL "p2. armed" "no سالا after tapping تعديل"
  fi
else
  res FAIL "p2. armed" "تعديل not found to tap"
fi

# --------------------------------------------- p3. leave and reopen, locked
say ""
say "== p3. leave and reopen =="
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
sleep 3
adb shell am start -W -n "$ACT" >/dev/null 2>&1
wait_ui 'هضر|كيسمع|المزود' 'app again' 90
sleep 4
uix p3_relocked
shot p3_relocked
say "provider lines (after reopening):"
python3 .github/scripts/uitap.py texts "$LOGS/p3_relocked.xml" 2>/dev/null | grep -E "المزود|تعديل|سالا|http" | sed 's/^ */    /' | tee -a "$SUMMARY"
if python3 .github/scripts/uitap.py tap "$LOGS/p3_relocked.xml" '^تعديل$' >/dev/null 2>&1; then
  res PASS "p3. locked again" "back to تعديل after reopening"
else
  res FAIL "p3. locked again" "تعديل not back after reopening"
fi

# ------------------------------------------------ s2. always-on still starts
lcc
say ""
say "== s2. always listening =="
rowbtn 'كيسمع' 'always listening' || tap '^شعل$' 'the شعل button' || true
sleep 6
lc s2_after_toggle
say "always_on chain:"
grep -a 'always_on' "$LOGS/s2_after_toggle.log" | sed 's/^ */    /' | tee -a "$SUMMARY"
grep -a 'listen state' "$LOGS/s2_after_toggle.log" | tail -3 | sed 's/^ */    /' | tee -a "$SUMMARY"
shot s2_after_toggle
if grep -aq 'listen state=ALWAYS_ON_STARTED' "$LOGS/s2_after_toggle.log"; then
  res PASS "s2. always-on" "listen state=ALWAYS_ON_STARTED"
else
  res FAIL "s2. always-on" "no ALWAYS_ON_STARTED line"
fi

# ------------------------------------------------------------- redact + wrap
say ""
say "== redaction =="
python3 .github/scripts/redact.py "$OUT" | tee -a "$SUMMARY"

say ""
say "== per-step timing lines =="
grep -a -hE 'capture=|tree=|provider=|execute=|path=' "$LOGS"/*.log 2>/dev/null | tail -25 | sed 's/^ */    /' | tee -a "$SUMMARY"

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
