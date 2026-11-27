# Shared status labels

Every agent uses the same four labels, so a report from one can be compared with another.

| Label | Meaning | When to use |
|---|---|---|
| confirmed | evidence seen, fresh, from the source itself | timestamp inside the freshness limit AND source read directly |
| degraded | partly working or partly evidenced | some inputs fresh, some missing or failing |
| stale | evidence exists but is older than its limit | timestamp older than the limit for that source |
| unknown | no evidence | source not visible, feed missing, or only silence. Silence is never "resolved" |

## Rules
1. No evidence means `unknown`, never `confirmed`.
2. A failed or missing delivery is reported as its own item, separate from the thing being reported on.
3. Something is closed only with fresh evidence or the owner's confirmation.
4. No money figures in reports. Describe money in words (over its limit, due this week).
5. Safety items first, then routine-impacting, then info.
