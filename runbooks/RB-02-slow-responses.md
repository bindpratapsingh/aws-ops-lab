# RB-02 — Slow responses

**Alert source:** Grafana Cloud Synthetic Monitoring — "Latency" alert on `aws-ops-lab-home`. Fires when average response time across both probes stays above 2000 ms.

Every command below has been run on this server at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | Grafana: latency above 2 s on `aws-ops-lab-home`. |
| **Impact and priority** | **P2** — the site works but feels broken. Acknowledge within 15 min, restore within 2 hours. It becomes **P1** if responses pass the 10 s check timeout, because then the check fails and users see errors rather than slowness. |
| **First checks (2 min)** | 1. Measure it yourself from outside: `bash scripts/health_check.sh http://<ELASTIC_IP>/` — the line ends with `SLOW` above 2 s.<br>2. Slow from both probes, or one? One slow probe is a network-path problem, not a server problem.<br>3. Dashboard `aws-ops-lab`: are CPU, memory or disk also high? |
| **Diagnose** | `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>`<br>`bash /home/ubuntu/deploy/resource_check.sh` — disk, memory, top processes and service state in one view.<br>**The key test — compare the two endpoints:**<br>`curl -s -o /dev/null -w "slash=%{time_total}s\n" --max-time 10 http://localhost/`<br>`curl -s -o /dev/null -w "health=%{time_total}s\n" --max-time 10 http://localhost/health`<br>**`/` slow but `/health` fast** → the server is fine; the problem is in the `/` code path or something it calls.<br>**Both slow** → the server itself is saturated; go to RB-03 or RB-04.<br>`ls -la /tmp/slow_mode` — in this lab that flag file makes `/` sleep 4 s on purpose (the drill switch).<br>`journalctl -u app -n 30 --no-pager` |
| **Fix** | `/tmp/slow_mode` present and unwanted → `rm /tmp/slow_mode`<br>App wedged → `sudo systemctl restart app` (restores service but destroys the evidence — capture `journalctl` first).<br>Server saturated → fix the resource problem first via RB-03 / RB-04 / RB-05. |
| **Verify** | `curl -s -o /dev/null -w "%{time_total}s\n" --max-time 10 http://localhost/` → under 1 s<br>`bash scripts/health_check.sh http://<ELASTIC_IP>/` → no `SLOW`<br>Wait for Grafana's resolved email. |
| **Escalate** | Escalate if responses stay above 2 s while the resource and app checks come back clean, or if the cause looks like an external dependency rather than this server. |
| **Communicate** | P2: Investigating, then Resolved. Say "slow", not "down" — they are different user experiences, and conflating them costs trust. |
| **Close** | Row in `incidents/incidents.md` + incident report. Record whether 2 s was the right threshold. |

## Why the timeout is 10 s but the alert is 2 s

The check times out at 10 seconds and alerts on latency over 2 seconds. That gap is deliberate: a 4-second response is **slow**, not **down**. If the timeout were 2 s, a merely slow site would fail the check, the site-down alert would fire instead, and the responder would open the wrong runbook. Keeping "degraded" separate from "unavailable" is the whole reason for having two alerts.

## Why `/health` is the most useful command here

`/health` returns immediately and touches nothing else. `/` is the path with the dependency. So comparing them splits the problem in one step: if the cheap endpoint is fast while the expensive one is slow, the machine is healthy and the fault is in that specific code path. If both are slow, suspect the machine. Having a deliberately trivial health endpoint is what makes that test possible.
