# AWS Ops Lab — a mini Service Operations Centre

A small but real first-line operations environment on AWS, built to learn service
monitoring and incident response by running one, rather than reading about it.

A Python web service runs on an EC2 Linux instance behind Nginx. It is watched
**from the inside** by CloudWatch (CPU, memory, disk, logs) and **from the
outside** by Grafana Cloud synthetic HTTP checks from three countries. Both
alert by email. Every alert has a runbook whose commands were executed on the
server before being written down.

The lab has been running continuously since 14 November 2026.

---

## Architecture

```
A user, or a Grafana probe in Mumbai / Frankfurt / Calgary
        |
        |  HTTP :80
        v
   Elastic IP  ──────────  a public address that survives a stop/start
        |
        v
   Security group  ──────  :80 from anywhere, :22 from one /32 only
        |
        v
 ┌─ EC2 t3.micro · Ubuntu 24.04 · ap-southeast-2 ──────────────┐
 │                                                              │
 │   nginx        0.0.0.0:80        public reverse proxy        │
 │     │                                                        │
 │     │ proxy_pass                                             │
 │     v                                                        │
 │   gunicorn     127.0.0.1:5000    localhost only, 2 workers   │
 │     │                                                        │
 │     v                                                        │
 │   Flask app    /  and  /health                               │
 │                                                              │
 │   systemd      restarts the app on failure and at boot       │
 │   CW agent     memory + disk metrics, ships nginx logs       │
 └──────────────────────────────────────────────────────────────┘
        |
        | instance role — no AWS keys stored on the server
        v
   CloudWatch  ──>  4 alarms  ──>  SNS topic  ──>  email
```

**Why two monitoring systems.** CloudWatch sees inside the box but cannot tell
you whether a user can reach the service — if the instance lost its route to the
internet, every metric would stay green while the site was unreachable. Grafana
tests the actual outcome from three continents. Each is blind to what the other
catches.

---

## What is monitored

| Signal | Source | Alerts when |
|---|---|---|
| CPU | `AWS/EC2 CPUUtilization` | > 80% for 2 × 5 min |
| Memory | `CWAgent mem_used_percent` | > 85% for 5 × 1 min |
| Disk (`/`) | `CWAgent disk_used_percent` | > 80% for 5 × 1 min |
| Instance health | `AWS/EC2 StatusCheckFailed` | ≥ 1 for 2 × 1 min |
| Site reachable | Grafana synthetic check, 3 probes, every 2 min | failed executions in a 5 min window |
| Site responsive | Grafana latency | average latency over threshold |

Memory and disk need the CloudWatch agent: the hypervisor produces the free EC2
metrics and sits below the guest OS, so it can measure CPU time and disk I/O
from outside but cannot see how much RAM the guest considers used, or how full
a filesystem is.

---

## Repository map

| Path | What is in it |
|---|---|
| `infra/` | 12 numbered, idempotent Bash + AWS CLI scripts, `00_preflight` → `11_dashboard` |
| `server/` | Nginx site, systemd unit, CloudWatch agent config, setup scripts |
| `app/` | The Flask app and pinned requirements |
| `runbooks/` | One per alert, RB-01 … RB-07 |
| `scripts/` | Health checks (Bash + PowerShell), resource check, log triage, secret scanner |
| `comms/` | Status-update templates for talking to people during an outage |
| `incidents/` | Priority matrix and the incident log |
| `templates/` | Blameless incident-report template |
| `docs/` | Grafana setup, alert-path test results, and the troubleshooting log |

**Start with [`docs/troubleshooting-log.md`](docs/troubleshooting-log.md).** It
records five real failures hit while building this, with the symptom, the
diagnosis and the fix. It is the most useful file here.

---

## Runbooks

One page per alert, same table every time: *Alert · Impact and priority · First
checks · Diagnose · Fix · Verify · Escalate · Communicate · Close.*

Every command in them has been run on this server. A command in a runbook that
has never been executed is a guess, and you find out it was wrong at the worst
possible moment.

| | Alert | Priority |
|---|---|---|
| [RB-01](runbooks/RB-01-site-down.md) | Site down | P1 |
| [RB-02](runbooks/RB-02-slow-responses.md) | Slow responses | P2 |
| [RB-03](runbooks/RB-03-high-cpu.md) | High CPU | P2 |
| [RB-04](runbooks/RB-04-high-memory.md) | High memory | P2 |
| [RB-05](runbooks/RB-05-disk-almost-full.md) | Disk almost full | P2 |
| [RB-06](runbooks/RB-06-instance-unhealthy.md) | Instance unhealthy | P1 |
| [RB-07](runbooks/RB-07-suspicious-scanning.md) | Suspicious scanning in logs | P3 |

Priorities follow user impact, not how alarming the metric looks: P1 ack 5 min /
restore 30, P2 ack 15 min / restore 2 h, P3 same-day review, P4 next working day.

