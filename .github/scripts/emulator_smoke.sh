#!/usr/bin/env bash
# Usage: emulator_smoke.sh <apk> <samples dir> <log dir>
#
# Release-APK smoke test on an emulator:
#   1. fresh launch: splash -> onboarding -> Home, cold relaunch
#   2. every sample format opened through the app's Import (system picker)
#      and checked on screen: PDF pages, the spreadsheet grid (column
#      letters + sheet tabs + cell text), slides ("Slide 1 / N"), Word/text
#   3. every format opened from outside: ACTION_VIEW (cold and warm start)
#      and one ACTION_SEND, with a content:// URI like a file manager or
#      WhatsApp gives, plus a check that the app is offered for the type
#   4. a pass over the other screens (Documents, Scan, AI, Settings, Ads
#      settings, PDF tools, dark theme, AI summary)
#   4b. imported files still listed after am force-stop + relaunch
#   4e. a note added to a PDF shows at once and is kept after a restart
#   4c. v1.0.12 screens: Scan bill to Excel, the file converter (Word -> PDF
#      and PDF -> PowerPoint on the device), Privacy Policy, Terms
#   5. dark mode on a fresh install (splash + onboarding)
# Full-screen test ads that cover the app are closed like a user would.
# Results: $LOG/results.txt (one line per check); exits 1 when any
# required check failed or the app process died.
set -u
set -f  # no globbing: marker regexes are word-split
APK=$1; SAMPLES=$2; LOG=$3
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=com.docuai.docu_ai
mkdir -p "$LOG"
RES="$LOG/results.txt"; : > "$RES"
fail=0

result() {  # <name> <PASS|FAIL|INFO> [detail]  (FAIL is fatal)
  echo "$1 $2 ${3:-}" | tee -a "$RES"
  [ "$2" = FAIL ] && fail=1
  return 0
}

crashlines() {
  adb logcat -d -v threadtime > "$LOG/logcat-$1.txt" 2>/dev/null
  echo "::group::crash / error lines ($1)"
  grep -E "AndroidRuntime|FATAL|DEBUG +:|libc +:|E/flutter|I/flutter|DocuAI|$PKG" "$LOG/logcat-$1.txt" \
    | grep -vE "chatty|ActivityManager: +Proc|uiautomator" | tail -n 150
  echo "::endgroup::"
}

pid() { adb shell pidof $PKG 2>/dev/null | tr -d '\r'; }

alive() {  # <step>
  local p; p=$(pid)
  if [ -z "$p" ] && ! adb logcat -d 2>/dev/null | grep -q "Process: $PKG," \
     && adb logcat -d 2>/dev/null | grep -qE "Killing [0-9]+:$PKG/.*dying proc"; then
    # Not a DocuAI crash: the emulator's Google Play services process died
    # and Android took down every app bound to one of its providers. Start
    # DocuAI again and carry on; a real crash still fails below.
    echo "STEP $1: killed by the system with Play services, relaunching"
    result "alive:$1" INFO "killed with Play services (not an app crash)"
    adb logcat -c 2>/dev/null || true
    adb shell am start -W -n $PKG/.MainActivity >/dev/null 2>&1
    sleep 8; p=$(pid)
  fi
  if [ -z "$p" ]; then
    echo "::error::STEP $1: app process is NOT running (crashed)"
    crashlines "$1"
    result "alive:$1" FAIL "process died"
    return 1
  fi
  echo "STEP $1: alive (pid $p)"
  return 0
}

dump() {  # <name> -> $LOG/<name>.xml
  rm -f "$LOG/$1.xml"
  for _ in 1 2 3; do
    # /data/local/tmp, not /sdcard: a ui.xml in shared storage shows up
    # in the picker's Recent files.
    adb shell uiautomator dump /data/local/tmp/ui.xml >/dev/null 2>&1 \
      && adb pull /data/local/tmp/ui.xml "$LOG/$1.xml" >/dev/null 2>&1 && return 0
    sleep 1
  done
  return 1
}
has() { python3 "$HERE/uifind.py" "$LOG/$1.xml" "$2" >/dev/null 2>&1; }
labels() { python3 "$HERE/uifind.py" "$LOG/$1.xml" . --all 2>/dev/null | sort -u | head -n "${2:-50}"; }
snap() { adb exec-out screencap -p > "$LOG/$1.png" 2>/dev/null; }
shot() { snap "$1"; dump "$1"; echo "UI text ($1):"; labels "$1" | sed 's/^/    /'; }

