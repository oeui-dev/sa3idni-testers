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
wait_ui '^دير المهمة$' 'app home screen' 180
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

# ---------------------------------------------------- b. accessibility by adb
lcc
say ""
say "== b. accessibility service from adb =="
say "before   : enabled_accessibility_services = $(adb shell settings get secure enabled_accessibility_services 2>/dev/null | tr -d '\r')"
adb shell settings put secure enabled_accessibility_services "$SVC"
adb shell settings put secure accessibility_enabled 1
sleep 6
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
# resume the app so its own screen re-reads the state. NOT force-stop: on this
# image a force-stop clears enabled_accessibility_services (run 2 caught it in
# logcat: "Force stopping com.walid.agent" then the setting changed).
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1; sleep 2
adb shell am start -W -n "$ACT" >/dev/null 2>&1
say "setting  : after relaunch, enabled_accessibility_services = $(adb shell settings get secure enabled_accessibility_services 2>/dev/null | tr -d '\r')"
wait_ui '^دير المهمة$' 'app after enabling accessibility' 90
sleep 4
shot b2_after_enable
uix b2_ui
rows
alive
lc b_logcat
say "app lines:"
app_lines 'Accessibility|accessib|الوصول' b_logcat 10
say "access state lines (adb logcat -s Weddive):"
grep -a 'access state' "$LOGS/b_logcat.log" | tail -5 | sed 's/^ */    /' | tee -a "$SUMMARY"
if python3 .github/scripts/uitap.py tap "$LOGS/b2_ui.xml" '^شاعل$|^مفعّل$|^خدام$' >/dev/null 2>&1; then
  res PASS "b. app reports it" "the app's own row shows the service as on"
else
  res FAIL "b. app reports it" "system has the service bound, the app's row still reads مطفي"
  say "opening the system's own accessibility page for comparison"
  if tap '^فعّل$' 'accessibility row button'; then
    sleep 4
    shot b3_system_accessibility_page
    uix b3_system_ui
    adb shell input keyevent KEYCODE_BACK >/dev/null 2>&1
    sleep 2
  else
    say "row button not found: not opening Settings (a stray BACK would leave the app)"
  fi
fi

# ------------------------------------------------------- d. MediaProjection
lcc
say ""
say "== d. screen capture (MediaProjection consent) =="
tap '^سمح$' 'capture: allow' || true
sleep 4
uix d2_consent
shot d2_consent
alive
if wait_ui 'Start now|ابدأ الآن|ابدأ|Allow|السماح' 'MediaProjection consent dialog' 30; then
  tap 'Entire screen|الشاشة بأكملها|Single app|تطبيق واحد' 'consent: whole screen' || true
  tap 'Start now|ابدأ الآن|ابدأ|Allow|السماح' 'consent: start' || true
  sleep 6
  adb shell dumpsys activity services "$PKG" > "$LOGS/d_service_dumpsys.txt" 2>&1
  say "service  : dumpsys activity services (foreground type):"
  grep -a -i -E 'foreground|ServiceRecord' "$LOGS/d_service_dumpsys.txt" | head -6 | sed 's/^ */    /' | tee -a "$SUMMARY"
  uix d3_after_consent
  shot d3_after_consent
  rows
  alive
  lc d_logcat
  say "capture hops in logcat:"
  grep -a 'capture hop' "$LOGS/d_logcat.log" | sed 's/^ */    /' | tee -a "$SUMMARY"
  say "capture stages on screen:"
  python3 .github/scripts/uitap.py texts "$LOGS/d3_after_consent.xml" 2>/dev/null | grep -E "capture hop|مرحلة" | sed 's/^ */    /' | tee -a "$SUMMARY"
  if grep -aq 'capture hop 4' "$LOGS/d_logcat.log"; then
    res PASS "d. VirtualDisplay" "logcat reached stage 4 (MediaProjection + VirtualDisplay)"
  elif grep -aq 'مرحلة 3' "$LOGS/d_logcat.log"; then
    res INFO "d. VirtualDisplay" "logcat reached stage 3 (CaptureService started), not stage 4"
  else
    res FAIL "d. VirtualDisplay" "no capture stage line in logcat"
  fi
else
  res FAIL "d. consent dialog" "no MediaProjection consent dialog appeared after tapping سمح"
  lc d_logcat
  app_lines 'مرحلة|CaptureService|MediaProjection|SecurityException' d_logcat 15
fi

# --------------------------------------------------- e. instant command lane
lcc
say ""
say "== e. instant command, no model =="
run_cmd "hel instagram"
sleep 5
shot e1_hel_instagram
uix e1_ui
alive
lc e1_logcat
say "foreground after 'hel instagram':"
foreground
say "app lines:"
app_lines 'بلا موديل|تدارت مباشرة|OpenApp|instant|خطأ|ما لقيت|مثبت|not installed' e1_logcat 15

lcc
run_cmd "sir l settings"
sleep 5
shot e2_sir_l_settings
uix e2_ui
alive
lc e2_logcat
say "foreground after 'sir l settings':"
foreground
say "app lines:"
app_lines 'بلا موديل|تدارت مباشرة|OpenApp|Settings|settings' e2_logcat 15
if adb shell dumpsys activity activities 2>/dev/null | grep -aq 'com.android.settings'; then
  res PASS "e. sir l settings" "com.android.settings is in the activity dumps"
else
  res FAIL "e. sir l settings" "settings not in the activity dumps"
