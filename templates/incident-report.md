# INC-XXX - <short title>

> Blameless. The purpose is to find what in the **system** allowed this, not who
> did it. If a person could cause this outage by making an ordinary mistake,
> the system is the problem.

**Summary (one sentence):**
<What broke, for whom, for how long.>

**Impact:**
- Who or what was affected:
- Duration of impact:
- What users would have seen:

## Timeline (IST)

| Time | Event | Source |
|---|---|---|
| | | |

Every row needs a source: a journalctl line, an alarm history entry, an email
timestamp, or a poller line. If there is no source, mark it as an estimate.

## Detection

- **Which alert fired:**
- **Time to detect:**
- **Did the right alert fire?** If something else caught it first, say so.
- **Would this have been caught at 3 a.m. with nobody watching?**

## Root cause (5 whys)

1. Why did <the symptom> happen?
2. Why?
3. Why?
4. Why?
5. Why?

**Root cause:**

Stop at the point where the answer becomes a system or process decision, not a
person. "Because an engineer ran the wrong command" is not a root cause; "because
a destructive command needed no confirmation" is.

## Resolution

- What was done:
- How it was verified:
- Who did it:

## Status updates sent

| Time (IST) | Message |
|---|---|
| | |

## What went well

-

## What to improve

-

## Action items

| Action | Owner | Due date |
|---|---|---|
| | | |

Actions must be specific and owned. "Improve monitoring" is not an action item;
"add an alert for X at threshold Y" is.