# Tap the first node whose text or content-desc matches $1 (regex).
tap() {
  dump ui-tap
  local b
  if b=$(python3 "$HERE/uifind.py" "$LOG/ui-tap.xml" "$1"); then
    echo "tap '$1' at $b"; adb shell input tap $b; return 0
  fi
  echo "no node matching '$1'"; return 1
}

# A full-screen test ad (interstitial / app open) covering the app: close it.
AD_CLOSE='^(Interstitial close button|Close|Close ad|Close Ad|Continue to app|Skip video|Skip Ad)$'
dismiss_ads() {
  for _ in 1 2 3; do
    dump ad || return 0
    has ad 'Test Ad|test ad' || return 0
    local b
    b=$(python3 "$HERE/uifind.py" "$LOG/ad.xml" "$AD_CLOSE") || return 0
    echo "closing full-screen ad at $b"; adb shell input tap $b
    echo "ad closed" >> "$LOG/ads-closed.txt"
    sleep 3
  done
}

# Back to Home (tab 1). Never presses Back on Home itself.
go_home() {
  for _ in 1 2 3 4 5; do
    if [ -z "$(pid)" ]; then adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 10; fi
    dismiss_ads
    dump nav
    if has nav 'Tab 1 of 5'; then
      python3 "$HERE/uifind.py" "$LOG/nav.xml" '^Home.*Tab 1 of 5' >/dev/null \
        && adb shell input tap $(python3 "$HERE/uifind.py" "$LOG/nav.xml" '^Home.*Tab 1 of 5')
      sleep 1; return 0
    fi
    adb shell input keyevent 4; sleep 2
  done
  adb shell am start -n $PKG/.MainActivity >/dev/null; sleep 8
}

# What must be on screen once each sample is open (all regexes must match).
markers() {  # regexes, no spaces (they are word-split)
  case $1 in
    sample.pdf)            echo 'Page.1.of.3' ;;
    sample-compressed.pdf) echo 'Page.1.of.2' ;;
    sample.xlsx)           echo '^A$|^B$|^C$' '^Data$' '^Summary$' '^Item.1$' ;;
    sample.csv)            echo '^A$|^B$' '^Karachi$' ;;
    sample.xls)            echo '^A$|^B$' '^Legacy$' '^North$' ;;
    sample.pptx)           echo 'Slide.1./.2' ;;
    sample.ppt)            echo 'Slide.1./.19' ;;
    sample.docx)           echo 'DocuAI.Word.sample' ;;
    sample.doc)            echo 'I.am.a.test.document' ;;
    sample.txt)            echo 'Plain.text.sample' ;;
  esac
}
mime_of() {
  case $1 in
    *.pdf)  echo application/pdf ;;
    *.docx) echo application/vnd.openxmlformats-officedocument.wordprocessingml.document ;;
    *.doc)  echo application/msword ;;
    *.xlsx) echo application/vnd.openxmlformats-officedocument.spreadsheetml.sheet ;;
    *.xls)  echo application/vnd.ms-excel ;;
    *.csv)  echo text/csv ;;
    *.pptx) echo application/vnd.openxmlformats-officedocument.presentationml.presentation ;;
    *.ppt)  echo application/vnd.ms-powerpoint ;;
    *.txt)  echo text/plain ;;
  esac
}
FILES="sample.pdf sample-compressed.pdf sample.docx sample.doc sample.xlsx sample.csv sample.xls sample.pptx sample.ppt sample.txt"

