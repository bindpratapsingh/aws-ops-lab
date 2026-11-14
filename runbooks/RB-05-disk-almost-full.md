# RB-05 — Disk almost full

**Alert source:** CloudWatch alarm `aws-ops-lab-disk-almost-full` — `CWAgent disk_used_percent` for `path=/`, Average over 60 s, above 80% for 5 consecutive periods (5 minutes).

Every command below has been run on this server at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | CloudWatch → SNS `ops-alerts` → email. |
| **Impact and priority** | **P2** — nothing is broken at 80%, but a full root filesystem breaks everything at once: the app cannot write, nginx cannot log, and even logging in can fail. Acknowledge within 15 min, restore within 2 hours. **P1** at 100% or if writes are already failing. |
| **First checks (2 min)** | 1. How bad, and how fast? `df -h /`<br>2. Dashboard `aws-ops-lab`: a steady climb (logs growing) or a step change (one big file appeared)? The shape tells you which fix applies.<br>3. Is the site still up? `bash scripts/health_check.sh http://<ELASTIC_IP>/` |
| **Diagnose** | `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>`<br>`df -h /`<br>**Find the space — biggest directories first:**<br>`sudo du -xh --max-depth=2 /var \| sort -h \| tail`<br>`sudo du -xh --max-depth=2 / 2>/dev/null \| sort -h \| tail`<br>**Find individual large files:**<br>`sudo find / -xdev -type f -size +100M -exec ls -lh {} \; 2>/dev/null`<br>**Deleted-but-still-held files** (space not returned because a process still has the handle open — `df` shows full while `du` does not):<br>`sudo lsof +L1 2>/dev/null \| head` |
| **Fix** | A known junk file → `sudo rm /path/to/file`<br>Logs have grown → `sudo journalctl --vacuum-time=3d`, and check nginx log rotation with `ls -la /var/log/nginx/`<br>Package cache → `sudo apt-get clean`<br>Space held by a deleted file → restart the process holding it; `rm` alone will not return the space.<br>**Never** delete something you cannot identify. Move it aside first if unsure. |
| **Verify** | `df -h /` — back under 80%.<br>Alarm `aws-ops-lab-disk-almost-full` returns to **OK** and the OK email arrives.<br>`bash scripts/health_check.sh http://<ELASTIC_IP>/` → 200. |
| **Escalate** | Escalate if the disk refills quickly after clean-up (something is writing hard and needs a code or config fix), or if the real answer is a bigger volume — that is a spend decision. |
| **Communicate** | Only if users were affected. A disk at 85% that was cleaned up is a note, not an announcement. |
| **Close** | Row in `incidents.md` + incident report. If logs caused it, the follow-up action is rotation or retention, with an owner. |

## Why 80% and not 95%

80% is a **warning**, not a crisis. The entire value of this alarm is the time it buys: at 80% on an 8 GB disk there is still well over a gigabyte free, which is plenty of room to investigate calmly. At 95% the disk can fill while you are still reading the alert, and a full root filesystem is far harder to fix than a nearly-full one — you may not even be able to write the file you need to fix it. Alert thresholds should be set where you still have options.

## Why `/` only, and not every mount

The CloudWatch agent config collects `disk_used_percent` for `resources: ["/"]` — deliberately not `"*"`. Ubuntu mounts every installed snap as its own loopback filesystem, and each one is permanently **100% full** by design, because a squashfs image is exactly the size of its contents. Collecting `*` would therefore produce a stream of permanently-breaching metrics for mounts that are perfectly healthy, create a separate paid custom metric for every one of them, and bury the one number that actually matters.
