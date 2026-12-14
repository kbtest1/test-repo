# Retention — keyed installs that return for a counted reply (D1 and D7)

**Status: proposed.** Retention needs the install events that are instrumented in
https://github.com/kbtest1/test-repo/pull/35, which stacks on #27
(`vorflux/slack-ai-app-analytics`). Nothing is tracked on `main` yet, so the
metric is computable only after #27 and #35 land and `ANALYTICS_API_KEY` and
`ANALYTICS_USER_SALT` are set. Event and property names below are the ones the
code emits at `e8bf1f76`, and the references name symbols instead of line
numbers, so they stay correct through stacked merges.

This definition covers the **retention** family, the next gap after the
activation family that [activation-definition.md](./activation-definition.md)
defines. It does not edit that file, `activation-queries.sql` or the activation
proof script, and it adds no commit to #35's branch. It is called **R1** (D1) and
**R7** (D7) here.

The companion files are [retention-queries.sql](./retention-queries.sql) (the
reference query), [retention-queries-check.sql](./retention-queries-check.sql)
(the self-checking fixture) and `slack-ai-app/scripts/proof-retention.mjs` (the
capture-wire proof, `npm run proof:retention`). All three read a table named
`events` whose columns are the documented properties. Run the check with
`sqlite3 /var/tmp/retention-kpi.db < docs/analytics/retention-queries-check.sql`;
the last row prints the assertion totals. Where the `sqlite3` CLI is absent, run
`python3 slack-ai-app/scripts/run-sqlite-check.py docs/analytics/retention-queries-check.sql`,
which executes the same file through Python's `sqlite3` module and prints the
same `|`-separated rows.

## Conventions this definition inherits

The conventions in #28's `metric-definitions.md` apply unchanged, and are
restated here only where retention differs:

- **Day boundary:** UTC calendar day, `YYYY-MM-DD`, read as
  `substr(ts, 1, 10)` from ISO-8601 UTC text.
- **Day attribution:** an install belongs to the day of its `first_run`, and a
  return belongs to the day its reply was **posted**, `substr(ts, 1, 10)` of
  that `reply_posted` row. A reply counts on exactly one day. This differs from
  activation, which attributes a reply to the day the handler attempt
  *started*; see the limitation on midnight in "What the number cannot tell
  you".
- **Counting unit:** one install per `install_key`, and at most one return per
  install per day. Counts are distinct, not raw rows, because an install can
  post many replies on many days.
- **Exclusions:** test channel and test user ids are dropped before capture by
  `counts()` in `handlers/messageHandler.js`, which reads the Slack ids on the
  incoming event and never sends them: the payload carries only `team_id` and a
  salted `user_key`. The exclusion therefore applies to the whole metric: a reply
  from a configured test channel or test user never reaches the store and can
  never be a return.
- **Small samples:** fewer than 30 installs in a cohort is a small sample, and no
  percentage is published for it.
- **Sensitive data:** the install id is random, never a Slack id, and only its
  salted hash leaves the process.

## The counted reply, reused unchanged from A1

Retention does not define a second kind of reply. The rule is the one A1
already publishes, quoted here word for word:

> Every counted reply emits it. `markFirstReply({ at: startedAt })` runs only for
> counted traffic with `outcome = ok`, writes `first_reply_day` to the marker
> once, and returns it so this one event carries it.

> A fallback answer does not activate, because `markFirstReply` runs only for
> `outcome = ok`.

For retention that means, and means only, the following:

- A reply counts when its `reply_posted` row carries `outcome = 'ok'`.
- A fallback reply is not a counted reply and is not a return. A workspace whose
  only answers were fallbacks did not return, even though it posted messages.
- Slack retries of a message ts already counted, and messages from a configured
  test channel or test user, never reach the store, so they cannot create a
  return row.
- No other event is a return. `message_received` alone is not a return, because
  a message can arrive and the handler can fail before any reply is posted.

## R1 — D1 return, the default