# Waits up to ~30 s for <file> to be open and rendered; 0 when it is.
wait_open() {  # <file> <shot name>
  local f=$1 name=$2 ok
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 3
    [ -z "$(pid)" ] && { alive "$name"; return 1; }
    dismiss_ads
    dump "$name" || continue
    ok=1
    for m in $(markers "$f"); do has "$name" "$m" || ok=0; done
    if [ $ok = 1 ]; then
      sleep 2; shot "$name"   # settled screenshot of the rendered file
      return 0
    fi
  done
  shot "$name"
  return 1
}

rescan() {
  adb shell content call --method scan_volume --uri content://media --arg external_primary >/dev/null 2>&1
  for f in "$@"; do
    adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d "file:///sdcard/Download/$f" >/dev/null 2>&1
  done
  sleep 2
}

adb logcat -c
for k in window_animation_scale transition_animation_scale animator_duration_scale; do adb shell settings put global $k 1 >/dev/null 2>&1; done
adb install -r "$APK" || { echo "::error::install failed"; exit 1; }
SDK=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
echo "API level $SDK"; result "api" INFO "$SDK"
adb shell wm size

# ---------------------------------------------------------------- 1. launch
# Let a freshly booted emulator's Play services finish starting first.
for _ in $(seq 1 20); do adb shell pidof com.google.android.gms.persistent >/dev/null 2>&1 && break; sleep 3; done
sleep 20
adb shell am start -n $PKG/.MainActivity
for k in 01 02 03 04 05 06 07 08 09 10 11 12; do sleep 0.4; snap 00-splash-$k; done
sleep 4;  alive launch-10s && shot 01-onboarding-1
sleep 16; alive launch-30s
# v1.0.16: the first launch shows an app-open ad on the splash and an
# interstitial during onboarding (the page turns after it is closed), so
# close any full-screen ad before each onboarding tap.
ob_tap() {  # <regex>
  dismiss_ads
  tap "$1" && return 0
  sleep 2; dismiss_ads; tap "$1"
}
ads_before=$(wc -l < "$LOG/ads-closed.txt" 2>/dev/null || echo 0)
ob_tap '^Next$' && sleep 2.5; dismiss_ads; alive onboarding-2 && shot 02-onboarding-2
ob_tap '^Next$' && sleep 2.5; dismiss_ads; alive onboarding-3 && shot 03-onboarding-3
ob_tap '^Get started$' || { ob_tap '^Skip$' || true; }
# Waits up to ~30 s for Home (closing an app-open ad that may come first).
# When the emulator's Play services takes the app down with it, alive()
# starts DocuAI again: keep waiting for Home instead of failing (a real
# crash still fails in alive()).
wait_home() {  # <shot name>
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    sleep 3
    if [ -z "$(pid)" ]; then alive "$1" || return 1; continue; fi
    dismiss_ads
    dump "$1" || continue
    has "$1" 'Tab 1 of 5' && ! has "$1" "$AD_CLOSE" && { sleep 1; shot "$1"; return 0; }
  done
  shot "$1"; return 1
}
sleep 3; alive home
wait_home 04-home && result "screen:home" PASS || result "screen:home" FAIL "Home not visible"
ads_first=$(( $(wc -l < "$LOG/ads-closed.txt" 2>/dev/null || echo 0) - ads_before ))
result "ads:first-launch" INFO "full-screen ads closed during splash/onboarding: $ads_first"

adb shell am force-stop $PKG
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 4; alive relaunch
if wait_home 05-relaunch-home; then
  result "screen:relaunch-home" PASS
elif [ -n "$(pid)" ]; then
  # Alive but Home not seen (emulator GPU "ColorBuffer" hiccups can leave a
  # blank frame after a Play services kill): one clean cold start more.
  result "relaunch-retry" INFO "Home not seen on first relaunch, cold-starting again"
  adb shell am force-stop $PKG
  adb shell am start -W -n $PKG/.MainActivity >/dev/null
  sleep 4; alive relaunch-2
  wait_home 05b-relaunch-home && result "screen:relaunch-home" PASS \
    || result "screen:relaunch-home" FAIL "Home not visible after relaunch"
else
  result "screen:relaunch-home" FAIL "Home not visible after relaunch"
fi

