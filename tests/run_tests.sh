#!/bin/zsh
# Isolated tests: temporary data directory, dummy key, loopback only. Never sends a key press.
set -euo pipefail
cd "$(dirname "$0")/.."
T=build/MXRingTrigger.app/Contents/MacOS/MXRingTrigger
R=build/MXRingReceiver.app/Contents/MacOS/MXRingReceiver
[[ -x $T && -x $R ]] || ./scripts/build.sh
TMP=$(mktemp -d); PID=""
trap '[[ -n "$PID" ]] && kill $PID 2>/dev/null; rm -rf "$TMP"' EXIT
$T --test-logic
$R --test-logic
mkdir "$TMP/r" "$TMP/t" "$TMP/bad"
printf '%064d' 1 > "$TMP/r/secret.key"; cp "$TMP/r/secret.key" "$TMP/t/"
printf '%064d' 2 > "$TMP/bad/secret.key"
echo '{"bindAddress":"127.0.0.1","listenPort":49873,"advertise":false}' > "$TMP/r/receiver.json"
echo '{"peerHost":"127.0.0.1","peerPort":49873}' | tee "$TMP/t/trigger.json" > "$TMP/bad/trigger.json"
MXCROSSMAC_HOME="$TMP/r" $R & PID=$!
ok=0
for i in {1..20}; do
  if MXCROSSMAC_HOME="$TMP/t" $T --status >/dev/null; then ok=1; break; fi
  sleep 0.3
done
(( ok )) || { echo "FAIL: no authenticated reply"; exit 1; }
echo "PASS: authenticated round trip"
if MXCROSSMAC_HOME="$TMP/bad" $T --status >/dev/null; then echo "FAIL: wrong key accepted"; exit 1; fi
echo "PASS: wrong key is ignored"
