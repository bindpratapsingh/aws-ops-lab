#!/usr/bin/env bash
# 05_instance.sh - launch the one EC2 instance this lab runs on.
# Why: a single t3.micro on Ubuntu 24.04 is the smallest thing that can host
# Nginx + gunicorn and still be free-tier eligible.
# Creates: 1 t3.micro instance, tagged Name/Project=aws-ops-lab, with an
# encrypted 8 GB gp3 root volume that is deleted when the instance terminates.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state SG_ID KEY_NAME INSTANCE_PROFILE_NAME

# --- idempotency ---------------------------------------------------------
# Only ever one instance. Look for a live one with our Project tag first, so
# re-running this script never quietly starts a second billable server.
EXISTING="$(aws ec2 describe-instances \
  --filters "Name=tag:Project,Values=$PROJECT_TAG" \
            "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query "Reservations[].Instances[].InstanceId" --output text)"
if [[ -n "$EXISTING" && "$EXISTING" != "None" ]]; then
  ok "instance already exists: $EXISTING"
  state_set INSTANCE_ID "$EXISTING"
  exit 0
fi

# --- AMI -----------------------------------------------------------------
# Canonical publishes the current Ubuntu AMI id in SSM Parameter Store, so we
# always get the latest patched image without hard-coding an id that rots.
SSM_PARAM="/aws/service/canonical/ubuntu/server/24.04/stable/current/amd64/hvm/ebs-gp3/ami-id"
info "resolving Ubuntu 24.04 AMI from SSM"
AMI_ID="$(aws ssm get-parameter --name "$SSM_PARAM" --query "Parameter.Value" --output text 2>/dev/null || echo "")"

if [[ -z "$AMI_ID" || "$AMI_ID" == "None" ]]; then
  # Fallback: ask EC2 directly for Canonical's newest matching image.
  # 099720109477 is Canonical's official AWS account id.
  warn "SSM lookup failed; falling back to describe-images"
  AMI_ID="$(aws ec2 describe-images --owners 099720109477 \
    --filters "Name=name,Values=ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*" \
              "Name=state,Values=available" \
    --query "sort_by(Images,&CreationDate)[-1].ImageId" --output text)"
fi
[[ -n "$AMI_ID" && "$AMI_ID" != "None" ]] || die "could not resolve an Ubuntu 24.04 AMI"
ok "AMI: $AMI_ID"
state_set AMI_ID "$AMI_ID"

# The root device name differs between AMIs (/dev/sda1 vs /dev/xvda). Using the
# AMI's own value means the block device mapping always lands on the root disk;
# a wrong name silently creates a SECOND volume instead of resizing root.
ROOT_DEV="$(aws ec2 describe-images --image-ids "$AMI_ID" \
            --query "Images[0].RootDeviceName" --output text)"
ok "root device: $ROOT_DEV"

# --- launch --------------------------------------------------------------
info "launching t3.micro"
INSTANCE_ID="$(aws ec2 run-instances \
  --image-id "$AMI_ID" \
  --instance-type t3.micro \
  --key-name "$KEY_NAME" \
  --security-group-ids "$SG_ID" \
  --iam-instance-profile "Name=$INSTANCE_PROFILE_NAME" \
  --metadata-options "HttpTokens=required,HttpEndpoint=enabled" \
  --credit-specification "CpuCredits=standard" \
  --block-device-mappings "DeviceName=$ROOT_DEV,Ebs={VolumeSize=8,VolumeType=gp3,Encrypted=true,DeleteOnTermination=true}" \
  --tag-specifications "$(tag_spec instance aws-ops-lab)" "$(tag_spec volume aws-ops-lab)" \
  --query "Instances[0].InstanceId" --output text)"
# Why each flag matters:
#   HttpTokens=required      -> IMDSv2 only. IMDSv1's unauthenticated GET is
#                               what SSRF bugs abuse to steal role credentials.
#   CpuCredits=standard      -> a burstable t3 can run in "unlimited" mode and
#                               bill for surplus CPU credits. standard throttles
#                               instead of charging. This is the cost guard.
#   Encrypted=true           -> encryption at rest, free, no reason not to.
#   DeleteOnTermination=true -> no orphaned volume quietly costing money after
#                               teardown. Forgotten EBS volumes are a classic.
ok "instance launched: $INSTANCE_ID"
state_set INSTANCE_ID "$INSTANCE_ID"

# --- wait ----------------------------------------------------------------
# Two separate things: "running" is the hypervisor's view; status-ok means both
# the system and instance health checks pass, i.e. the OS is actually up.
info "waiting for the instance to run (this takes a minute)"
aws ec2 wait instance-running --instance-ids "$INSTANCE_ID"
ok "state: running"
info "waiting for both status checks to pass (up to ~3 minutes)"
aws ec2 wait instance-status-ok --instance-ids "$INSTANCE_ID"
ok "status checks passed - the OS is up"

aws ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query "Reservations[0].Instances[0].{Type:InstanceType,AZ:Placement.AvailabilityZone,IMDSv2:MetadataOptions.HttpTokens,Credits:CpuOptions,State:State.Name}" \
  --output table
