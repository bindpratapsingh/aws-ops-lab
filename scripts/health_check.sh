#!/usr/bin/env bash
# health_check.sh - is the site up, and is it fast enough?
# Usage:  bash scripts/health_check.sh http://<EIP>/
# Prints: TIME_IST HTTP_CODE SECONDS URL   (plus SLOW if it took over 2s)
# Exits:  0 if HTTP 200, 1 otherwise. Used as the drill poller and by hand.
set -uo pipefail     # NOTE: no -e; a failed check must still print its line

URL="${1:-}"
[[ -n "$URL" ]] || { echo "usage: $0 <url>" >&2; exit 2; }

SLOW_THRESHOLD=2.0   # seconds; matches the Grafana "slow" alert

# One request, and ask curl to report the status and total time.
# --max-time 10 matches the Grafana check timeout, so "slow" and "down" mean
# the same thing here as they do in the external monitoring.
OUT="$(curl -s -o /dev/null -w "%{http_code} %{time_total}" --max-time 10 "$URL" 2>/dev/null)"

# Deliberately NOT using curl's exit status. On Git Bash it can exit non-zero
# (error 23, "failed writing body") while the request itself returned 200, and
# conversely a 500 is a perfectly successful transfer. The HTTP code is the
# fact we care about. See docs/troubleshooting-log.md entry 5.
CODE="$(echo "$OUT" | awk '{print $1}')"
SECS="$(echo "$OUT" | awk '{print $2}')"
# Empty only if curl produced no output at all (DNS failure, timeout, no route).
CODE="${CODE:-000}"
SECS="${SECS:-0.000}"

TIME_IST="$(TZ='IST-5:30' date '+%Y-%m-%d %H:%M:%S')"

LINE="$TIME_IST $CODE $SECS $URL"
# awk for the float compare: bash cannot compare decimals with [[ ]].
if awk -v s="$SECS" -v t="$SLOW_THRESHOLD" 'BEGIN{exit !(s>t)}'; then
  LINE="$LINE SLOW"
fi
echo "$LINE"

[[ "$CODE" == "200" ]] && exit 0 || exit 1
