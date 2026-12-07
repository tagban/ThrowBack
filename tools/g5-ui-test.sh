#!/bin/bash
# Runs on the G5: drive the Debug build through a list of HLDevDriver steps and print the
# driver's log. One step per line; blank lines and lines starting with # are skipped.
#
#   tools/g5-ui-test.sh STEPS_FILE [TIMEOUT_SECONDS]
#
# Other test defaults (HLDevAutoConnect, HLIconBaseURL, ...) are set by the caller; this
# script only sets and removes HLDevActions and HLDevLog. See app/HLDevDriver.h.
D=io.github.tagban.throwback-client
APP="$HOME/hotline/build/Debug/ThrowBack Client.app"
LOG=/tmp/tb-driver.log
TIMEOUT=${2:-120}
steps=()
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  steps+=("$line")
done < "$1"
killall "ThrowBack Client" 2>/dev/null
rm -f "$LOG"
defaults write $D HLDevActions -array "${steps[@]}"
defaults write $D HLDevLog "$LOG"
open "$APP"
i=0
while [ $i -lt "$TIMEOUT" ]; do
  grep -q "driver: done" "$LOG" 2>/dev/null && break
  sleep 1
  i=$((i + 1))
done
cat "$LOG" 2>/dev/null || echo "no driver log"
[ $i -ge "$TIMEOUT" ] && echo "TIMED OUT after ${TIMEOUT}s"
# Quit properly, so the app saves its defaults; force it if a dialog holds it up.
osascript -e 'tell application "ThrowBack Client" to quit' >/dev/null 2>&1 &
sleep 3
killall "ThrowBack Client" 2>/dev/null
defaults delete $D HLDevActions 2>/dev/null
defaults delete $D HLDevLog 2>/dev/null
exit 0
