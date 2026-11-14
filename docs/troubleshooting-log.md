# Troubleshooting log

Real problems hit while building this lab, with the symptom, the cause and the
fix. Written as they happened.

---

## 1. Every AWS command in Mumbai failed with "explicit deny in a service control policy"

**When:** Phase 0 preflight, 2026-11-14, before any resource existed.

**Symptom.** The first real AWS calls all failed the same way:

```
$ aws ec2 describe-vpcs --filters Name=isDefault,Values=true
An error occurred (UnauthorizedOperation) when calling the DescribeVpcs
operation: You are not authorized to perform this operation.
User: arn:aws:iam::<ACCOUNT_ID>:user/ops-lab-cli is not authorized to perform:
ec2:DescribeVpcs with an explicit deny in a service control policy
```

The IAM user had `AdministratorAccess`, so this was confusing at first.

**First useful observation.** Not everything failed. I probed each service:

| Call | Result |
|---|---|
| `iam get-user`, `iam list-roles` | allowed |
| `budgets describe-budgets` | allowed |
| `organizations describe-organization` | allowed |
| `ec2 *`, `cloudwatch *`, `sns *`, `logs *`, `ssm *` | DENIED by SCP |

The allowed ones are all **global** services. The denied ones are all
**regional**. That pointed at the region, not the service.

**Diagnosis.** `aws organizations describe-organization` showed the account is a
**member** of an organization it does not manage. Reading AWS's published
managed policies for the new sign-up experience showed why: the account was
created with **"Sign up for AWS (new)"**, so it is a *project* account inside an
AWS-managed organization, and AWS owns the SCPs - they cannot be edited. One of
them is:

```
"Sid": "RegionFloor",
"Effect": "Deny",
"NotAction": [ ...a few Bedrock actions... ],
"Resource": "*",
"Condition": { "StringNotEquals": { "aws:RequestedRegion": [
  "unspecified", "us-east-1", "{{selected-region}}", "us-west-2" ] } }
```

So everything outside the project's one selected region is denied. Two further
statements (`UsEast1Partitional`, `UsWest2Partitional`) cut us-east-1 and
us-west-2 down to a short service list, which leaves **only the selected
region** usable in practice.

**Confirming the selected region.** I probed `ec2 describe-availability-zones`
in nine regions. Exactly one answered:

```
us-east-1   denied        ap-southeast-1  denied      eu-central-1   denied
us-west-2   denied        ap-southeast-2  ALLOWED     ap-northeast-1 denied
ap-south-1  denied        eu-west-1       denied      ap-south-2     denied
```

AWS assigns the region from the contact-address country, and **India maps to
Asia Pacific (Sydney), `ap-southeast-2`**. Per AWS's own documentation the only
three project regions are `us-east-2`, `eu-north-1` and `ap-southeast-2`:
**`ap-south-1` is not offered at all**, and the region cannot be changed after
the project is created.

**Fix considered and rejected.** AWS documents an "activate advanced features"
option that allows selecting different regions. I did not use it: it is
**irreversible**, it hands over control of the whole AWS Organization and its
management account, and it **removes the account's spend limits**. The spend
limits are what make this lab provably free, so trading them away to move a lab
server closer would have been a bad deal.

**Fix applied.** Build the whole lab in **`ap-southeast-2` (Sydney)** instead of
`ap-south-1`. Before committing to it I checked the region really can host the
lab:

- `t3.micro` -> `FreeTierEligible = True`
- a default VPC exists
- the Ubuntu 24.04 AMI resolves from SSM
- CloudWatch, SNS, CloudWatch Logs and EC2 key pairs all answer, and are empty
- the Free-Tier project SCP's allowlist contains `ec2:*`, `cloudwatch:*`,
  `logs:*`, `sns:*`, `ssm:*`, `budgets:*` and `iam:*`
- `DenyIAMRestrictedActions` does **not** block `iam:CreateRole`,
  `iam:AttachRolePolicy` or `iam:CreateInstanceProfile`, so the instance role
  for the CloudWatch agent is still possible