# ------------------------------------------- 2. open each format via Import
n=0
for f in $FILES; do
  n=$((n + 1)); tag=$(printf '1%02d' $n)
  go_home
  adb shell 'rm -f /sdcard/Download/sample*' >/dev/null 2>&1
  adb push "$SAMPLES/$f" "/sdcard/Download/$f" >/dev/null
  rescan "$f"
  opened=0
  if tap '^Import'; then
    sleep 4
    # Pick the file in the system picker (DocumentsUI). The first tap can
    # land while the list is still loading: tap again while it is showing.
    for _ in 1 2 3 4; do
      dump picker
      grep -q 'package="com[.a-z]*documentsui"' "$LOG/picker.xml" 2>/dev/null || break
      if ! tap "^$f\$"; then
        tap 'Show roots' && sleep 2
        tap '^Downloads?$' && sleep 3
        tap "^$f\$" || true
      fi
      sleep 4
    done
    wait_open "$f" "$tag-picker-$f" && opened=1
  fi
  [ $opened = 1 ] && result "picker:$f" PASS "opened=1" || result "picker:$f" FAIL "opened=0"
done

# --------------------------- 3. open each format from another app (intents)
go_home
for f in $FILES; do adb push "$SAMPLES/$f" "/sdcard/Download/$f" >/dev/null; done
rescan $FILES
n=0
for f in $FILES; do
  n=$((n + 1)); tag=$(printf '2%02d' $n)
  mime=$(mime_of "$f")
  id=$(adb shell "content query --uri content://media/external/file --projection _id --where \"_display_name='$f'\"" \
        | tr -d '\r' | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | tail -n1)
  if [ -z "$id" ]; then result "intent:$f" FAIL "not in MediaStore"; continue; fi
  uri="content://media/external/file/$id"
  # Is DocuAI offered in "Open with" for this type?
  if adb shell cmd package query-activities --brief -a android.intent.action.VIEW -d "$uri" -t "$mime" 2>/dev/null | grep -q "$PKG"; then
    result "openwith:$f" PASS "listed for $mime"
  else
    result "openwith:$f" FAIL "not listed for $mime"
  fi
  # Odd files cold (app not running), even files warm (app on screen).
  if [ $((n % 2)) = 1 ]; then adb shell am force-stop $PKG; mode=cold; else go_home; mode=warm; fi
  adb shell am start -W -a android.intent.action.VIEW -d "$uri" -t "$mime" \
     --grant-read-uri-permission -n $PKG/.MainActivity >/dev/null 2>&1
  if wait_open "$f" "$tag-view-$mode-$f"; then
    result "intent-view-$mode:$f" PASS "opened=1"
  else
    result "intent-view-$mode:$f" FAIL "opened=0"
  fi
done
# Share sheet ("Send to DocuAI") with one spreadsheet, app running.
go_home
id=$(adb shell "content query --uri content://media/external/file --projection _id --where \"_display_name='sample.xlsx'\"" \
      | tr -d '\r' | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | tail -n1)
# A real share sheet (startActivity) copies EXTRA_STREAM into the intent's
# ClipData, which is what carries the read grant; "am start" does not, so
# -d gives the grant for the same URI here.
adb shell am start -W -a android.intent.action.SEND -t "$(mime_of sample.xlsx)" \
   --eu android.intent.extra.STREAM "content://media/external/file/$id" \
   -d "content://media/external/file/$id" \
   --grant-read-uri-permission -n $PKG/.MainActivity >/dev/null 2>&1
wait_open sample.xlsx 299-send-sample.xlsx && result "intent-send:sample.xlsx" PASS "opened=1" \
  || result "intent-send:sample.xlsx" FAIL "opened=0"

# ------------------------------------------------- 4. the rest of the app
go_home
tap '(Documents|Files).*Tab 2 of 5'; sleep 3; shot 30-documents
has 30-documents '^Sheets$' && has 30-documents 'sample' && result "screen:documents" PASS \
  || result "screen:documents" FAIL "filters or files missing"