| Field | Value |
| --- | --- |
| Definition | The share of keyed installs on install day X that posted a counted reply on UTC day X+1. An install returns on D1 when it has at least one `reply_posted` row with `outcome = ok` whose day, `substr(ts, 1, 10)`, is exactly one calendar day after the install day. |
| Plain-words question | Of the workspaces that first started the app on a given UTC day, how many came back the next day and got a real answer again? |
| Numerator | Count of distinct `install_key` values with a `first_run` row on day X and a counted reply dated X+1. |
| Denominator | Count of distinct `install_key` values with a `first_run` row whose day is X, with a non-null `install_key`. An install row without `install_key` is reported separately as unkeyed and never enters the denominator or the rate. |
| Cohort | Installs, grouped by their `first_run` day. There is no team split and no user split: `first_run` fires at startup, before any Slack event, so it carries no `team_id` and no `user_key`. Do not join on either. |
| Window | Exactly one day: the offsets accepted are `[1, 1]` calendar days from the install day. A return on the install day itself (offset 0) is **not** D1, and a return on offset 2 is **not** D1. A reply dated before the install day, which clock skew can produce, is not a return. |
| Reporting window | One row per install day and window. A day is final for R1 once UTC day X+1 is complete. Report a day only when it is final, and label an unfinalised day `incomplete` rather than publishing a lower value. The reference query has no finality column, so the caller must drop the last install day for R1 (the last seven for R7) until its window is complete. A trailing cohort total is computed by summing `retained` and `installs` across days and dividing once, never by averaging the daily rates. |
| Events and properties needed | `first_run` with `day` and `install_key`; `ts` is the fallback day when `day` is absent. `reply_posted` with `install_key`, `outcome`, and `ts`, which supplies the return day. `first_reply_day` is **not** read: it exists only on the one reply that owns the install's first reply, so it cannot date a later return. No journey is excluded: `source` is `message` or `slash_command`, and both count. No other event is read. |
| Salt prerequisite | `install_key` exists only when `ANALYTICS_USER_SALT` is set. `recordFirstRun()` calls `hashUserKey(installId, userSalt())`, and `identify()` does the same through `currentInstallKey()`, which hashes the marker's install id with the same salt; `hashUserKey` returns `undefined` for an empty salt. With no salt, `first_run` carries no `install_key`, `reply_posted` carries none either, and the metric is not computable. Never substitute `team_id`, `user_key`, or the capture `distinct_id`, which is not stored as a property. |
| Source of truth today | None. No `first_run` event and no install marker exist on `main`, and Slack history cannot show a return visit. |
| Source of truth after instrumentation | Event store: `first_run` joined to the days of that install's counted `reply_posted` rows on `install_key`. |

**Default:** R1. Publish it as the retention number. R7 is the second reading,
not a variant that replaces it.

## R7 — D7 return

| Field | Value |
| --- | --- |
| Definition | The share of keyed installs on install day X that posted a counted reply on UTC day X+7. An install returns on D7 when it has at least one `reply_posted` row with `outcome = ok` dated exactly seven calendar days after the install day. |
| Numerator | Count of distinct `install_key` values with a `first_run` row on day X and a counted reply dated X+7. |
| Denominator | Same as R1. |
| Cohort | Same as R1. |
| Window | Exactly seven days: the offsets accepted are `[7, 7]`. |
| Reporting window | A day is final for R7 once UTC day X+7 is complete. Like R1, the query prints no finality label: the caller drops the last seven install days until their windows close. |
| Why it exists | D1 and D7 answer different questions. D1 says whether the first answer was good enough to bring someone back the next day; D7 says whether the workspace still reaches for the app a week later. A high D1 with a low D7 is a habit that did not form; a low D1 with a higher D7 is a workspace that returns weekly and is not a daily user. |
| Use | Report R1 and R7 side by side with their install counts. Do not replace D1 with a cumulative "returned within 7 days" figure: that number mixes the two and grows with the window. |

## Why the window is one day, not "within N days"

