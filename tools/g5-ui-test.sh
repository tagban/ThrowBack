#!/bin/bash
# Runs on the G5: drive the Debug build through a list of HLDevDriver steps and print the
# driver's log. One step per line; blank lines and lines starting with # are skipped.
#
#   tools/g5-ui-test.sh STEPS_FILE [TIMEOUT_SECONDS]
#
# Other test defaults (HLDevAutoConnect, HLIconBaseURL, ...) are set by the caller; this
# script only sets and removes HLDevActions and HLDevLog. See app/HLDevDriver.h.
#
# The Debug build has its own bundle ID, so an installed ThrowBack Client the user is
# running is left alone: this script only ever quits or kills the Debug build. It opens
# the app in the background (open -g); add a front step if a test needs it active.
D=io.github.tagban.throwback-client.debug
APP="$HOME/hotline/build/Debug/ThrowBack Client.app"
debug_pids() { ps -axo pid=,command= | awk -v p="$APP/Contents/MacOS/" 'index($0, p) { print $1 }'; }
LOG=/tmp/tb-driver.log
TIMEOUT=${2:-120}
steps=()
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in ''|'#'*) continue ;; esac
  steps+=("$line")
done < "$1"
kill $(debug_pids) 2>/dev/null
rm -f "$LOG"
defaults write $D HLDevActions -array "${steps[@]}"
defaults write $D HLDevLog "$LOG"
open -g "$APP"
i=0
while [ $i -lt "$TIMEOUT" ]; do
  grep -q "driver: done" "$LOG" 2>/dev/null && break
  sleep 1
  i=$((i + 1))
done
cat "$LOG" 2>/dev/null || echo "no driver log"
[ $i -ge "$TIMEOUT" ] && echo "TIMED OUT after ${TIMEOUT}s"
# Quit properly, so the app saves its defaults; force it if a dialog holds it up.
osascript -e "tell application id \"$D\" to quit" >/dev/null 2>&1 &
sleep 3
kill $(debug_pids) 2>/dev/null
defaults delete $D HLDevActions 2>/dev/null
defaults delete $D HLDevLog 2>/dev/null
exit 0