tap 'Sheets'; sleep 2; shot 30b-documents-sheets
has 30b-documents-sheets 'sample.xlsx' && result "screen:documents-filter-sheets" PASS \
  || result "screen:documents-filter-sheets" FAIL "xlsx not under Sheets"
tap 'Scan.*Tab 3 of 5'; sleep 3; alive scan-tab && shot 31-scan
has 31-scan 'Scan' && result "screen:scan" PASS || result "screen:scan" FAIL
tap 'AI.*Tab 4 of 5'; sleep 3; shot 32-ai
has 32-ai 'Chat with a document' && result "screen:ai" PASS || result "screen:ai" FAIL
tap 'Settings.*Tab 5 of 5'; sleep 3; shot 33-settings
has 33-settings 'Ads settings' && result "screen:settings" PASS || result "screen:settings" FAIL
tap '^Ads settings'; sleep 3; alive ads-settings && shot 34-ads-settings
has 34-ads-settings 'Show ads' && result "screen:ads-settings" PASS || result "screen:ads-settings" FAIL
adb shell input keyevent 4; sleep 2
if tap '^Dark$'; then
  sleep 3; alive dark-theme && shot 35-settings-dark && result "screen:dark-theme" PASS
  tap '^System$'; sleep 2
else
  result "screen:dark-theme" FAIL "no Dark option"
fi
go_home
if tap '^PDF tools'; then
  sleep 3; shot 36-tools
  has 36-tools 'Merge PDFs' && result "screen:pdf-tools" PASS || result "screen:pdf-tools" FAIL
else
  adb shell input swipe 160 500 160 200 300; sleep 1
  if tap '^PDF tools'; then
    sleep 3; shot 36-tools
    has 36-tools 'Merge PDFs' && result "screen:pdf-tools" PASS || result "screen:pdf-tools" FAIL
  else
    result "screen:pdf-tools" INFO "button not reached"
  fi
fi
# AI summary of the PDF (Groq over the network; reported, not fatal)
go_home
tap 'AI.*Tab 4 of 5'; sleep 3
if tap '^Summarize'; then
  sleep 3; tap 'sample.pdf' || tap 'sample'
  sleep 25; dismiss_ads; alive summary && shot 37-summary
  if has 37-summary "Couldn't summarize|No internet|limit"; then result "ai:summary" INFO "AI error shown"
  elif has 37-summary 'Summary'; then result "ai:summary" PASS
  else result "ai:summary" INFO "unclear"; fi
else
  result "ai:summary" INFO "Summarize not reached"
fi

# ------------------------- 4b. imports survive force-stop + relaunch (v1.0.12)
# Taps $1 (regex); when it is not on screen, scrolls the page up and tries
# again (a few times).
# Scroll inside the largest scrollable area (a swipe that starts on the
# bottom bar or the banner ad does nothing on the small 320x640 AVD).
scroll_up() {
  local sw
  dump ui-scroll
  if sw=$(python3 "$HERE/uiscroll.py" "$LOG/ui-scroll.xml"); then
    adb shell input swipe $sw 500
  else
    adb shell input swipe 80 420 80 160 500
  fi
  sleep 1
}
# Scroll the page back to its top.
scroll_top() {
  local sw
  for _ in 1 2 3 4 5; do
    dump ui-scroll
    if sw=$(python3 "$HERE/uiscroll.py" "$LOG/ui-scroll.xml"); then
      # uiscroll.py prints "x y1 x y2" for an upward swipe: swap the ends.
      set -- $sw
      adb shell input swipe $1 $4 $3 $2 300
    else
      adb shell input swipe 80 160 80 420 300
    fi
    sleep 1
  done
}
tap_scroll() {
  for _ in 1 2 3 4 5 6 7 8; do
    tap "$1" && return 0
    scroll_up
  done
  return 1
}
go_home
adb shell am force-stop $PKG
adb shell am start -W -n $PKG/.MainActivity >/dev/null
sleep 4; alive persist-relaunch
wait_home 40-persist-home || true
tap '(Documents|Files).*Tab 2 of 5'; sleep 3; shot 41-persist-documents
# The list is longer than the screen: scroll through it and collect labels.
cp "$LOG/41-persist-documents.xml" "$LOG/41-all.xml" 2>/dev/null || true
for k in 1 2 3 4 5 6; do
  scroll_up; dump "41-scroll-$k" && cat "$LOG/41-scroll-$k.xml" >> "$LOG/41-all.xml"
