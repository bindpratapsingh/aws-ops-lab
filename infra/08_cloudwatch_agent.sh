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
