# Alert path tests

Purpose: prove the whole chain works - **CloudWatch alarm -> SNS topic ->
email** - before relying on it during a drill or a real incident. An alarm that
changes colour on a console but never reaches a human is not monitoring.

Method: force each alarm into ALARM with `set-alarm-state`, then read the
alarm's own **Action** history to confirm SNS actually accepted the message.
Each alarm then returns to OK by itself at the next evaluation, which tests the
recovery notification too.

```bash
aws cloudwatch set-alarm-state --alarm-name <name> \
  --state-value ALARM --state-reason "Test of alert path"

aws cloudwatch describe-alarm-history --alarm-name <name> \
  --history-item-type Action --max-records 4
```

## Results - 2026-11-15, times in IST

SNS subscription state at time of test: **Confirmed** (not PendingConfirmation).

| Alarm | ALARM action | OK action | SNS result |
|---|---|---|---|
| `aws-ops-lab-high-cpu` | 00:32:05 | 00:33:07 | Successfully executed action |
| `aws-ops-lab-high-memory` | 00:32:07 | 00:33:16 | Successfully executed action |
| `aws-ops-lab-disk-almost-full` | 00:32:09 | 00:33:17 | Successfully executed action |
| `aws-ops-lab-instance-unhealthy` | 00:32:11 | 00:33:14 | Successfully executed action |

All four alarms were back in **OK** immediately afterwards, because the real
metric never actually breached - `set-alarm-state` only overrides the state
until the next evaluation.

Every alarm is wired to the same topic on **both** `--alarm-actions` and
`--ok-actions`, which is why each one produced two messages. **8 emails in
total.**

## Why the OK notification matters as much as the ALARM one

Without it you learn that something broke but never that it recovered, so
every alert has to be chased manually to find out whether it is still a
problem. Worse, an alert with no matching resolution trains people to ignore
the inbox. The drills in Phase 7 measure recovery from the OK message, which
only works because both directions are wired up.

## What this test does NOT prove

It proves the **delivery path**: alarm -> SNS -> inbox. It does not prove the
**thresholds** are right, because the metric never actually moved. Only a real
drill does that - which is what Phase 7 is for. Forcing a state is a test of
the plumbing, not of the judgement built into the alarm.
