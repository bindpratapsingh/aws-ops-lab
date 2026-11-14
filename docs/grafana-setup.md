# Grafana Cloud synthetic monitoring - what was actually configured

This is the **outside-in** view of the service. CloudWatch watches the server
from the inside; Grafana checks the site the way a user would, from other
continents. At Irdeto this is the role Pingdom plays.

Why both are needed: if the instance lost its route to the internet, every
CloudWatch metric would keep arriving and every alarm would stay green, while
no real user could reach the site. Only an external probe catches that. The
reverse is also true - Grafana cannot see memory or disk filling up until it
causes a visible failure.

## The check

| Setting | Value |
|---|---|
| Name | `aws-ops-lab-home` |
| Type | API Endpoint -> HTTP |
| Target | `http://<ELASTIC_IP>/` |
| Frequency | 2 minutes |
| Timeout | 10 seconds |
| Valid status codes | `200` |
| SSL options | Ignore SSL (this lab is HTTP only - no certificate exists) |
| Regexp validation | Source `Body`, expression `Status: OK`, **Invert ticked** |

### The regex field is inverted, and it matters

The UI label reads *"Check fails if condition matches regexp"*. Left alone,
`Status: OK` would fail the check **whenever the site is healthy** - precisely
backwards. Ticking **Invert** makes it "fail if the body does **not** match",
which is the intended behaviour.

The body check exists because a status code alone is a weak signal. A `200`
only proves something answered on port 80. If gunicorn had died and nginx
served a default page with a 200, the status check would still pass. Matching
on `Status: OK` proves the **Flask app** answered, not merely the web server.

## Probes

Verified from the server side rather than from the Grafana UI, by reading the
nginx access log out of CloudWatch Logs:

```bash
aws logs filter-log-events --log-group-name /aws-ops-lab/nginx/access \
  --filter-pattern '"synthetic-monitoring"' --start-time <epoch-ms>
```

| Probe | Source IP (sanitized) | Observed latency |
|---|---|---|
| Mumbai, IN (AWS) | `35.154.x.x` | ~308 ms |
| Frankfurt, DE (AWS) | `3.123.x.x` | ~506 ms |
| Calgary, CA (AWS) | `40.176.x.x` | ~314 ms |

User agent recorded on every probe request:

```
synthetic-monitoring-agent/v0.70.0 (linux amd64; ...;
  +https://github.com/grafana/synthetic-monitoring-agent)
```

Cadence confirmed: each probe requests `/` every 2 minutes and receives `200`.

## Alerts

| Alert | Condition | Maps to |
|---|---|---|
| Failed Checks | at least N probe executions fail in the last 5 min | `runbooks/RB-01-site-down.md` |
| Latency | average latency above 2000 ms over 5 min | `runbooks/RB-02-slow-responses.md` |

Notifications go to an email contact point created by Grafana
(**Synthetic Monitoring email**) with a matching notification policy on
`namespace = synthetic_monitoring`.

### Why the timeout (10 s) is five times the latency alert (2 s)

The gap is deliberate. A response taking 4 seconds should be reported as
**slow**, not **down**. If the timeout were 2 seconds, a merely degraded site
would fail the check outright, the site-down alert would fire instead of the
latency alert, and whoever responded would open the wrong runbook and start
looking for a dead process that is actually running fine.

Keeping "degraded" and "unavailable" as separate signals is the entire reason
there are two alerts and two runbooks.

### Why more than one probe

A single probe cannot tell "the site is down" apart from "this probe's own
network is broken". Requiring failures from multiple probes before alerting is
what stops one bad network path from paging someone at 3 a.m. That is also why
the Failed Checks threshold counts executions rather than firing on the first
failure.

## Free tier

Grafana Cloud's free tier allows 100,000 synthetic check executions per month.
At one check every 2 minutes: 2 probes = ~44,600/month, 3 probes = ~66,960/month.
Both are within the limit, so this stays free either way.