done
missing=""
for f in sample.pdf sample.xlsx sample.docx; do has 41-all "^$f" || missing="$missing $f"; done
if [ -n "$missing" ]; then
  # Small screen: narrow the list with the type chips instead.
  still=""
  for pair in "sample.pdf:^PDF$" "sample.docx:^Word$" "sample.xlsx:^Sheets$"; do
    f=${pair%%:*}; chip=${pair#*:}
    case " $missing " in *" $f "*) ;; *) continue;; esac
    if tap "$chip"; then sleep 2; dump "41-chip-$f"; has "41-chip-$f" "^$f" || still="$still $f"; else still="$still $f"; fi
  done
  tap '^All$'; sleep 1
  missing="$still"
fi
if [ -z "$missing" ]; then
  result "persist:after-force-stop" PASS "imported files still listed"
else
  # Not on the first screen: search the list for them.
  still="$missing"
  if tap 'Search'; then
    adb shell input text sample; sleep 2; adb shell input keyevent 111; sleep 1
    dump 41b-search; still=""
    for f in $missing; do has 41b-search "^$f" || still="$still $f"; done
  fi
  [ -z "$still" ] && result "persist:after-force-stop" PASS "found by search" \
    || result "persist:after-force-stop" FAIL "missing after relaunch:$still"
fi
go_home
dump 42-home-recent
has 42-home-recent '^Recent files' && result "screen:home-recent-files" PASS \
  || { scroll_up; dump 42-home-recent;
       has 42-home-recent '^Recent files' && result "screen:home-recent-files" PASS \
         || result "screen:home-recent-files" INFO "section not seen"; }

# --------------------------------------------- 4c. new screens (v1.0.12)
# Scan bill to Excel (Home quick action).
go_home
if tap_scroll '^Bill to Excel'; then
  sleep 3; alive bill-scan && shot 43-bill-scan
  has 43-bill-scan 'Scan bill to Excel' && has 43-bill-scan 'Scan with camera' \
    && result "screen:bill-scan" PASS || result "screen:bill-scan" FAIL "screen content missing"
  # Manual entry -> Excel file -> preview (no camera on the emulator).
  if tap '^Type it in instead'; then
    sleep 2; alive bill-edit && shot 44-bill-edit
    has 44-bill-edit 'Check the bill' && result "screen:bill-edit" PASS || result "screen:bill-edit" FAIL
  fi
else
  result "screen:bill-scan" FAIL "Bill to Excel not found on Home"
fi
alive after-bill

# File converter (Home quick action): Word -> PDF on the device.
go_home
if tap_scroll '^Convert, '; then
  sleep 3; alive converter && shot 45-converter
  has 45-converter 'Convert files' && result "screen:converter" PASS || result "screen:converter" FAIL
  if tap '^Choose from Documents'; then
    sleep 2; shot 46-converter-pick
    if tap_scroll '^sample\.docx'; then
      sleep 2; dismiss_ads; shot 47-converter-target
      tap '^PDF' >/dev/null 2>&1 || true; sleep 1
      # The format note can push the button below the fold on the small AVD.
      if tap_scroll '^Convert to PDF'; then
        conv=0
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          sleep 3; dismiss_ads; [ -z "$(pid)" ] && break
          dump 48-converter-done; has 48-converter-done 'Save to device' && { conv=1; break; }
          # The "Save or share" step sits below the fold on the small AVD.
          scroll_up; dump 48-converter-done; has 48-converter-done 'Save to device' && { conv=1; break; }
        done
        alive convert-word-pdf && shot 48-converter-done
        [ $conv = 1 ] && result "convert:docx-to-pdf" PASS || result "convert:docx-to-pdf" FAIL "no result"
      else
        result "convert:docx-to-pdf" FAIL "Convert button not found"
      fi
    else
      result "convert:docx-to-pdf" FAIL "sample.docx not offered"
    fi
  fi
