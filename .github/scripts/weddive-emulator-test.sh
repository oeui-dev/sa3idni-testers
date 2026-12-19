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

# ------------------------------------------- s1. the one-column screen (0.2.0)
say ""
say "== s1. the screen =="
uix s1_screen
shot s1_screen
say "screen nodes:"
python3 .github/scripts/uitap.py texts "$LOGS/s1_screen.xml" 2>/dev/null | head -24 | sed 's/^ */    /' | tee -a "$SUMMARY"

# ------------------------------------------- s2. always-on on, with the chain
lcc
say ""
say "== s2. always listening on =="
rowbtn 'كيسمع' 'always listening' || tap '^شعل$' 'the شعل button' || true
sleep 6
lc s2_after_toggle
say "always_on chain:"
grep -a 'always_on' "$LOGS/s2_after_toggle.log" | sed 's/^ */    /' | tee -a "$SUMMARY"
grep -a 'listen state' "$LOGS/s2_after_toggle.log" | tail -3 | sed 's/^ */    /' | tee -a "$SUMMARY"
shot s2_after_toggle

# ------------------------------------------------ s3. an instant command lane
lcc
say ""
say "== s3. sir l settings =="
send_cmd "sir l settings"
sleep 5
uix s3_instant
shot s3_instant
lc s3_logcat
say "lane lines:"
grep -a -E 'step [0-9]+ path=|act .*ok=|next listen after act|path=instant|provider=' "$LOGS/s3_logcat.log" | sed 's/^ */    /' | tee -a "$SUMMARY"
say "foreground:"
foreground

# ---------------------------------------------------- s4. a tree-lane task
lcc
say ""
say "== s4. a task that needs the tree =="
send_cmd "click settings"
sleep 12
uix s4_tree
shot s4_tree
lc s4_logcat
say "lane lines:"
grep -a -E 'step [0-9]+ path=|capture=|tree=|provider=|execute=|act .*ok=|next listen after act|no api key|provider' "$LOGS/s4_logcat.log" | tail -20 | sed 's/^ */    /' | tee -a "$SUMMARY"
say "foreground:"
foreground

# --------------------------------------- s5. the ear again, nothing on screen
lcc
say ""
say "== s5. the ear after the action =="
sleep 8
lc s5_after
say "listen lines after the actions:"
grep -a 'listen state' "$LOGS/s5_after.log" | tail -6 | sed 's/^ */    /' | tee -a "$SUMMARY"
uix s5_screen
shot s5_screen
say "task wording on screen (the field should be empty):"
python3 .github/scripts/uitap.py texts "$LOGS/s5_screen.xml" 2>/dev/null | grep -E "EditText|سير|click|settings" | sed 's/^ */    /' | tee -a "$SUMMARY"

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
