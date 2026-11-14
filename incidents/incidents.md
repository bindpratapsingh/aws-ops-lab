# Incident log

Every drill and every real incident in this lab, with measured times.
All timestamps are IST. The server runs UTC; times here are converted.

## Priority definitions

| Priority | Meaning | Acknowledge | Restore | Update cadence |
|---|---|---|---|---|
| **P1** | Service down for users | 5 min | 30 min | every 30 min |
| **P2** | Degraded - slow responses, or high disk / memory / CPU | 15 min | 2 hours | at start and end |
| **P3** | No user impact - a self-healed crash, or scanning with no successful access | same day review | - | none |
| **P4** | A request or a question | next working day | - | none |

## How the times are measured

These are not estimates. Each one comes from a recorded source:

- **Started** - from the server: a `journalctl` line such as `Stopping app.service`
  or `Main process exited`, or the `stat` time of the file the drill creates.
- **Detected** - for CloudWatch, the ALARM transition in
  `aws cloudwatch describe-alarm-history --history-item-type StateUpdate`.
  For Grafana, the time on the alert email.
- **Resolved** - the alarm returning to OK, the first HTTP 200 under 2 s in the
  drill poller, or the Grafana resolved email.
- **Time to detect (TTD)** - Detected minus Started. This measures the
  monitoring, not the responder.
- **Time to recover (TTR)** - Resolved minus Started. This is what users feel.

## Log

| ID | Alert | Priority | Started | Detected | Resolved | TTD | TTR | Target met? |
|---|---|---|---|---|---|---|---|---|
| _(filled in during Phase 7 drills)_ | | | | | | | | |
