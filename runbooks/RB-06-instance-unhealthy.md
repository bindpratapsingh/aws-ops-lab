# RB-06 — Instance unhealthy

**Alert source:** CloudWatch alarm `aws-ops-lab-instance-unhealthy` — `AWS/EC2 StatusCheckFailed`, Maximum over 60 s, at or above 1 for 2 consecutive periods (2 minutes). Missing data is treated as **breaching**.

Every command below has been run at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | CloudWatch → SNS `ops-alerts` → email. Grafana's site-down alert will usually fire too. |
| **Impact and priority** | **P1** — the instance itself is unhealthy, so the service is almost certainly down. Acknowledge within 5 min, restore within 30, update every 30. |
| **First checks (2 min)** | 1. **Which check failed?** This decides everything:<br>`aws ec2 describe-instance-status --instance-ids <INSTANCE_ID> --query "InstanceStatuses[0].[InstanceStatus.Status,SystemStatus.Status]" --output text`<br>2. Is the site down from outside? `bash scripts/health_check.sh http://<ELASTIC_IP>/`<br>3. Is the instance even running? `aws ec2 describe-instances --instance-ids <INSTANCE_ID> --query "Reservations[0].Instances[0].State.Name" --output text` |
| **Diagnose** | **System status failed** → the problem is AWS's host, not anything I did: host hardware, host power, or network reachability. I cannot fix it from inside.<br>**Instance status failed** → the problem is inside my instance: kernel panic, exhausted memory, a corrupted filesystem, or a misconfigured network.<br>Read the console, which works even when SSH does not:<br>`aws ec2 get-console-output --instance-id <INSTANCE_ID> --output text \| tail -50`<br>Then try SSH: `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>` — and if it connects, `sudo dmesg -T \| tail -30` and `journalctl -p err -n 30 --no-pager`. |
| **Fix** | **System status failed** → `aws ec2 stop-instances` then `aws ec2 start-instances`. A stop/start moves the instance to a **different physical host**, which a reboot does not. That is the fix for a bad host.<br>**Instance status failed** → `aws ec2 reboot-instances --instance-ids <INSTANCE_ID>`, and if that fails, stop/start.<br>**Important:** the Elastic IP survives a stop/start, which is exactly why this lab uses one — the auto-assigned public IP would not, and every URL and runbook command would break. |
| **Verify** | `aws ec2 wait instance-status-ok --instance-ids <INSTANCE_ID>`<br>`bash scripts/health_check.sh http://<ELASTIC_IP>/` → 200<br>`ssh ... 'systemctl is-active app nginx'` → `active active` (both are enabled at boot, so they should come back on their own).<br>Alarm returns to **OK**; Grafana sends its resolved email. |
| **Escalate** | Escalate if a stop/start does not clear a system-status failure, or if the instance will not boot. For a system-status failure that persists, the next step is AWS Support — on a Basic support plan, that means the AWS Health Dashboard rather than a ticket. |
| **Communicate** | P1: Investigating within 5 minutes, Update every 30, Resolved when verified. If it is an AWS host failure, say "an infrastructure fault with our hosting provider" — accurate, and not blame-shifting. |
| **Close** | Row in `incidents.md` + incident report. A host failure is nobody's mistake; the useful follow-up question is how long recovery took and whether it should have been automatic. |

## System check vs instance check

Two different checks, two different owners:

| | **System status check** | **Instance status check** |
|---|---|---|
| Watches | AWS's physical host and network | The guest OS inside my instance |
| Typical cause | Host hardware or power failure, lost network connectivity | Kernel panic, out of memory, corrupt filesystem, bad network config |
| Whose problem | **AWS's** | **Mine** |
| Fix | Stop/start (moves to a new host) | Reboot, or fix the OS |

A plain **reboot does not help a system check failure**, because the instance comes back on the same unhealthy host. A **stop/start** does, because it is placed on a new one. Knowing which of the two failed turns this from guesswork into a decision.

## Why missing data is "breaching" here, and "missing" everywhere else

The other three alarms treat missing data as `missing` — if the CloudWatch agent restarts, a gap in `mem_used_percent` means "I don't know", not "something is wrong", and paging on that would be crying wolf.

This alarm is the opposite. If the instance dies hard, it **stops publishing status checks at all**. Treating that silence as `missing` would mean the alarm goes quiet at exactly the moment the instance is most broken. So here, no news is bad news — silence is itself the signal.
