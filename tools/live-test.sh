#!/bin/bash
# Live test against a Hotline server: a "Watcher" (hlcli) stays connected, the
# Objective-C client (hlobjc_test) logs in, chats and sends the Watcher a private
# message, and a third client ("Late Arrival") joins, chats and messages the
# Objective-C client. mobius allows one new connection per IP every 2 seconds,
# so connections are spaced 3 seconds apart.
#
#   tools/live-test.sh [host:port] [hlobjc_test command]
#   e.g. on the G5: tools/live-test.sh 192.168.1.20:5500 "../rust-ppc/tools/g5 hotline/build/hlobjc_test"
set -u
cd "$(dirname "$0")/.."
SERVER=${1:-127.0.0.1:5500}
OBJC=${2:-build/hlobjc_test}
LOG=build/live-test
mkdir -p "$LOG"

./build/hlcli -n "Watcher" -i 128 -t 16 "$SERVER" > "$LOG/watcher.log" 2>&1 &
watcher=$!
sleep 3
( sleep 3; ./build/hlcli -n "Late Arrival" -t 2 -s "hi Cocoa|/msg CocoaTester psst, from Late Arrival" \
    "$SERVER" > "$LOG/late.log" 2>&1 ) &
late=$!
$OBJC "$SERVER" "CocoaTester" 7 Watcher > "$LOG/objc.log" 2>&1
wait $late
wait $watcher

for f in objc watcher late; do
  echo "===== $f"
  cat "$LOG/$f.log"
done

fail=0
check() { grep -qF -- "$2" "$LOG/$1.log" || { echo "MISSING in $1: $2"; fail=1; }; }
check objc  'logged in to "'
check objc  'hello from HLClient (Objective-C)'
check objc  'joined: <HLUser'
check objc  'Late Arrival:  hi Cocoa'
check objc  'private message from Late Arrival: psst, from Late Arrival'
check objc  'left: <HLUser'
check objc  'disconnected'
check watcher 'CocoaTester:  hello from HLClient (Objective-C)'
check watcher '*** CocoaTester tests the Cocoa layer'
check watcher 'private message from CocoaTester'
check watcher 'CocoaTester ['
[ $fail = 0 ] && echo "live-test: all checks passed" || echo "live-test: FAILED"
exit $fail
