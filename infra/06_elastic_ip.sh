#!/usr/bin/env bash
# 06_elastic_ip.sh - give the instance a public IP that never changes.
# Why: a stop/start changes an instance's auto-assigned IP, which would break
# the Grafana check URL, my SSH command and every doc. An Elastic IP pins it.
# Creates: 1 Elastic IP (tagged) associated with the instance.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state INSTANCE_ID

# --- idempotency ---------------------------------------------------------
# Re-use an address we already allocated and tagged, rather than leaking a new
# one on every run. An UNASSOCIATED Elastic IP is billed, so leaks cost money.
ALLOC_ID="$(aws ec2 describe-addresses \
  --filters "Name=tag:Project,Values=$PROJECT_TAG" \
  --query "Addresses[0].AllocationId" --output text 2>/dev/null || echo "None")"

if [[ "$ALLOC_ID" == "None" || -z "$ALLOC_ID" ]]; then
  info "allocating an Elastic IP"
  ALLOC_ID="$(aws ec2 allocate-address --domain vpc \
    --tag-specifications "$(tag_spec elastic-ip aws-ops-lab)" \
    --query "AllocationId" --output text)"
  ok "allocated: $ALLOC_ID"
else
  ok "re-using existing Elastic IP allocation: $ALLOC_ID"
fi
state_set EIP_ALLOC_ID "$ALLOC_ID"

# --- associate -----------------------------------------------------------
CURRENT_INST="$(aws ec2 describe-addresses --allocation-ids "$ALLOC_ID" \
                --query "Addresses[0].InstanceId" --output text)"
if [[ "$CURRENT_INST" == "$INSTANCE_ID" ]]; then
  ok "already associated with $INSTANCE_ID"
else
  info "associating with $INSTANCE_ID"
  aws ec2 associate-address \
    --allocation-id "$ALLOC_ID" --instance-id "$INSTANCE_ID" >/dev/null
  ok "associated"
fi

EIP="$(aws ec2 describe-addresses --allocation-ids "$ALLOC_ID" \
       --query "Addresses[0].PublicIp" --output text)"
state_set EIP "$EIP"
# Mask it on screen: this output gets pasted into notes, and the repo keeps
# the real value out of git (state.env is gitignored).
ok "Elastic IP: $(echo "$EIP" | sed -E 's/^([0-9]+)\.([0-9]+)\..*/\1.\2.x.x/') (full value in infra/state.env)"

# Cost note: since Feb 2024 AWS charges for every public IPv4 address, about
# USD 0.005/hour (~USD 3.6/month) even while attached to a running instance.
# On this account that is drawn from the project's credits, so it stays zero
# out of pocket - but it is NOT literally free, and the final report says so.
