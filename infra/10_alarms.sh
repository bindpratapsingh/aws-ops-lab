#!/usr/bin/env bash
# 10_alarms.sh - the four alarms that turn metrics into email.
# Why: a graph nobody is watching is not monitoring. An alarm is the thing
# that wakes someone up, and each one names the runbook that answers it.
# Creates: 4 standard-resolution CloudWatch alarms, all wired to the SNS topic
#          on both ALARM and OK so "it recovered" is also communicated.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state INSTANCE_ID SNS_TOPIC_ARN

# --- wait for the agent's metrics ---------------------------------------
# The agent publishes every 60s and the first datapoint can lag a few minutes.
# Creating an alarm against a metric that does not exist yet still "works",
# but we want the REAL dimension set the agent is using, so wait for it.
wait_for_metric() {   # wait_for_metric <metric-name>
  local metric="$1" i
  for i in $(seq 1 30); do   # 30 x 10s = up to 5 minutes
    if [[ "$(aws cloudwatch list-metrics --namespace CWAgent --metric-name "$metric" \
             --query "length(Metrics)" --output text)" != "0" ]]; then
      ok "metric present: $metric"; return 0
    fi
    info "waiting for $metric ... (${i}/30)"
    sleep 10
  done
  die "metric $metric never appeared. Check the agent:
  ssh ... 'sudo /opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl -a status'"
}
wait_for_metric mem_used_percent
wait_for_metric disk_used_percent

# --- read back the exact dimensions the agent is publishing -------------
# Hard-coding "InstanceId=..." would break the moment the agent adds another
# dimension (it appends ImageId/InstanceType in some configs, and disk metrics
# carry path/fstype). An alarm whose dimensions do not match the metric EXACTLY
# sits in INSUFFICIENT_DATA forever and never fires - a silent monitoring hole.
dims_for() {   # dims_for <metric-name>  -> "Name=a,Value=b Name=c,Value=d"
  local metric="$1"
  aws cloudwatch list-metrics --namespace CWAgent --metric-name "$metric" \
    --dimensions "Name=InstanceId,Value=$INSTANCE_ID" --output json \
  | python -c '
import json,sys
m = json.load(sys.stdin)["Metrics"]
if not m: sys.exit("no metric found")
# If several match (e.g. one per mounted path), prefer the root filesystem.
pick = m[0]
for cand in m:
    d = {x["Name"]: x["Value"] for x in cand["Dimensions"]}
    if d.get("path") == "/":
        pick = cand; break
print(" ".join("Name=%s,Value=%s" % (x["Name"], x["Value"]) for x in pick["Dimensions"]))
'
}

MEM_DIMS="$(dims_for mem_used_percent)"
DISK_DIMS="$(dims_for disk_used_percent)"
ok "memory dimensions: $(echo "$MEM_DIMS" | sed -E 's/i-[0-9a-f]+/<INSTANCE_ID>/')"
ok "disk dimensions:   $(echo "$DISK_DIMS" | sed -E 's/i-[0-9a-f]+/<INSTANCE_ID>/')"

# --- helper --------------------------------------------------------------
# put-metric-alarm is idempotent: calling it again overwrites the same alarm
# name, so this script is safe to re-run after a threshold change.
mk_alarm() {  # mk_alarm <name> <namespace> <metric> <stat> <period> <threshold> <op> <evalperiods> <missing> <runbook> <desc> [dims...]
  local name="$1" ns="$2" metric="$3" stat="$4" period="$5" thr="$6" op="$7" ev="$8" miss="$9" rb="${10}" desc="${11}"; shift 11
  info "creating alarm $name"
  # shellcheck disable=SC2086
  aws cloudwatch put-metric-alarm \
    --alarm-name "$name" \
    --alarm-description "$desc Runbook: runbooks/$rb" \
    --namespace "$ns" --metric-name "$metric" \
    --statistic "$stat" --period "$period" \
    --threshold "$thr" --comparison-operator "$op" \
    --evaluation-periods "$ev" --datapoints-to-alarm "$ev" \
    --treat-missing-data "$miss" \
    --alarm-actions "$SNS_TOPIC_ARN" --ok-actions "$SNS_TOPIC_ARN" \
    --tags "Key=Project,Value=$PROJECT_TAG" \
    ${1:+--dimensions} "$@"
  ok "alarm created: $name"
}

# 1. CPU. 300s because EC2's free basic monitoring only publishes every 5
# minutes; a 60s period would be mostly empty and flap.
mk_alarm aws-ops-lab-high-cpu AWS/EC2 CPUUtilization Average 300 80 GreaterThanThreshold 2 missing \
  RB-03-high-cpu.md "CPU above 80% for 10 minutes - the app may be saturated." \
  "Name=InstanceId,Value=$INSTANCE_ID"

# 2. Memory. Needs the agent: the hypervisor cannot see inside the OS.
# 5 x 60s rather than 1, so a brief spike does not page anyone.
mk_alarm aws-ops-lab-high-memory CWAgent mem_used_percent Average 60 85 GreaterThanThreshold 5 missing \
  RB-04-high-memory.md "Memory above 85% for 5 minutes - risk of the OOM killer stopping the app." \
  $MEM_DIMS

# 3. Disk. 80% is a warning level, not a crisis: it leaves room to act before
# writes start failing and the app falls over.
mk_alarm aws-ops-lab-disk-almost-full CWAgent disk_used_percent Average 60 80 GreaterThanThreshold 5 missing \
  RB-05-disk-almost-full.md "Root filesystem above 80% for 5 minutes - disk will fill." \
  $DISK_DIMS

# 4. Status checks. treat-missing-data=breaching here, NOT missing: if the
# instance dies hard it stops publishing, and "no data" is itself the bad news.
# For the other three, missing data usually means the agent restarted, so
# treating it as breaching would cry wolf.
mk_alarm aws-ops-lab-instance-unhealthy AWS/EC2 StatusCheckFailed Maximum 60 1 GreaterThanOrEqualToThreshold 2 breaching \
  RB-06-instance-unhealthy.md "EC2 status check failing - the instance or its host is unhealthy." \
  "Name=InstanceId,Value=$INSTANCE_ID"

echo
info "alarm states (new alarms start as INSUFFICIENT_DATA until the first datapoint):"
aws cloudwatch describe-alarms --alarm-name-prefix aws-ops-lab \
  --query "MetricAlarms[].{Alarm:AlarmName,State:StateValue,Metric:MetricName}" --output table
