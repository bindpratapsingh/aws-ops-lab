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
