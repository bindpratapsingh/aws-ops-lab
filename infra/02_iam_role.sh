#!/usr/bin/env bash
# 02_iam_role.sh - the identity the EC2 instance uses to talk to CloudWatch.
# Why: so no AWS access key ever lands on the server. The instance assumes a
# role and gets short-lived credentials from the instance metadata service.
# Creates: IAM role ec2-cloudwatch-agent, the AWS-managed
# CloudWatchAgentServerPolicy attachment, and a same-named instance profile.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
state_load

ROLE_NAME="ec2-cloudwatch-agent"
PROFILE_NAME="ec2-cloudwatch-agent"
POLICY_ARN="arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"

# Trust policy: only the EC2 service may assume this role. Without this, the
# role exists but nothing can use it. This is the bit people forget.
TRUST_JSON='{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Principal": { "Service": "ec2.amazonaws.com" },
      "Action": "sts:AssumeRole"
    }
  ]
}'

# --- role ----------------------------------------------------------------
if aws iam get-role --role-name "$ROLE_NAME" >/dev/null 2>&1; then
  ok "role already exists: $ROLE_NAME"
else
  info "creating role $ROLE_NAME"
  aws iam create-role \
    --role-name "$ROLE_NAME" \
    --assume-role-policy-document "$TRUST_JSON" \
    --description "Lets the aws-ops-lab EC2 instance publish metrics and logs to CloudWatch" \
    --tags "Key=Project,Value=$PROJECT_TAG" >/dev/null
  ok "role created: $ROLE_NAME"
fi

# --- policy --------------------------------------------------------------
# Use the AWS-managed policy rather than hand-writing one: it is exactly the
# permission set the CloudWatch agent needs (PutMetricData, log streams, and
# reading the SSM config parameter), and AWS keeps it current.
if aws iam list-attached-role-policies --role-name "$ROLE_NAME" \
     --query "AttachedPolicies[?PolicyArn=='$POLICY_ARN'] | length(@)" --output text | grep -q '^1$'; then
  ok "policy already attached: CloudWatchAgentServerPolicy"
else
  info "attaching CloudWatchAgentServerPolicy"
  aws iam attach-role-policy --role-name "$ROLE_NAME" --policy-arn "$POLICY_ARN"
  ok "policy attached"
fi

# --- instance profile ----------------------------------------------------
# EC2 cannot be handed a role directly; it takes an *instance profile*, which
# is a container holding exactly one role. Extra indirection, but required.
if aws iam get-instance-profile --instance-profile-name "$PROFILE_NAME" >/dev/null 2>&1; then
  ok "instance profile already exists: $PROFILE_NAME"
else
  info "creating instance profile $PROFILE_NAME"
  aws iam create-instance-profile --instance-profile-name "$PROFILE_NAME" \
    --tags "Key=Project,Value=$PROJECT_TAG" >/dev/null
  ok "instance profile created"
fi

# Put the role inside the profile, unless it is already in there.
IN_PROFILE="$(aws iam get-instance-profile --instance-profile-name "$PROFILE_NAME" \
              --query "InstanceProfile.Roles[?RoleName=='$ROLE_NAME'] | length(@)" --output text)"
if [[ "$IN_PROFILE" == "1" ]]; then
  ok "role is already in the instance profile"
else
  info "adding role to instance profile"
  aws iam add-role-to-instance-profile \
    --instance-profile-name "$PROFILE_NAME" --role-name "$ROLE_NAME"
  ok "role added to instance profile"
  # IAM is eventually consistent and global. run-instances can fail with
  # "Invalid IAM Instance Profile name" if we launch immediately after this.
  info "waiting 10s for IAM to propagate"
  sleep 10
fi

state_set IAM_ROLE_NAME "$ROLE_NAME"
state_set INSTANCE_PROFILE_NAME "$PROFILE_NAME"
ok "done: role + policy + instance profile ready"
