#!/usr/bin/env bash
# resource_check.sh - the "first 2 minutes" check, run ON THE SERVER.
# Usage (in the ssh session):  bash ~/deploy/resource_check.sh
# Why: when an alert fires, this answers "is it resources, or the app?" in one
# command - disk, memory, the top consumers, and whether the services are up.
# Exits: 1 if anything is in a warning state, so it can be used in a pipeline.
set -uo pipefail

DISK_WARN=80      # percent used on / - matches the CloudWatch disk alarm
MEM_AVAIL_WARN=15 # percent available - the mirror of the 85% used alarm
warn_count=0

echo "=== resource check $(date '+%Y-%m-%d %H:%M:%S %Z') ==="

# --- disk ----------------------------------------------------------------
# -P forces POSIX output so a long device name cannot wrap onto two lines and
# break the column numbering.
DISK_PCT="$(df -P / | awk 'NR==2 {gsub("%","",$5); print $5}')"
printf 'disk / used: %s%%  ' "$DISK_PCT"
if (( DISK_PCT > DISK_WARN )); then echo "WARN (over ${DISK_WARN}%)"; warn_count=$((warn_count+1))
else echo "ok"; fi
df -h / | awk 'NR==2 {printf "  size=%s used=%s avail=%s\n", $2, $3, $4}'

# --- memory --------------------------------------------------------------
# "available" is the number that matters, not "free": Linux deliberately uses
# spare RAM for cache, which it hands back under pressure. Judging by "free"
# makes a healthy server look nearly out of memory.
read -r MEM_TOTAL MEM_AVAIL < <(free -m | awk '/^Mem:/ {print $2, $7}')
MEM_AVAIL_PCT=$(( MEM_AVAIL * 100 / MEM_TOTAL ))
printf 'memory available: %s%% (%s MB of %s MB)  ' "$MEM_AVAIL_PCT" "$MEM_AVAIL" "$MEM_TOTAL"
if (( MEM_AVAIL_PCT < MEM_AVAIL_WARN )); then echo "WARN (under ${MEM_AVAIL_WARN}%)"; warn_count=$((warn_count+1))
else echo "ok"; fi

# --- top consumers -------------------------------------------------------
# --sort=-%cpu gives the busiest first; head -4 keeps the header plus 3 rows.
echo "top 3 by CPU:"
ps -eo pcpu,pmem,comm --sort=-pcpu | head -4 | sed 's/^/  /'
echo "top 3 by memory:"
ps -eo pcpu,pmem,comm --sort=-pmem | head -4 | sed 's/^/  /'

# --- services ------------------------------------------------------------
echo "services:"
for svc in app nginx amazon-cloudwatch-agent; do
  STATE="$(systemctl is-active "$svc" 2>/dev/null || true)"
  printf '  %-26s %s' "$svc" "$STATE"
  if [[ "$STATE" != "active" ]]; then echo "   WARN"; warn_count=$((warn_count+1)); else echo; fi
done

echo "---"
if (( warn_count == 0 )); then echo "RESULT: ok"; exit 0
else echo "RESULT: $warn_count warning(s)"; exit 1; fi
