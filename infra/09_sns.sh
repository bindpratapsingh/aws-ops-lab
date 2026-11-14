#!/usr/bin/env bash
# 09_sns.sh - the notification path every CloudWatch alarm fires into.
# Why: an alarm only changes state; it cannot send email by itself. SNS is the
# fan-out in between, so one topic can later feed email, SMS or a ticket tool.
# Creates: SNS topic "ops-alerts" + one email subscription (needs confirming).
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state ALERT_EMAIL

TOPIC_NAME="ops-alerts"

# create-topic is idempotent in SNS: calling it again returns the same ARN
# rather than erroring, so no existence check is needed here.
info "creating/looking up topic $TOPIC_NAME"
TOPIC_ARN="$(aws sns create-topic --name "$TOPIC_NAME" \
  --tags "Key=Project,Value=$PROJECT_TAG" --query "TopicArn" --output text)"
ok "topic: $(echo "$TOPIC_ARN" | sed -E 's/[0-9]{12}/<ACCOUNT_ID>/')"
state_set SNS_TOPIC_ARN "$TOPIC_ARN"

# --- subscription --------------------------------------------------------
# Look for an existing subscription to this address first. Subscribing twice
# would mean two emails per alert, which is how alert fatigue starts.
EXISTING="$(aws sns list-subscriptions-by-topic --topic-arn "$TOPIC_ARN" \
  --query "Subscriptions[?Endpoint=='$ALERT_EMAIL'].SubscriptionArn" --output text)"

if [[ -n "$EXISTING" && "$EXISTING" != "None" ]]; then
  if [[ "$EXISTING" == "PendingConfirmation" ]]; then
    warn "subscription exists but is still PendingConfirmation"
    warn "click 'Confirm subscription' in the AWS Notification email"
  else
    ok "email already subscribed and confirmed"
  fi
else
  info "subscribing the alert email"
  aws sns subscribe --topic-arn "$TOPIC_ARN" \
    --protocol email --notification-endpoint "$ALERT_EMAIL" >/dev/null
  ok "subscription requested - AWS has sent a confirmation email"
  warn "Bind must click 'Confirm subscription' (check Spam and Promotions)"
fi

# Report status without printing the address.
info "subscription status:"
aws sns list-subscriptions-by-topic --topic-arn "$TOPIC_ARN" \
  --query "Subscriptions[].{Protocol:Protocol,Status:SubscriptionArn}" --output text \
  | sed -E 's/arn:aws:sns:[^ \t]*/CONFIRMED/'