---

## Measured results

| Test | Result |
|---|---|
| Reboot recovery | HTTP 200 again **~25 s** after `systemctl reboot`; systemd boot 9.9 s |
| Alert path, end to end | All 4 alarms forced to ALARM and allowed to recover. Alarm history shows *"Successfully executed action"* on **both** transitions for all 4 — 8 emails |
| IMDSv2 enforcement | IMDSv1 → **HTTP 401**, IMDSv2 → **HTTP 200** |
| Probe latency | Mumbai ~308 ms, Calgary ~314 ms, Frankfurt ~506 ms |
| Secret scanner | Caught **7 of 7** planted patterns in a bait file |

### A real incident: a nine-day false alarm

The Grafana latency alert fired continuously from 28 November to 7 December and
sent **36 emails**. Nothing was wrong — the service was up the whole time and all
four CloudWatch alarms stayed OK.

The threshold had been set to 400 ms, below the service's own normal baseline of
about 408 ms. The server is in Sydney and one probe is in Frankfurt, roughly
16,500 km away, which alone sees ~506 ms; the three-probe average sits just above
the threshold permanently.

Two lessons, both of which cost nothing to learn second-hand:

- **Set a threshold from the observed baseline, not from a number that sounds
  reasonable.** Watch what normal looks like first.
- **An alert that is always firing is worse than no alert.** It carries no
  information and it teaches you to ignore the channel. Had the site genuinely
  gone down in those nine days, the real alert would have arrived in an inbox
  already being skimmed past.

---

## Security decisions

- **No AWS keys on the server.** An IAM role is attached via an instance profile;
  credentials are short-lived and rotate automatically.
- **IMDSv2 required** (`HttpTokens=required`). IMDSv1 answered an unauthenticated
  GET, which is the path an SSRF bug uses to steal instance credentials — the
  mechanism behind the 2019 Capital One breach. Verified: v1 returns 401.
- **SSH from one address only.** Port 22 is restricted to a single `/32`.
  `auth.log` recorded a failed password attempt from an unknown IP within hours
  of launch.
- **gunicorn binds to `127.0.0.1`**, so the application is unreachable from the
  internet except through Nginx.
- **Encrypted EBS, delete-on-termination**, so teardown leaves no orphaned volume.
- `scripts/scan_secrets.sh` runs before every commit and is tested against
  planted secrets rather than assumed to work.

---

## Cost

Zero out of pocket. The account is on the AWS Free plan, where spend limits are
enforced by policies that stop services rather than bill.

Not everything here is literally free, though: AWS has charged for every public
IPv4 address since February 2024, about $0.005/hour, so the Elastic IP draws on
project credits even while attached. A zero-spend budget at $0.01 exists as a
backstop.

---

## Reproducing it

Needs AWS CLI v2, Bash, SSH and an IAM user that is **not** root.

```bash
cp infra/state.env.example infra/state.env   # then fill in your values
bash infra/00_preflight.sh                   # read-only checks
bash infra/01_budget.sh                      # cost tripwire first
bash infra/02_iam_role.sh
bash infra/03_security_group.sh
bash infra/04_keypair.sh
bash infra/05_instance.sh
bash infra/06_elastic_ip.sh
bash infra/07_deploy_server.sh
bash infra/08_cloudwatch_agent.sh
bash infra/09_sns.sh
bash infra/10_alarms.sh
bash infra/11_dashboard.sh
```

Every script is idempotent — safe to re-run, and each checks whether a resource
exists before creating it. The order matters: the cost guard comes first, then
identity and network, then the machine, then the app, then monitoring, because
each layer depends on the one below it.

**Region note.** The lab runs in `ap-southeast-2` (Sydney) rather than Mumbai.
This AWS account was created with the new sign-up experience, which pins a
project to one AWS-assigned region and denies every other region through a
service control policy that cannot be edited. India maps to Sydney and
`ap-south-1` is not offered at all. The full diagnosis is entry 1 of the
troubleshooting log.

---

## What is not done

- **The four outage drills are designed and documented but not executed.** The
  alert path has been tested end to end by forcing each alarm, and reboot
  recovery has been measured, but the break-and-fix scenarios have not been run,
  so `incidents/incidents.md` has no rows yet.
- No HTTPS — there is no domain name, so no certificate.
- One server in one Availability Zone. A reboot is an outage.
- `infra/99_teardown.sh` is not written yet.

## What I would change for production

HTTPS with a real domain. Two or more instances across Availability Zones behind
a load balancer, in an Auto Scaling group. SSM Session Manager instead of open
SSH. SSO with a scoped role rather than a long-lived access key. Terraform, so
changes can be planned and drift detected. A real on-call rotation instead of one
email address. And log retention beyond seven days, with searchable queries.
