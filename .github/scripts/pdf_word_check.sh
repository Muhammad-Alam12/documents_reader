#!/usr/bin/env bash
# Usage: pdf_word_check.sh <debug apk> <pdf dir> <out dir>
# PDF -> Word on a real Android emulator: for every PDF in <pdf dir>, open
# it in DocuAI (VIEW intent), convert it to Word in the converter, open the
# result, and keep: screenshots + UI text of each step, the .docx files
# (pulled with run-as from the debug build), and the app's log.
set -u
set -f
APK=$1; PDFS=$2; LOG=$3
HERE=$(cd "$(dirname "$0")" && pwd)
# The helpers (tap, dump, has, shot, alive, go_home, dismiss_ads, ...) and
# the first-launch steps are the smoke test's own: lines up to Home.
eval "$(sed -n '/^PKG=/,/^ads_first=/p' "$HERE/emulator_smoke.sh" | sed '/^adb install/d')" || true
eval "$(sed -n '/^scroll_up() {/,/^go_home$/p' "$HERE/emulator_smoke.sh" | sed '$d')"
set +f
result "launch" INFO "done"

for pdf in "$PDFS"/*.pdf; do
  f=$(basename "$pdf"); b=${f%.pdf}
  go_home
  adb push "$pdf" "/sdcard/Download/$f" >/dev/null
  rescan "$f"
  id=$(adb shell "content query --uri content://media/external/file --projection _id --where \"_display_name='$f'\"" \
        | tr -d '\r' | sed -n 's/.*_id=\([0-9]*\).*/\1/p' | tail -n1)
  adb shell am start -W -a android.intent.action.VIEW -d "content://media/external/file/$id" -t application/pdf \
     --grant-read-uri-permission -n $PKG/.MainActivity >/dev/null 2>&1
  sleep 8; dismiss_ads; shot "$b-1-opened"
  go_home
  if ! tap_scroll '^Convert, '; then result "$f" FAIL "converter not found"; continue; fi
  sleep 3
  tap '^Choose from Documents' || { result "$f" FAIL "picker not found"; continue; }
  sleep 2
  if ! tap_scroll "^${b//./\\.}"; then shot "$b-2-pick"; result "$f" FAIL "not offered"; continue; fi
  sleep 2; dismiss_ads
  tap '^Word$' >/dev/null 2>&1 || true; sleep 1
  shot "$b-2-target"
  if ! tap_scroll '^Convert to Word'; then result "$f" FAIL "Convert to Word not found"; continue; fi
  done=0
  for _ in $(seq 1 30); do
    sleep 3; dismiss_ads; [ -z "$(pid)" ] && break
    dump "$b-3-done"
    has "$b-3-done" 'Saved in Documents' && { done=1; break; }
    has "$b-3-done" 'No text was found|failed|Could not|empty' && break
    scroll_up; dump "$b-3-done"; has "$b-3-done" 'Saved in Documents' && { done=1; break; }
  done
  alive "convert-$b" || true
  shot "$b-3-done"
  if [ $done = 1 ]; then
    result "convert:$f" PASS
    tap_scroll '^Open$' && { sleep 6; dismiss_ads; shot "$b-4-result"; }
    if has "$b-4-result" 'No text in this file|empty or has no readable text'; then
      result "view:$f" FAIL "viewer says empty"
    else
      result "view:$f" PASS
    fi
  else
    result "convert:$f" FAIL "no result"
  fi
done

# The Word files the app wrote (debug build: run-as reads its storage).
mkdir -p "$LOG/docx"
for p in $(adb shell run-as $PKG find . -name '*.docx' 2>/dev/null | tr -d '\r'); do
  adb exec-out run-as $PKG cat "$p" > "$LOG/docx/$(basename "$p")" 2>/dev/null
done
ls -l "$LOG/docx"
adb logcat -d -v threadtime > "$LOG/logcat.txt" 2>/dev/null
grep -E "flutter|DocuAI|onnx|Layout model|OCR|AndroidRuntime|FATAL" "$LOG/logcat.txt" | tail -n 300 > "$LOG/logcat-app.txt"
cat "$RES"
exit 0
