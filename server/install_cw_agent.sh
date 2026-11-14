#!/usr/bin/env bash
# install_cw_agent.sh - install and start the CloudWatch agent on the server.
# Run WITH SUDO on the server: sudo bash /home/ubuntu/deploy/install_cw_agent.sh
# Why: EC2 publishes CPU for free, but memory and disk are INSIDE the OS and
# the hypervisor cannot see them. The agent reports those, plus nginx logs.
# Creates: the amazon-cloudwatch-agent package, its config at
#          /opt/aws/amazon-cloudwatch-agent/etc/cwagent.json, and a running agent.
set -euo pipefail

DEPLOY_DIR="/home/ubuntu/deploy"
CFG_DST="/opt/aws/amazon-cloudwatch-agent/etc/cwagent.json"
DEB_URL="https://amazoncloudwatch-agent.s3.amazonaws.com/ubuntu/amd64/latest/amazon-cloudwatch-agent.deb"
CTL="/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl"

log() { printf '[cwagent] %s\n' "$*"; }
[[ $EUID -eq 0 ]] || { echo "run me with sudo" >&2; exit 1; }

# --- 1. package ----------------------------------------------------------
if dpkg -s amazon-cloudwatch-agent >/dev/null 2>&1; then
  log "agent package already installed"
else
  log "downloading the agent .deb"
  # Download to a scratch dir, not the deploy dir, so a half-download never
  # gets mistaken for a config file.
  TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
  curl -fsSL -o "$TMP/amazon-cloudwatch-agent.deb" "$DEB_URL"
  log "installing"
  dpkg -i "$TMP/amazon-cloudwatch-agent.deb"
fi

# --- 2. config -----------------------------------------------------------
# A file, not the interactive wizard. The wizard produces the same shape of
# config, but a file is version-controlled and can be applied again identically.
log "installing config"
install -m 644 "$DEPLOY_DIR/cloudwatch-agent.json" "$CFG_DST"

# --- 3. apply ------------------------------------------------------------
# fetch-config -s loads the file AND (re)starts the agent. -m ec2 tells it to
# use the instance role and the instance's own metadata for dimensions.
log "applying config and starting the agent"
"$CTL" -a fetch-config -m ec2 -s -c "file:$CFG_DST"

# --- 4. status -----------------------------------------------------------
log "agent status:"
"$CTL" -a status
# The agent writes its own log here; this is the first place to look if metrics
# never show up in CloudWatch (usually an IAM or config-path problem).
log "last 5 agent log lines:"
tail -5 /opt/aws/amazon-cloudwatch-agent/logs/amazon-cloudwatch-agent.log 2>/dev/null || log "(no log yet)"