The region is set in one place, `infra/lib.sh`, which exports
`AWS_DEFAULT_REGION` for every script, so this was a one-line change.

**What this costs.** About 150 ms more latency from India to the server. For a
monitoring lab that is irrelevant - and the Grafana check still runs from two
probes, which is the point of it.

**What I learned.** An `AdministratorAccess` policy is not the last word.
Permissions are the *intersection* of the identity policy and every SCP above
the account, so an org-level deny beats account-level admin every time. The
error message says which one denied you - reading it properly saved a lot of
guessing. And the pattern "all global calls work, all regional calls fail" is a
region problem, not a permissions problem.

---

## 2. `git check-ignore` wrongly reported that secrets were not ignored

**When:** Phase 0, first run of `infra/00_preflight.sh`.

**Symptom.** The preflight's repo-hygiene check failed on all three files, even
though `.gitignore` clearly lists them and `git status` was not showing them:

```
[WARN] NOT gitignored: infra/state.env
[WARN] NOT gitignored: PROGRESS.md
[WARN] NOT gitignored: CLAUDE.md
```

**Cause.** My own Windows workaround, turned against me. `infra/lib.sh` exports
`MSYS_NO_PATHCONV=1` so Git Bash stops rewriting arguments like
`/aws/service/...` into Windows paths - the AWS CLI needs that. But the check
passed an **absolute** MSYS path, `$REPO_ROOT/$f`, i.e.
`/c/Users/.../infra/state.env`, to `git.exe`, which is a native Windows
program. With conversion switched off, git reads a leading `/` as the root of
the current drive, looks for `C:\c\Users\...`, finds nothing, and reports "not
ignored". A false alarm in a secret check is the worst kind of bug: it trains
you to ignore the warning.

**Fix.** `cd` to the repo root in a subshell and pass a **relative** path.
`cd` is a shell builtin, so no path conversion is involved either way:

```bash
( cd "$REPO_ROOT"
  for f in infra/state.env PROGRESS.md CLAUDE.md; do
    git check-ignore -q "$f" || exit 1
  done )
```

**What I learned.** On Windows, a Bash script that shells out to native `.exe`
tools has two path worlds and you have to know which one each argument lands
in. Also: a check that can fail *open* is worth testing deliberately. I only
caught this because I ran the script and read the output instead of assuming it
worked - I later test the real secret scanner against a planted fake key for
the same reason.

---

## 3. SSH "Connection refused" straight after launch - it was my own network

**When:** Phase 1 acceptance check, right after the Elastic IP was attached.

**Symptom.** The instance passed both EC2 status checks (`running / ok / ok`),
but SSH failed instantly:

```
ssh: connect to host <ELASTIC_IP> port 22: Connection refused
```

**Why I did not blame the security group.** A security group is a *stateful
allow-list with no reject* - traffic it does not allow is silently dropped, so
a wrong security group makes ssh **hang and then time out**. "Connection
refused" is a TCP RST: something actively said no, immediately. So packets were
being rejected somewhere, not dropped. That ruled the security group out before
I changed anything.

**Things I checked first (all fine).**

```
instance public IP == the Elastic IP     yes
security group attached                  sg-... aws-ops-lab-sg
port 22 rule                             45.114.x.x/32  "SSH from Bind"
console output                           empty (not published yet on a new instance)
```

**The test that found it.** Instead of testing *my* server again, I tested
whether this laptop can reach **any** host on port 22:

```
$ curl -v telnet://github.com:22
* connect to 4.187.247.160 port 22 failed: Connection refused

$ curl -o /dev/null -w "%{http_code}" https://github.com/
200
```

github.com:22 refused as well, while 443 worked. So the block is on my side,
not in AWS. Widening the test:

| Outbound port | Result |
|---|---|
| 22 (SSH) | refused immediately (RST) |
| 80 (HTTP) | timed out after 8 s (dropped) |
| 443 (HTTPS) | works |

**Cause.** The network I was on only permits outbound HTTPS. Port 22 is
actively rejected and port 80 is dropped. Nothing was wrong with the instance
at all.

