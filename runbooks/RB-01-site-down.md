# RB-01 — Site down

**Alert source:** Grafana Cloud Synthetic Monitoring — "Failed checks" on `aws-ops-lab-home`. Fires when the HTTP check fails from both probes on two consecutive runs (about 4 minutes).

Every command below has been run on this server at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | Grafana: site-down on `aws-ops-lab-home`. Email to the alert address. |
| **Impact and priority** | **P1** — the demo service is unreachable for everyone. Acknowledge within 5 min, restore within 30, update every 30. |
| **First checks (2 min)** | 1. Confirm it is really down, from outside: `bash scripts/health_check.sh http://<ELASTIC_IP>/` — `000` means no answer at all; `502` means the server is up but the app is not.<br>2. Second opinion: is the CloudWatch alarm `aws-ops-lab-instance-unhealthy` also in ALARM? If yes the **instance** is the problem — use RB-06 instead.<br>3. Open the `aws-ops-lab` dashboard and look for a CPU, memory or disk spike at the alert time. |
| **Diagnose** | Log in: `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>`<br>`curl -sS -I --max-time 5 http://localhost/ \| head -3` — **502** means nginx is alive but cannot reach gunicorn.<br>`systemctl is-active app nginx` — which of the two is dead?<br>`systemctl status app --no-pager \| head -5`<br>`journalctl -u app -n 30 --no-pager` — why did it stop? Look for `code=killed`, `code=exited`, or a Python traceback.<br>`sudo tail -20 /var/log/nginx/error.log` — `connect() failed (111: Connection refused) while connecting to upstream` confirms gunicorn is not listening.<br>`sudo ss -tlnp \| grep -E ":80\|:5000"` — who is actually listening? |
| **Fix** | `app` inactive → `sudo systemctl start app`<br>`nginx` inactive → `sudo nginx -t && sudo systemctl start nginx`<br>App starts then dies again → read `journalctl -u app -n 50 --no-pager` and fix the cause before restarting a third time.<br>SSH itself will not connect → the instance or network is the problem; go to RB-06. |
| **Verify** | `curl -sS -I --max-time 5 http://localhost/ \| head -1` → `HTTP/1.1 200 OK`<br>From the laptop: `bash scripts/health_check.sh http://<ELASTIC_IP>/` → `200`, under 2 s.<br>Wait for Grafana's **resolved** email. |
| **Escalate** | Escalate if the app will not stay running after two restarts, the instance is unreachable by SSH, or restore will miss the 30-minute P1 target. In this lab I am the only responder, so "escalate" means writing the handover: alert time, what I tried, current state. |
| **Communicate** | **Investigating** template from `comms/status-updates.md` within 5 minutes, **Update** every 30 minutes, **Resolved** when verified. Never guess the cause in a status update. |
| **Close** | Add the row to `incidents/incidents.md`, write `incidents/INC-00N-*.md` from `templates/incident-report.md`, and fix this runbook wherever a step was wrong or missing. |

## Why 502 and not 504

Nginx is a reverse proxy. The browser talks to nginx on port 80; nginx talks to gunicorn on `127.0.0.1:5000`.

- **502 Bad Gateway** — nginx got no valid response at all. The upstream refused the connection, i.e. nothing is listening on 5000. This is what a stopped `app.service` looks like.
- **504 Gateway Timeout** — nginx connected fine, but gunicorn did not answer within the proxy timeout. The app is running but stuck or far too slow.

502 means "the process is gone"; 504 means "the process is alive but hanging". They lead to different fixes, which is why the distinction matters.

## The blind spot worth knowing

The Grafana check runs every 2 minutes. An outage shorter than that can finish before a single check ever fails — so this alert would never fire. That is exactly what happens in Drill 1a, where systemd restarts the app about 5 seconds after a SIGKILL. The gap is real: external checks cannot see anything briefer than their own interval. `journalctl -u app` is what proves the crash happened.