Activation counts a range (`elapsed BETWEEN 0 AND 1`), because "did it happen in
time" is the question. Retention counts one day at a time, because a cohort table
whose D1 value changes when its window is widened is not a cohort table: every
install that returned on day 2 would silently move into D1 and the printed value
would rise with the threshold, not with the product.

A cumulative "returned on at least one of days 1 to 7" figure is still useful,
but it is its own window row (`min_days = 1`, `max_days = 7`) over
`COUNT(DISTINCT install_key)`, labelled cumulative, and it is never called D1 or
D7. It is not the sum of the seven daily retained counts: that sum counts an
install that returns on two days twice and can exceed the denominator. This
reference query emits only the `1-day` and `7-day` rows, so the cumulative figure
is a one-line addition for whoever needs it, not a number this definition
publishes. The check file and the proof both prove the point: a copy of the query
with the D1 window widened to days 1 to 2 adds the day-2 returns to the D1
count, so the widened copy must print a different value. That copy is a control,
not a second definition.

## Unkeyed installs

An install row without `install_key` cannot be joined to any reply, so it can
neither be retained nor counted in the denominator. The query reports those rows
per install day as `first_runs_without_install_key` and prints `n/a` for the rate
on a day that has only unkeyed installs. Unkeyed installs are never mixed into
the rate: a day with 2 unkeyed installs and 0 keyed installs prints `0 installs`,
`n/a`, and `2` unkeyed, which is what a missing salt looks like.

## Exact event shape this definition reads

| Event | Properties used here | What the code does |
| --- | --- | --- |
| `first_run` | `day`, `install_key`, `ts` | Fires from `analytics.recordFirstRun()` in `src/index.js`, before `app.start()`. The marker is claimed first, so a restart over the same marker emits nothing. The row carries no `team_id`, no `user_key`, no `source`, no `channel`, and no `request_id`. |
| `reply_posted` | `install_key`, `outcome`, `ts` | Every counted reply emits it. `ts` is the capture instant, written by the shipped client from `now()` after the reply is posted, and is the only day a return can be read from. `first_reply_day` is present only on the reply that owns the install's first reply. |

One property of that shape matters for every query and fixture:

- **`reply_posted` has no per-reply day property.** The allow-list carries `day`,
  but `reply_posted` never sets it; the app records `first_reply_day` once and
  nothing else. Retention therefore reads the return day from the row's own `ts`,
  which is the send day. A `day` property set from the handler's `startedAt` on
  every `reply_posted` would make retention attribute a return to the attempt
  start day, exactly as activation does, and would remove the midnight
  difference described below. **That property is not sent today, so this
  definition does not assume it and no event was changed to add it.** The gap is
  recorded here and in the open questions instead.

## Small samples and `n/a`

- Under 30 keyed installs in a cohort: label the row `small sample` and publish
  no percentage. The query still returns the arithmetic in `retention_pct`, so a
  reviewer can see the value, and returns `NULL` in `publishable_pct` so a
  dashboard cannot show it by accident.
- Zero keyed installs in a cohort: print `n/a`, never `0%`. A day with no installs
  has an undefined rate, not a rate of zero. The query sets `sample = 'n/a'` and
  both percentage columns to `NULL`. This includes a day whose only installs are
  unkeyed.
- The denominator for the small-sample rule is installs, not replies. One install
  with one return is `100.0%` arithmetically and still `small sample`.
- Report the install count and the unkeyed count beside every value, finalised or
  not.

## What the number cannot tell you

- **Who returned.** `first_run` carries no `user_key`, so the cohort is
  install-level. `reply_posted` has a `user_key`, but an install that did not
  return has no row on that day, so a person-level rate would silently drop the
  failures. Per-person retention is not computable from these events.
- **Which workspace returned.** `first_run` carries no `team_id`, and a
  non-returning install has no reply row, so a `team_id` split would drop exactly
  the installs that failed to return. Per-team retention is not computable.
- **Wall-clock hours.** Only UTC days are recorded. A D1 return is 24 to 47 hours
  and 59 minutes after install, not "within 24 hours".
