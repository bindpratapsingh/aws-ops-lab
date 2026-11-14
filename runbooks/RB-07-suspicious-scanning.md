# RB-07 — Suspicious scanning in web logs

**Alert source:** No automatic alert. This runbook is triggered by running `scripts/log_triage.py` — on a schedule, or because high CPU (RB-03) or a traffic spike pointed at one IP.

Every command below has been run on this server at least once. **Tested.**

| Step | What to do |
|---|---|
| **Alert** | Manual. `sudo python3 /home/ubuntu/deploy/log_triage.py` reports IPs probing sensitive paths. |
| **Impact and priority** | **P3** when it is blind scanning with no successful access — review the same day, no user impact. **Escalate to P2/P1** if a sensitive path returned **200**, or if the volume is degrading the service. |
| **First checks (2 min)** | `ssh -i ~/.ssh/aws-ops-lab.pem ubuntu@<ELASTIC_IP>`<br>`sudo python3 /home/ubuntu/deploy/log_triage.py /var/log/nginx/access.log`<br>And the rotated log, if it exists:<br>`sudo python3 /home/ubuntu/deploy/log_triage.py /var/log/nginx/access.log.1`<br>Read three things: total requests, the status-code mix, and which IPs hit sensitive paths. |
| **Diagnose** | **The question that decides everything: did anything sensitive return 200?**<br>`sudo grep -E "/\\.env\|/\\.git\|wp-login\|wp-admin\|phpmyadmin" /var/log/nginx/access.log \| awk '{print $9, $7, $1}' \| sort \| uniq -c \| sort -rn \| head -20`<br>A `404` on `/.env` means they found nothing. A `200` means they got something — that is a real finding.<br>**How noisy is one IP?**<br>`sudo awk '{print $1}' /var/log/nginx/access.log \| sort \| uniq -c \| sort -rn \| head -10`<br>**What did the worst IP actually ask for?**<br>`sudo grep "<IP>" /var/log/nginx/access.log \| awk '{print $6, $7, $9}' \| sort \| uniq -c \| sort -rn \| head -20`<br>**Is it a scanner or a person?** Check the user agent:<br>`sudo awk -F'"' '{print $6}' /var/log/nginx/access.log \| sort \| uniq -c \| sort -rn \| head`<br>**Any sign of real authentication attempts?** This server has no login, so any such attempt is noteworthy:<br>`sudo grep -c "POST" /var/log/nginx/access.log`<br>Also check SSH, which is a different attack surface:<br>`sudo grep -c "Failed password" /var/log/auth.log` |
| **Fix** | For blind scanning with only 404s: **no action**. This is constant background noise on every public IP, and the correct response is to confirm it failed and record it. Reacting to it is wasted effort.<br>If the volume is hurting the service, the options — none deployed here, to stay free — are nginx rate limiting (`limit_req`), fail2ban, or AWS WAF (which costs money and needs a load balancer or CloudFront). |
| **Escalate to Security when** | **1.** A sensitive path returned **200** — something was actually exposed.<br>**2.** One IP keeps hammering the server, enough to affect availability.<br>**3.** It looks like a real login or exploit attempt rather than a blind scan: POSTs to auth endpoints, SQL or shell metacharacters in URLs, or requests tailored to software we actually run.<br>Hand over: the sanitized IPs, the paths, the status codes, timestamps in IST, and what was and was not successful. |
| **Communicate** | Normally nothing external — telling users about routine scanning is noise and causes needless alarm. If something was genuinely exposed, that is a security incident with its own disclosure path, not a status-page update. |
| **Close** | If anything was flagged, write `incidents/SEC-001-scanner-traffic.md`: which paths, how many IPs (sanitized to the first two octets), the status codes proving nothing succeeded, the escalate-or-not decision and why, plus the mitigations considered and not deployed. |

## What the scanners are looking for

`log_triage.py` flags these paths because they are the highest-value mistakes on the internet:

| Path | What they hope to find |
|---|---|
| `/.env` | A Laravel/Node environment file — frequently contains database passwords and **AWS access keys** in plain text |
| `/.git` | An exposed git directory, which lets them download the entire source code including its history |
| `/wp-login.php`, `/wp-admin` | WordPress logins, for password guessing |
| `/phpmyadmin` | A database admin console left open to the internet |

None of these exist on this server, so every one of them returns 404. That is the point: the scan is automated, untargeted, and sprays the same list at every IPv4 address in existence. **Being scanned is not an incident. Being scanned successfully is.**

## Why this is worth doing even when the answer is "nothing"

Two reasons. First, the only way to know a scan failed is to look at the status codes — and "we checked, everything returned 404" is a materially different statement from "we assume we're fine". Second, it establishes what normal looks like. If this server's logs are usually 95% background 404s, then a sudden run of 200s on odd paths stands out immediately. A baseline is what makes an anomaly visible.
