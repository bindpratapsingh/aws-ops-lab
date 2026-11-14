# RB-03 — High CPU

**Alert source:** CloudWatch alarm `aws-ops-lab-high-cpu` — `AWS/EC2 CPUUtilization`, Average over 300 s, above 80% for 2 consecutive periods (about 10 minutes).

Every command below has been run on this server at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | CloudWatch → SNS `ops-alerts` → email. |
| **Impact and priority** | **P2** if the site still responds normally — acknowledge within 15 min, restore within 2 hours. **P1** if responses are also slow or failing, because then users are affected. |
| **First checks (2 min)** | 1. Are users actually affected? `bash scripts/health_check.sh http://<ELASTIC_IP>/`<br>2. Dashboard `aws-ops-lab`: a flat plateau (stuck loop or real load) or a spike (one-off job)?<br>3. **Check CPU credits.** This is a burstable `t3.micro` in `standard` mode: once credits run out it is throttled to its baseline, so the site gets slow while CPU still reads high. CloudWatch → EC2 → `CPUCreditBalance`. |
| **Diagnose** | `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>`<br>`uptime` — load average. On 2 vCPUs a 1-minute load at or above 2 means fully busy.<br>`ps -eo pcpu,pmem,comm --sort=-pcpu \| head -6` — what is actually burning CPU?<br>`bash /home/ubuntu/deploy/resource_check.sh`<br>`journalctl -u app -n 30 --no-pager` — a restart loop shows up as repeated "Booting worker".<br>`sudo tail -50 /var/log/nginx/access.log` — a traffic surge, or one IP hammering the server? If one IP dominates, see RB-07. |
| **Fix** | A runaway process that is **not** the app → identify it first, then `sudo kill <pid>` only once you know what it is.<br>gunicorn spinning → `sudo systemctl restart app`<br>Genuine traffic → this single `t3.micro` is simply at capacity. That is a capacity decision, not an incident fix. Record it and move on. |
| **Verify** | Alarm `aws-ops-lab-high-cpu` returns to **OK** (allow ~10 min for two 5-minute periods to clear) and the OK email arrives.<br>`uptime` load average falling. |
| **Escalate** | Escalate if CPU stays above 80% with no identifiable process, or if credits are exhausted and the only fix is a larger instance — that is a spend decision someone else owns. |
| **Communicate** | Only if users are affected. "The service is responding slowly" is honest; "CPU is high" is internal detail nobody outside needs. |
| **Close** | Row in `incidents.md` + incident report. Record whether 80% for 10 minutes was a useful threshold or just noise. |

## Why the period is 300 s, not 60 s

Basic EC2 monitoring publishes `CPUUtilization` every **5 minutes**. Detailed 1-minute monitoring costs money, and this lab forbids it. An alarm with a 60-second period watching a metric that only arrives every 300 seconds would spend most of its life in `INSUFFICIENT_DATA` and would fire unpredictably. **The alarm period has to match how often the data actually arrives** — this is the single most common reason a CloudWatch alarm "doesn't work".

## Why CPU alone is a weak signal here

High CPU is not automatically a problem: a server at 90% CPU serving every request in 200 ms is doing its job well. What matters is whether users feel it. That is why the first check is the health check, not the graph — and why the alarm is P2 until the user-facing symptom is confirmed.