- **Midnight, and the difference from activation.** Activation attributes a
  reply to the day the attempt started, from `first_reply_day`. Retention
  attributes it to the day it was posted, from `ts`. A reply that starts at
  23:59:30 UTC and posts at 00:00:10 is the install day for activation and the
  next day for retention. On such a reply the two definitions can disagree by one
  day, and R1 can count a return that A1 credited to day 0. This is a property of
  the sent fields, not a choice, and it disappears only if `reply_posted` gains a
  day property.
- **Use without a reply.** A workspace that opens the app and gets a failure, or
  whose reply lands after the attempt fails, produces no counted reply. Retention
  is a value metric, not an activity metric.
- **Whether a return was a different person.** The return may come from a
  different member of the workspace; the install is the unit.
- **Whether the marker is stable.** A container recreated without a mounted
  `ANALYTICS_INSTALL_STATE_DIR` loses the marker and starts a new random install
  id, so the same deployment appears as a second install. That duplicate inflates
  the denominator with an install that cannot return and lowers retention. The
  duplicate cannot be detected after the fact.
- **Whether a test install is in the denominator.** `first_run` has no channel
  and no user, so `ANALYTICS_TEST_CHANNEL_IDS` and `ANALYTICS_TEST_USER_IDS`
  cannot suppress it. A developer install counts as an install that never
  returns. Keep `ANALYTICS_API_KEY` empty for smoke tests.
- **History.** No event predates this branch, so there is nothing to backfill.
  Retention starts on the first day after deployment, and R7 is not available
  until eight days after it.
- **Revenue.** A return says nothing about willingness to pay.

## Decision it supports

- **Whether the first answer was good enough.** A low D1 against a high A1 means
  workspaces got an answer but did not come back for another one. That points at
  answer quality, not at setup or acquisition.
- **Whether a change to the answer path worked.** Compare R1 for install days
  before and after the change, with the install count beside it.
- **Whether the app is a habit or a trial.** R1 and R7 together separate a daily
  habit, a weekly habit, and a one-off trial.
- **Not** a health metric on its own. Read it with the M2 reply success rate: an
  install can fail to return because nobody asked, or because a reply failed.

## Validation before this metric is called complete

1. **Reconcile the denominator.** Count distinct install markers per day and
   compare them with the keyed `first_run` rows plus the unkeyed count. A
   difference is a marker problem, not traffic.
2. **Confirm the day-0 rule.** Reply twice on the install day and confirm R1 does
   not move. A same-day return is not D1.
3. **Confirm the return rule.** Send one counted reply on X+1 and confirm R1 moves
   by exactly one install. Then widen the D1 window to 2 days in a copy and
   confirm the X+2 reply appears only in the copy.
4. **Confirm the counted-reply rule.** Send a fallback reply on X+1 and confirm R1
   does not move.
5. **Confirm the salt gate.** Run once without `ANALYTICS_USER_SALT` and confirm
   that `first_run` has no `install_key`, installs read `0`, the rate reads
   `n/a`, and `first_runs_without_install_key` is non-zero, never `0%`.
6. **Recompute by hand.** For one install day, recompute R1 and R7 from raw rows
   and compare the result with the query. A mismatch blocks publication.

## Open questions

- **Window shape.** This definition fixes D1 and D7 as single days. The owner must
  confirm that, and confirm that a cumulative "any of days 1 to 7" figure stays a
  separate `1..7` window row rather than a third published number.
- **A per-reply day property.** `reply_posted` has no `day`. Adding one from the
  handler's `startedAt` would align retention with activation's day-attribution
  rule and remove the midnight difference. That is an event change, so it belongs
  to a separate instrumentation decision, not to this definition.
- **Return signal.** A counted reply is used as the return because it is the value
  event. If the owner wants "opened or asked" retention, that needs
  `message_received` or `ask_ai_command_invoked` as the return event on the same
  cohort, and it is a different metric with a different meaning.
- **Install stability.** The same marker risk that affects A1 affects R1 and R7.
  Decide whether production mounts `ANALYTICS_INSTALL_STATE_DIR`.
