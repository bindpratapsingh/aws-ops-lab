# Status update templates

Who these are for: whoever is affected or asking - users, a manager, a channel.
Not engineers. Keep them short, factual and on time.

Times are IST. On the server everything is UTC; convert before sending.

---

## 1. Investigating - send within the acknowledge target

> We're aware the demo service has been unavailable since **HH:MM IST** and are
> investigating. Next update by **HH:MM IST**.

Send this before you know the cause. That is the point of it: it tells people
the problem is seen and owned. Waiting until you have an answer is the most
common mistake, and it is why people start asking "is anyone looking at this?"

---

## 2. Update - send at the time you promised

> Cause identified: **<one plain sentence>**. A fix is in progress.
> Next update by **HH:MM IST**.

If you still do not know the cause when the update is due, **send it anyway**:

> We're still investigating the cause of the outage that began at **HH:MM IST**.
> Next update by **HH:MM IST**.

A missed update time costs more trust than bad news does.

---

## 3. Resolved

> Service restored at **HH:MM IST** after **N minutes** of impact.
> A full incident report will follow.

Only send this once you have verified it yourself from outside - a 200 from the
health check, or the resolved alert. "It looks fine now" is not verification.

---

## Rules

**Always say four things:**

1. **What is affected** - name the service, not the component. "The demo
   service", not "gunicorn".
2. **Since when** - a real timestamp in IST, not "for a while".
3. **What we are doing** - "investigating", "a fix is in progress", "monitoring".
4. **When the next update will come** - an actual time, and then meet it.

**Never guess the cause.** "We think it might be the database" becomes the
accepted story within minutes, and it is very hard to retract. If you do not
know, say you are investigating. An early wrong cause is worse than no cause,
because people start acting on it.

**Distinguish down from slow.** "Unavailable" and "responding slowly" are
different experiences and different levels of alarm. RB-01 and RB-02 exist as
separate runbooks for the same reason.

**No internal detail.** CPU percentages, process names and stack traces belong
in the incident report. Outside, they only prompt questions you then have to
answer during an incident.

**No blame, ever.** Not the vendor, not a teammate, not "a bad deploy by X".
The report is blameless; so are the updates.