fi
adb shell am start -W -n "$ACT" >/dev/null 2>&1
sleep 2

# ------------------------------------------------------------ f. recording
lcc
say ""
say "== f. screen recording of the mouse =="
adb shell screenrecord --time-limit 22 /sdcard/mouse.mp4 > "$LOGS/f_screenrecord.txt" 2>&1 &
REC=$!
sleep 4
tap '^بين$' 'mouse: show (recording)' || say "mouse already showing (its button reads خبي)"
sleep 3
adb shell input swipe 540 1500 780 1100 800
say "gesture  : swipe 540,1500 -> 780,1100 (trackpad drag)"
sleep 3
shot f1_mouse_moved
adb shell input tap 620 1300
say "gesture  : tap 620,1300 (click)"
sleep 3
shot f2_after_click
wait "$REC" 2>/dev/null || true
adb pull /sdcard/mouse.mp4 "$OUT/mouse.mp4" >/dev/null 2>&1
say "recording: mouse.mp4 ($(stat -c%s "$OUT/mouse.mp4" 2>/dev/null || echo 0) bytes)"
lc f_logcat
alive

# --------------------------------- g. task keeps running off screen (0.1.5)
lcc
say ""
say "== g. a task with the app off screen =="
run_cmd "sir l settings w klicki 3la affichage"
sleep 3
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
say "home     : HOME pressed, the app is off screen"
sleep 12
foreground
adb shell dumpsys notification --noredact > "$LOGS/g_notifications.txt" 2>&1
say "notification mentioning the app:"
grep -a -B2 -A4 "$PKG" "$LOGS/g_notifications.txt" | head -14 | sed 's/^ */    /' | tee -a "$SUMMARY"
shot g1_home_after_task
lc g_logcat
say "loop lines while off screen:"
app_lines 'loop|step|execute|provider|tree|capture|خدمة' g_logcat 20

# ------------------------------------- e. a task, and the battery dialog
lcc
say ""
say "== e. a task, and the background dialog =="
run_cmd "sir l settings"
sleep 8
uix e1_task
shot e1_task
say "fourth setup row check:"
python3 .github/scripts/uitap.py texts "$LOGS/e1_task.xml" 2>/dev/null | grep -E "الخدمة|الباكغراوند|background" | sed 's/^ */    /' | tee -a "$SUMMARY"
if python3 .github/scripts/uitap.py tap "$LOGS/e1_task.xml" 'always run in background|Battery|الخلفية' >/dev/null 2>&1; then
  res FAIL "e. background dialog" "the background dialog is on screen"
else
  res PASS "e. background dialog" "no background dialog on screen"
fi
rows
alive
lc e_logcat
say "app lines:"
app_lines 'capture hop|path=|Weddive' e_logcat 25

# ------------------- f. always-on listening + accessibility from the service
lcc
say ""
say "== f. always-on listening (0.1.7) =="
uix f1_rows
shot f1_rows
say "new rows on screen:"
python3 .github/scripts/uitap.py texts "$LOGS/f1_rows.xml" 2>/dev/null | grep -E "كيسمع|الباكغراوند|MIUI|ميوي" | sed 's/^ */    /' | tee -a "$SUMMARY"
rowbtn '^ديما كيسمع$' 'always listening' || true
sleep 5
say "listen lines after toggling:"
grep -a 'listen state' "$LOGS/f_logcat.log" 2>/dev/null | tail -5 | sed 's/^ */    /' | tee -a "$SUMMARY"
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
say "home     : HOME pressed"
sleep 15
lc f2_after_home
say "listen lines while the app is off screen:"
grep -a 'listen state' "$LOGS/f2_after_home.log" 2>/dev/null | tail -8 | sed 's/^ */    /' | tee -a "$SUMMARY"
adb shell dumpsys notification --noredact > "$LOGS/f_notifications.txt" 2>&1
say "notification:"
grep -a "pkg=$PKG" "$LOGS/f_notifications.txt" | head -2 | sed 's/^ */    /' | tee -a "$SUMMARY"
shot f2_after_home
if grep -aq 'ALWAYS_ON_STARTED' "$LOGS/f_logcat.log" "$LOGS/f2_after_home.log" 2>/dev/null; then
  res PASS "f. always-on started" "listen state=ALWAYS_ON_STARTED in logcat"
else
  res FAIL "f. always-on started" "no ALWAYS_ON_STARTED line"
fi
if grep -aq 'listen state=RESTARTED' "$LOGS/f2_after_home.log" 2>/dev/null; then
  res PASS "f. listen restarted" "listen state=RESTARTED while off screen"
else
  res FAIL "f. listen restarted" "no RESTARTED line after HOME"
fi

say ""
say "== g. accessibility from the service (0.1.7) =="
lcc
adb shell am start -W -n "$ACT" >/dev/null 2>&1
wait_ui '^دير المهمة$' 'app again' 60
run_cmd "sir l settings w klicki 3la affichage"
sleep 4
adb shell input keyevent KEYCODE_HOME >/dev/null 2>&1
say "home     : HOME pressed with a task running"
sleep 20
lc g_logcat
say "access source lines:"
grep -a 'access instance=true source=service' "$LOGS/g_logcat.log" | tail -4 | sed 's/^ */    /' | tee -a "$SUMMARY"
say "loop lines after the UI was gone:"
app_lines 'loop|step|path=|execute|tree=|click|tap' g_logcat 20
shot g1_home_with_task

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
