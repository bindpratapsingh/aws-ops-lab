#!/usr/bin/env bash
# 00_preflight.sh - re-run every Phase 0 safety check before touching AWS.
# Why: catch a wrong caller, wrong region, missing tool or changed home IP
# BEFORE a script starts creating resources. Read-only: creates nothing,
# except a default VPC if the account somehow has none.
# Creates: nothing (may update MY_IP in infra/state.env if your IP changed).
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
state_load

fails=0
check() { # check <label> <command...>
  local label="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$label"; else warn "$label"; fails=$((fails+1)); fi
}

info "=== Phase 0 preflight ($(ist_now)) ==="

# --- 1. Local tools -------------------------------------------------------
# Every lab script is Bash + AWS CLI v2, and we move files with scp/ssh.
for t in git aws ssh scp ssh-keygen curl; do
  check "tool present: $t" command -v "$t"
done
# AWS CLI must be v2: v1 has different output defaults and no `aws logs tail`.
if aws --version 2>&1 | grep -q "aws-cli/2"; then
  ok "aws CLI is v2: $(aws --version 2>&1 | cut -d' ' -f1)"
else
  warn "aws CLI is not v2"; fails=$((fails+1))
fi

# --- 2. Identity: never root ---------------------------------------------
# A root access key can do anything, including closing the account. The brief
# forbids it, so stop hard rather than warn.
CALLER_ARN="$(aws sts get-caller-identity --query Arn --output text)"
case "$CALLER_ARN" in
  *":root") die "caller is ROOT ($CALLER_ARN). Stop. Use the ops-lab-cli IAM user." ;;
esac
ok "caller is not root: $CALLER_ARN"

# Account must match the one recorded in state.env, or we could be pointing a
# teardown at the wrong account.
LIVE_ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
if [[ "$LIVE_ACCOUNT" == "${ACCOUNT_ID:-}" ]]; then
  ok "account matches state.env"
else
  warn "account mismatch: live=$LIVE_ACCOUNT state.env=${ACCOUNT_ID:-unset}"; fails=$((fails+1))
fi

# --- 3. Region ------------------------------------------------------------
# ap-southeast-2, not ap-south-1: see docs/troubleshooting-log.md entry 1.
# This account is a "Sign up for AWS (new)" project, pinned to one region by an
# SCP we cannot change. A regional call outside it fails with an explicit deny.
if [[ "$AWS_DEFAULT_REGION" == "$REGION" ]]; then
  ok "region is $REGION"
else
  die "region drift: AWS_DEFAULT_REGION=$AWS_DEFAULT_REGION, expected $REGION"
fi
# Prove the region is actually reachable, rather than trusting the variable.
if aws ec2 describe-availability-zones --query "AvailabilityZones[0].ZoneName" --output text >/dev/null 2>&1; then
  ok "EC2 reachable in $REGION"
else
  die "EC2 is denied in $REGION. If this says 'service control policy', the account's selected region changed."
fi

# --- 4. Free-tier and VPC preconditions ----------------------------------
FT="$(aws ec2 describe-instance-types --instance-types t3.micro \
      --query "InstanceTypes[0].FreeTierEligible" --output text)"
if [[ "$FT" == "True" ]]; then ok "t3.micro is free-tier eligible in $REGION"
else warn "t3.micro FreeTierEligible=$FT in $REGION"; fails=$((fails+1)); fi

# run-instances needs a VPC with a subnet; the default VPC gives us both with
# public IP mapping already on, which is why the brief uses it.
VPC="$(aws ec2 describe-vpcs --filters Name=isDefault,Values=true \
       --query "Vpcs[0].VpcId" --output text)"
if [[ "$VPC" == "None" || -z "$VPC" ]]; then
  warn "no default VPC in $REGION - creating one"
  VPC="$(aws ec2 create-default-vpc --query "Vpc.VpcId" --output text)"
fi
ok "default VPC: $VPC"
state_set VPC_ID "$VPC"

# --- 5. Home IP -----------------------------------------------------------
# The security group allows SSH from one /32 only. Home IPs change, so refresh
# the recorded value here; scripts/update_ssh_ip.sh fixes the SG itself.
NOW_IP="$(curl -s --max-time 10 https://checkip.amazonaws.com | tr -d '\r\n')"
if [[ -z "$NOW_IP" ]]; then
  warn "could not read public IP from checkip.amazonaws.com"; fails=$((fails+1))
elif [[ "$NOW_IP" != "${MY_IP:-}" ]]; then
  warn "public IP changed (${MY_IP:-unset} -> masked). Updating state.env."
  warn "run scripts/update_ssh_ip.sh to fix the security group rule"
  state_set MY_IP "$NOW_IP"
else
  ok "public IP unchanged since last run"
fi

# --- 6. Repo hygiene ------------------------------------------------------
# A committed .pem or state.env would leak; confirm git is ignoring them.
# NOTE: `cd` first and pass a RELATIVE path. We export MSYS_NO_PATHCONV=1 for
# the AWS CLI's sake, which stops Git Bash rewriting /c/... into C:\..., so an
# absolute MSYS path handed to native git.exe is read as drive-root relative
# and silently misses. cd is a shell builtin, so no conversion happens.
(
  cd "$REPO_ROOT"
  for f in infra/state.env PROGRESS.md CLAUDE.md; do
    if git check-ignore -q "$f" 2>/dev/null; then ok "gitignored: $f"
    else warn "NOT gitignored: $f"; exit 1; fi
  done
) || fails=$((fails+1))

echo
if (( fails == 0 )); then ok "preflight passed with 0 problems"; else
  warn "preflight finished with $fails problem(s) - read the WARN lines above"; exit 1; fi