else
  result "screen:converter" FAIL "Convert not found on Home"
fi

# v1.0.14: Excel -> PDF and PowerPoint -> PDF keep the formatting (the new
# layout engines run on the device; a crash fails, a missing result is
# reported).
for src in sample.xlsx sample.pptx; do
  go_home
  tap_scroll '^Convert, ' || { result "convert:$src-to-pdf" INFO "Convert not found"; continue; }
  sleep 3
  tap '^Choose from Documents' || { result "convert:$src-to-pdf" INFO "picker not found"; continue; }
  sleep 2
  if tap_scroll "^${src//./\\.}"; then
    sleep 2; dismiss_ads
    tap '^PDF' >/dev/null 2>&1 || true; sleep 1
    if tap_scroll '^Convert to PDF'; then
      conv=0
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        sleep 3; dismiss_ads; [ -z "$(pid)" ] && break
        dump "48b-$src-done"; has "48b-$src-done" 'Save to device' && { conv=1; break; }
        scroll_up; dump "48b-$src-done"; has "48b-$src-done" 'Save to device' && { conv=1; break; }
      done
      alive "convert-$src-pdf" && shot "48b-$src-done"
      [ $conv = 1 ] && result "convert:$src-to-pdf" PASS || result "convert:$src-to-pdf" INFO "no result seen"
    else
      result "convert:$src-to-pdf" INFO "Convert button not found"
    fi
  else
    result "convert:$src-to-pdf" INFO "$src not offered"
  fi
done

# Tools: the new cards, and PDF -> PowerPoint (pages rendered as slides).
# Home keeps its scroll position from the converter runs above: scroll back
# to the top first so the PDF tools button is not tapped under the app bar.
go_home
scroll_top
if tap_scroll '^PDF tools'; then
  sleep 3; dismiss_ads
  dump 49a-tools
  if ! has 49a-tools 'Merge PDFs'; then
    go_home; scroll_top; tap_scroll '^PDF tools' >/dev/null; sleep 3; dismiss_ads
  fi
  if tap_scroll '^PDF to PowerPoint'; then
    sleep 3; alive pdf-to-ppt && shot 49-pdf-to-ppt
    result "screen:tools-converters" PASS
    if tap '^Choose from Documents'; then
      sleep 2
      if tap_scroll '^sample\.pdf'; then
        sleep 2
        if tap_scroll '^Convert to PowerPoint'; then
          # Rendering each page as a slide picture takes a while on the small
          # AVD; the result card ("4 Save or share" / "Save to device") lands
          # below the fold, so scroll down as the other converters do.
          conv=0
          for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
            sleep 3; dismiss_ads; [ -z "$(pid)" ] && break
            dump 50-pdf-to-ppt-done; has 50-pdf-to-ppt-done 'Save to device|Save or share' && { conv=1; break; }
            scroll_up; dump 50-pdf-to-ppt-done; has 50-pdf-to-ppt-done 'Save to device|Save or share' && { conv=1; break; }
          done
          alive convert-pdf-pptx && shot 50-pdf-to-ppt-done
          [ $conv = 1 ] && result "convert:pdf-to-pptx" PASS || result "convert:pdf-to-pptx" FAIL "no result"
        else
          result "convert:pdf-to-pptx" FAIL "Convert to PowerPoint button not found"
        fi
      else
        result "convert:pdf-to-pptx" FAIL "sample.pdf not offered"
      fi
    fi
  else
    result "screen:tools-converters" FAIL "converter cards not found in Tools"
  fi
fi

# Settings -> Privacy Policy and Terms & Conditions.
go_home
tap 'Settings.*Tab 5 of 5'; sleep 3
if tap_scroll '^Privacy Policy'; then
  sleep 3; alive privacy && shot 51-privacy
  has 51-privacy 'Privacy Policy' && result "screen:privacy-policy" PASS || result "screen:privacy-policy" FAIL
  has 51-privacy 'Groq|DocuAI' || result "screen:privacy-policy-text" INFO "body text not in the UI dump"
  adb shell input keyevent 4; sleep 2
