#!/usr/bin/env bash
# 11_dashboard.sh - one screen showing the whole service at a glance.
# Why: during an incident you want CPU, memory, disk, health and alarm state
# together, not five browser tabs. This is the "first 2 minutes" view the
# runbooks point at.
# Creates: CloudWatch dashboard "aws-ops-lab" (1 dashboard = free tier).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state INSTANCE_ID REGION

DASH_NAME="aws-ops-lab"

# Build the dashboard JSON in python: hand-writing nested JSON in bash quoting
# is how you get an unreadable one-liner that nobody can edit later.
BODY="$(python - "$INSTANCE_ID" "$REGION" <<'PY'
import json, sys
iid, region = sys.argv[1], sys.argv[2]

def graph(x, y, w, h, title, metrics, extra=None):
    p = {"type": "metric", "x": x, "y": y, "width": w, "height": h,
         "properties": {"metrics": metrics, "view": "timeSeries", "stacked": False,
                        "region": region, "title": title, "period": 60,
                        "stat": "Average"}}
    if extra:
        p["properties"].update(extra)
    return p

widgets = [
    # Row 1: the two metrics EC2 gives us for free.
    graph(0, 0, 12, 6, "CPU utilisation (%)",
          [["AWS/EC2", "CPUUtilization", "InstanceId", iid]],
          {"period": 300,
           # The horizontal line makes the alarm threshold visible on the graph,
           # so you can see how close to firing you are, not just whether it fired.
           "annotations": {"horizontal": [{"label": "alarm > 80", "value": 80}]},
           "yAxis": {"left": {"min": 0, "max": 100}}}),
    graph(12, 0, 12, 6, "Status checks (0 = healthy)",
          [["AWS/EC2", "StatusCheckFailed", "InstanceId", iid],
           ["AWS/EC2", "StatusCheckFailed_Instance", "InstanceId", iid],
           ["AWS/EC2", "StatusCheckFailed_System", "InstanceId", iid]],
          {"stat": "Maximum", "yAxis": {"left": {"min": 0, "max": 1}}}),

    # Row 2: the two metrics only the agent can see, from inside the OS.
    graph(0, 6, 12, 6, "Memory used (%) - needs the CloudWatch agent",
          [["CWAgent", "mem_used_percent", "InstanceId", iid]],
          {"annotations": {"horizontal": [{"label": "alarm > 85", "value": 85}]},
           "yAxis": {"left": {"min": 0, "max": 100}}}),
    graph(12, 6, 12, 6, "Disk used (%) on / - needs the CloudWatch agent",
          [["CWAgent", "disk_used_percent", "InstanceId", iid, "path", "/", "fstype", "ext4"]],
          {"annotations": {"horizontal": [{"label": "alarm > 80", "value": 80}]},
           "yAxis": {"left": {"min": 0, "max": 100}}}),

    # Row 3: current alarm state, so the dashboard answers "is anything wrong
    # right now?" without reading four graphs.
    {"type": "alarm", "x": 0, "y": 12, "width": 24, "height": 4,
     "properties": {"title": "Alarms",
                    "alarms": [f"arn:aws:cloudwatch:{region}:ACCOUNT:alarm:aws-ops-lab-high-cpu",
                               f"arn:aws:cloudwatch:{region}:ACCOUNT:alarm:aws-ops-lab-high-memory",
                               f"arn:aws:cloudwatch:{region}:ACCOUNT:alarm:aws-ops-lab-disk-almost-full",
                               f"arn:aws:cloudwatch:{region}:ACCOUNT:alarm:aws-ops-lab-instance-unhealthy"]}},
]
print(json.dumps({"widgets": widgets}))
PY
)"

# The alarm widget needs full ARNs including the account id. Get it from STS
# rather than state.env so the dashboard is correct even on a fresh checkout.
ACCT="$(aws sts get-caller-identity --query Account --output text)"
BODY="${BODY//ACCOUNT/$ACCT}"

info "creating dashboard $DASH_NAME"
aws cloudwatch put-dashboard --dashboard-name "$DASH_NAME" --dashboard-body "$BODY" \
  --query "DashboardValidationMessages" --output text
state_set DASHBOARD_NAME "$DASH_NAME"
ok "dashboard created: $DASH_NAME"
info "open it: https://${REGION}.console.aws.amazon.com/cloudwatch/home?region=${REGION}#dashboards:name=${DASH_NAME}"
