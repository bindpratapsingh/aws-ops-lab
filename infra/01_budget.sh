#!/usr/bin/env bash
# 01_budget.sh - create a zero-spend budget as a cost tripwire.
# Why: the lab should cost nothing, so ask AWS to email the moment ACTUAL
# spend passes one cent. It is a smoke alarm, not a spending cap.
# Creates: AWS Budgets budget "aws-ops-lab-zero-spend" + 1 email subscriber.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_state ACCOUNT_ID ALERT_EMAIL

BUDGET_NAME="aws-ops-lab-zero-spend"

# Idempotent: if the budget is already there, stop. Re-creating would error.
if aws budgets describe-budget --account-id "$ACCOUNT_ID" \
     --budget-name "$BUDGET_NAME" >/dev/null 2>&1; then
  ok "budget already exists: $BUDGET_NAME"
  state_set BUDGET_NAME "$BUDGET_NAME"
  exit 0
fi

# A MONTHLY COST budget of 0.01 USD. Budgets has no "zero" limit, so one cent
# is the smallest meaningful tripwire: any real spend blows straight past it.
BUDGET_JSON=$(cat <<JSON
{
  "BudgetName": "$BUDGET_NAME",
  "BudgetLimit": { "Amount": "0.01", "Unit": "USD" },
  "TimeUnit": "MONTHLY",
  "BudgetType": "COST"
}
JSON
)

# ACTUAL (not FORECASTED) over 100% of the limit -> email me.
# FORECASTED would cry wolf on a brand-new account with no history.
NOTIF_JSON=$(cat <<JSON
[
  {
    "Notification": {
      "NotificationType": "ACTUAL",
      "ComparisonOperator": "GREATER_THAN",
      "Threshold": 100,
      "ThresholdType": "PERCENTAGE"
    },
    "Subscribers": [
      { "SubscriptionType": "EMAIL", "Address": "$ALERT_EMAIL" }
    ]
  }
]
JSON
)

info "creating budget $BUDGET_NAME (0.01 USD monthly, alert at 100% ACTUAL)"
# Budgets is a global service reached via us-east-1; no --region needed.
if aws budgets create-budget \
     --account-id "$ACCOUNT_ID" \
     --budget "$BUDGET_JSON" \
     --notifications-with-subscribers "$NOTIF_JSON"; then
  ok "budget created: $BUDGET_NAME"
  state_set BUDGET_NAME "$BUDGET_NAME"
else
  # The brief allows this to fail: a Free-plan account cannot be charged
  # anyway, so a missing budget is not worth blocking the lab for.
  warn "could not create the budget. Recording it and moving on."
  warn "note this in docs/troubleshooting-log.md"
  exit 0
fi