**Fix.** Move the laptop to a phone hotspot (mobile data), then re-point the
security group at the new public IP, because a different network means a
different address:

```
bash scripts/update_ssh_ip.sh
```

**Why this matters beyond "it works now".** Port 80 being blocked too would
have broken every `curl http://<EIP>/` health check from my laptop - but **not**
the lab itself: the Grafana Cloud probes reach the site from the public
internet, so monitoring would have kept reporting the site as healthy while I
could not open it. That is a real and useful distinction: "I cannot reach it"
is not the same as "it is down", and the first question on any site-down alert
is whether the problem is the service or the path to it.

**What I learned.** Refused vs timed out tells you *where* the failure is
before you touch anything: RST means something answered and rejected, a
timeout means something dropped it. And when one target fails, test a second,
known-good target before you start editing your own infrastructure.

---

## 4. Nginx served its default page for one second after reload

**When:** Phase 2, the first run of `setup_server.sh`.

**Symptom.** The script's own check, run immediately after installing the site
and reloading nginx, printed Ubuntu's default page instead of the app:

```
[server] local check through nginx:
HTTP/1.1 200 OK
<!DOCTYPE html>
```

Confusingly, `/health` returned the app's JSON correctly in the same run. When
I logged in a moment later and checked by hand, `/` was perfectly fine:

```
$ curl -i http://127.0.0.1/
HTTP/1.1 200 OK
Server: nginx
Status: OK - demo service
```

**Cause.** `systemctl reload nginx` is a **graceful** reload. The master
process loads the new configuration and starts new workers, but the **old
workers stay alive** to finish the requests they are already handling and only
then exit. My check fired in that overlap and was answered by an old worker
still running the previous config - the one that still had Ubuntu's default
site enabled.

**Fix.** Don't assert on the first reply after a reload. Poll until the new
config is actually the one answering:

```bash
for i in $(seq 1 10); do
  curl -sS --max-time 5 http://127.0.0.1/ | grep -q "Status: OK" && break
  [[ $i -eq 10 ]] && { echo "ERROR: / not served by the app"; exit 1; }
  sleep 1
done
```

On the next run it reported `new config live after 1s`.

**What I learned.** A graceful reload is a feature - it is why nginx can pick
up a new config with zero dropped requests - but it means "reload returned" is
not the same as "the new config is serving every request". Any check that runs
straight after a deploy has to wait for the new state, or it will lie to you in
both directions: a false failure here, and a false success if I had been
checking that something was *removed*.

---

## 5. curl returned HTTP 200 but exited non-zero on Git Bash

**When:** Phase 2 reboot test, while polling for the site to come back.

**Symptom.** The poller printed `http=200000` and never stopped, even though
the site was clearly back:

```
t+19s  http=000000
t+25s  http=200000     <- site IS up, but the loop did not break
```

The test was `[[ "$CODE" == "200" ]]`, and `CODE` was `200000`.

**Cause.** The command was:

```bash
CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 5 "$URL" || echo 000)
```

curl fetched the page, wrote `200` to stdout from `-w`, and then exited with
code **23** ("failed writing body") because of how `-o /dev/null` behaves in
this Git Bash build on Windows. A non-zero exit triggered the `|| echo 000`,
which appended `000` to the `200` already captured.

**Fix.** Treat the HTTP code as the source of truth and stop inferring success
from curl's exit status - keep them separate:

```bash
CODE=$(curl -s -o /dev/null -w "%{http_code}" --max-time 10 "$URL" 2>/dev/null)
CODE=${CODE:-000}        # empty only if curl produced nothing at all
```

`scripts/health_check.sh` is written this way for the same reason.

**What I learned.** `||` on a command substitution appends to the output
instead of replacing it, which quietly corrupts the value. And an exit status
and an HTTP status are two different facts: curl exits non-zero for transport
problems, and a 500 is a perfectly successful transport. Mixing them up is how
a monitoring script ends up reporting the wrong thing - exactly the bug you
least want in a tool whose whole job is telling you whether something is up.