else
  result "screen:privacy-policy" FAIL "row not found in Settings"
fi
if tap_scroll '^Terms'; then
  sleep 3; alive terms && shot 52-terms
  has 52-terms 'Terms & Conditions|Terms &amp; Conditions' && result "screen:terms" PASS || result "screen:terms" FAIL
  adb shell input keyevent 4; sleep 2
else
  result "screen:terms" FAIL "row not found in Settings"
fi
alive after-new-screens

# ------------------------------- 4e. notes persist across restarts (v1.0.15)
# Add a note to sample.pdf, check it shows at once, force-stop the app, open
# the same document again and check the note is still there. Reaching the
# screens is best effort (INFO); a note that was added but is gone after the
# restart fails.
open_sample_pdf() {  # <shot name>
  go_home
  tap '(Documents|Files).*Tab 2 of 5' || return 1
  sleep 3
  tap '^PDF$' >/dev/null 2>&1 && sleep 2
  tap_scroll '^sample\.pdf' || return 1
  wait_open sample.pdf "$1"
}
NOTE_RE='note.? on this page'
if open_sample_pdf 60-note-open; then
  if tap '^Annotate' && sleep 2 && tap '^Add note to this page'; then
    sleep 2
    adb shell input text 'Smoke%stest%snote'; sleep 1
    tap '^Add note$' || adb shell input keyevent 66
    sleep 4; dismiss_ads; alive note-added && shot 61-note-added
    if has 61-note-added "$NOTE_RE"; then
      result "notes:shown-after-add" PASS
      adb shell input keyevent 4; sleep 2
      tap '^Discard changes$|^Save annotations$' >/dev/null 2>&1 && sleep 2
      adb shell am force-stop $PKG
      adb shell am start -W -n $PKG/.MainActivity >/dev/null
      sleep 4; alive note-relaunch
      wait_home 62-note-relaunch-home || true
      if open_sample_pdf 63-note-reopen; then
        sleep 2; dump 63-note-reopen
        has 63-note-reopen "$NOTE_RE" && result "notes:kept-after-restart" PASS \
          || result "notes:kept-after-restart" FAIL "note missing after force-stop + reopen"
      else
        result "notes:kept-after-restart" INFO "sample.pdf not reopened"
      fi
    else
      result "notes:shown-after-add" FAIL "note chip not shown after adding"
    fi
  else
    result "notes:shown-after-add" INFO "Add note not reached"
  fi
else
  result "notes:shown-after-add" INFO "sample.pdf not opened from Documents"
fi
alive after-notes

# ---------------------------------- 5. dark mode, fresh install (no data)
if [ "${DARK:-1}" = 1 ]; then
  adb shell cmd uimode night yes
  adb shell pm clear $PKG >/dev/null
  adb shell am start -n $PKG/.MainActivity
  for k in 01 02 03 04 05 06 07 08 09 10; do sleep 0.4; snap 10-dark-splash-$k; done
  sleep 3; alive dark-onboarding && shot 11-dark-onboarding-1
  ob_tap '^Next$' && sleep 2.5; dismiss_ads; shot 12-dark-onboarding-2
  ob_tap '^Next$' && sleep 2.5; dismiss_ads; shot 13-dark-onboarding-3
  ob_tap '^Get started$' || { ob_tap '^Skip$' || true; }; sleep 2; alive dark-home
  wait_home 14-dark-home && result "screen:dark-home" PASS || result "screen:dark-home" FAIL
  adb shell cmd uimode night no
fi

crashlines final
grep -E "FATAL EXCEPTION|E/flutter" "$LOG/logcat-final.txt" | head -n 20 && result "logcat:errors" INFO "see above"
echo "================ RESULTS (API $SDK) ================"
cat "$RES"
echo "full-screen ads closed: $(wc -l < "$LOG/ads-closed.txt" 2>/dev/null || echo 0)"
if [ $fail -ne 0 ]; then echo "::error::smoke test FAILED"; exit 1; fi
echo "SMOKE TEST PASSED"
