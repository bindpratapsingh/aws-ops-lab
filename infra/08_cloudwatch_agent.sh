#!/usr/bin/env bash
# 08_cloudwatch_agent.sh - upload the agent config + installer and run them.
# Why: memory and disk usage cannot be seen from outside the instance, so the
# alarms for them need an agent reporting from inside.
# Creates: nothing in AWS directly. The agent then creates the CWAgent metrics
#          and the two nginx log groups.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state EIP KEY_PATH INSTANCE_ID

REMOTE="ubuntu@$EIP"
STAGE="$(mktemp -d)"; trap 'rm -rf "$STAGE"' EXIT

# Strip CR: a CR inside the JSON config makes the agent fail to parse it.
info "staging agent files"
tr -d '\r' < "$REPO_ROOT/server/cloudwatch-agent.json" > "$STAGE/cloudwatch-agent.json"
tr -d '\r' < "$REPO_ROOT/server/install_cw_agent.sh"   > "$STAGE/install_cw_agent.sh"

info "copying to the server"
ssh -i "$KEY_PATH" "${SSH_OPTS[@]}" "$REMOTE" 'mkdir -p /home/ubuntu/deploy'
scp -i "$KEY_PATH" "${SSH_OPTS[@]}" -q "$STAGE"/* "$REMOTE:/home/ubuntu/deploy/"

info "installing and starting the agent"
ssh -i "$KEY_PATH" "${SSH_OPTS[@]}" "$REMOTE" \
  'sudo bash /home/ubuntu/deploy/install_cw_agent.sh'
ok "agent installed and running"

info "the agent publishes every 60s; 10_alarms.sh waits for the metrics to appear"

# --- log retention --------------------------------------------------------
# The agent config asks for 7 days, but enforce it here too. Retention is the
# one CloudWatch Logs setting that costs money if it is wrong: the default is
# "never expire", which quietly stores logs forever and bills for the storage.
for LG in /aws-ops-lab/nginx/access /aws-ops-lab/nginx/error; do
  for i in $(seq 1 18); do   # up to 3 minutes for the group to be created
    CURRENT="$(aws logs describe-log-groups --log-group-name-prefix "$LG"                 --query "logGroups[?logGroupName=='$LG'].retentionInDays | [0]" --output text 2>/dev/null)"
    if [[ "$CURRENT" != "None" && -n "$CURRENT" ]]; then
      if [[ "$CURRENT" == "7" ]]; then ok "retention already 7 days: $LG"
      else info "setting 7-day retention on $LG (was $CURRENT)"
           aws logs put-retention-policy --log-group-name "$LG" --retention-in-days 7
           ok "retention set: $LG"; fi
      break
    fi
    # The group only appears once the agent ships its first batch of lines,
    # which needs at least one request to have hit nginx.
    [[ $i -eq 18 ]] && { warn "log group $LG has not appeared yet; re-run this script after some traffic"; break; }
    info "waiting for log group $LG ... (${i}/18)"
    sleep 10
  done
done
