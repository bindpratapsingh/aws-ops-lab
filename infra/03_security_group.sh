#!/usr/bin/env bash
# 03_security_group.sh - the instance's firewall: exactly two open ports.
# Why: SSH is management access, so it is locked to my home IP only. HTTP must
# be open to the world or Grafana's probes (and a browser) cannot reach the app.
# Creates: security group aws-ops-lab-sg in the default VPC, with 2 inbound rules.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state VPC_ID MY_IP

SG_NAME="aws-ops-lab-sg"

# --- group ---------------------------------------------------------------
# Look it up by name AND vpc: group names are only unique within a VPC.
SG_ID="$(aws ec2 describe-security-groups \
          --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC_ID" \
          --query "SecurityGroups[0].GroupId" --output text 2>/dev/null || echo "None")"

if [[ "$SG_ID" == "None" || -z "$SG_ID" ]]; then
  info "creating security group $SG_NAME in $VPC_ID"
  SG_ID="$(aws ec2 create-security-group \
            --group-name "$SG_NAME" \
            --description "aws-ops-lab: SSH from my IP, HTTP from anywhere" \
            --vpc-id "$VPC_ID" \
            --tag-specifications "$(tag_spec security-group "$SG_NAME")" \
            --query "GroupId" --output text)"
  ok "security group created: $SG_ID"
else
  ok "security group already exists: $SG_ID"
fi
state_set SG_ID "$SG_ID"

# has_rule <port> <cidr> - true if that exact inbound rule is already present.
# Checking first keeps the script re-runnable; authorize would fail on a dup.
has_rule() {
  local port="$1" cidr="$2" n
  n="$(aws ec2 describe-security-groups --group-ids "$SG_ID" \
        --query "SecurityGroups[0].IpPermissions[?FromPort==\`$port\`].IpRanges[?CidrIp=='$cidr'] | [] | length(@)" \
        --output text)"
  [[ "$n" != "0" ]]
}

# --- rule 1: SSH from my laptop only ------------------------------------
# A /32 is a single address. Leaving 22 open to 0.0.0.0/0 invites the
# password-guessing bots you can watch in any server's auth.log.
if has_rule 22 "${MY_IP}/32"; then
  ok "SSH rule already present for my current IP"
else
  info "allowing SSH (22) from my IP /32"
  aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
    --ip-permissions "IpProtocol=tcp,FromPort=22,ToPort=22,IpRanges=[{CidrIp=${MY_IP}/32,Description='SSH from Bind'}]" >/dev/null
  ok "SSH rule added"
fi

# --- rule 2: HTTP from anywhere -----------------------------------------
# This is a public demo site, and the whole point is that outside probes can
# reach it. Port 80 only; there is no HTTPS in this lab (see README).
if has_rule 80 "0.0.0.0/0"; then
  ok "HTTP rule already present"
else
  info "allowing HTTP (80) from 0.0.0.0/0"
  aws ec2 authorize-security-group-ingress --group-id "$SG_ID" \
    --ip-permissions "IpProtocol=tcp,FromPort=80,ToPort=80,IpRanges=[{CidrIp=0.0.0.0/0,Description='HTTP public demo'}]" >/dev/null
  ok "HTTP rule added"
fi

# Show the final state with the IP masked, so this output is safe to paste.
info "inbound rules now:"
aws ec2 describe-security-groups --group-ids "$SG_ID" \
  --query "SecurityGroups[0].IpPermissions[].[FromPort,IpRanges[0].CidrIp,IpRanges[0].Description]" \
  --output text | sed -E 's/\b([0-9]+)\.([0-9]+)\.[0-9]+\.[0-9]+\/32/\1.\2.x.x\/32/'
