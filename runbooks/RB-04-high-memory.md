# RB-04 — High memory

**Alert source:** CloudWatch alarm `aws-ops-lab-high-memory` — `CWAgent mem_used_percent`, Average over 60 s, above 85% for 5 consecutive periods (5 minutes).

Every command below has been run on this server at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | CloudWatch → SNS `ops-alerts` → email. |
| **Impact and priority** | **P2** — no user impact yet, but the OOM killer is the next step and it will stop the app without warning. Acknowledge within 15 min, restore within 2 hours. **P1** the moment the app is killed. |
| **First checks (2 min)** | 1. Is the site still up? `bash scripts/health_check.sh http://<ELASTIC_IP>/`<br>2. Dashboard `aws-ops-lab`: is memory climbing steadily (a leak) or flat-high (just a busy server)? A steady climb that never falls is the shape of a leak.<br>3. Has anything already been killed? `journalctl -u app -n 30 --no-pager` |
| **Diagnose** | `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>`<br>`free -m` — read the **available** column, not `free`.<br>`ps -eo pcpu,pmem,comm --sort=-pmem \| head -6` — biggest consumers.<br>`bash /home/ubuntu/deploy/resource_check.sh`<br>**Did the OOM killer run?**<br>`sudo dmesg -T \| grep -i -E "out of memory\|oom-killer\|killed process" \| tail`<br>`journalctl -u app --no-pager \| grep -i -E "killed\|oom" \| tail` |
| **Fix** | App has leaked → `sudo systemctl restart app` (frees the memory immediately; capture `ps` output first so the evidence survives).<br>Something else is the hog → identify it before killing anything.<br>Repeated leaks → that is a code problem, not an ops fix. Record it and raise it. |
| **Verify** | `free -m` — available back above 15%.<br>Alarm `aws-ops-lab-high-memory` returns to **OK** and the OK email arrives.<br>`bash scripts/health_check.sh http://<ELASTIC_IP>/` → 200. |
| **Escalate** | Escalate if memory climbs again right after a restart (a fast leak), or if the OOM killer has already stopped the app more than once. |
| **Communicate** | Only if the app was killed and users saw errors. Otherwise this is internal. |
| **Close** | Row in `incidents.md` + incident report. If a leak is suspected, the follow-up action is a code fix, with an owner and a due date. |

## Why this alarm needs an agent at all

EC2 publishes CPU, disk I/O and network for free, because the **hypervisor** can see those from outside the virtual machine. It cannot see memory: how much RAM a guest OS considers used is a fact that exists only inside the guest. So there is no `AWS/EC2` memory metric to alarm on — the CloudWatch agent has to run inside the instance and report `mem_used_percent` as a **custom metric**. The same applies to disk *usage* (as opposed to disk I/O).

This is the single most common surprise for people new to CloudWatch: "why is there no memory graph?" There is, but you have to install something to produce it.

## Why "available" and not "free"

Linux deliberately uses spare RAM as cache, and hands it back the moment a process needs it. So `free` looks alarmingly small on a perfectly healthy server. **`available`** is the honest number — it is what a new process could actually get. `mem_used_percent` from the agent and the `available` column in `free -m` are two views of the same truth; judging by `free` would have you chasing a problem that does not exist.
