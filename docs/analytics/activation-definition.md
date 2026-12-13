# Activation — first counted reply within 1 day

**Status: proposed.** The install events this definition needs are instrumented
in https://github.com/kbtest1/test-repo/pull/35, which stacks on #27
(`vorflux/slack-ai-app-analytics`). Nothing is tracked on `main` yet, so the
metric is computable only after #27 and #35 land and `ANALYTICS_API_KEY` and
`ANALYTICS_USER_SALT` are set. Event and property names below are the ones the
code emits at `9ac4f5c`, and the references name symbols instead of line
numbers, so they stay correct through stacked merges.

This definition covers the **activation** family named as uncovered in the
coverage inventory of https://github.com/kbtest1/test-repo/pull/28. It does not
edit #28's files and it does not assign an `M` number, because #28's index stops
at M10. It is called **A1** here.

The companion files are [activation-queries.sql](./activation-queries.sql) (the
reference query) and [activation-queries-check.sql](./activation-queries-check.sql)
(the self-checking fixture). Both read a table named `events` whose columns are
the documented properties, including `install_key`, `day`, and `first_reply_day`.
Run the check with
`sqlite3 /var/tmp/activation-kpi.db < docs/analytics/activation-queries-check.sql`;
the last row prints the assertion totals.

## Conventions this definition inherits

The conventions in #28's `metric-definitions.md` apply unchanged, and are
restated here only where activation differs:

- **Day boundary:** UTC calendar day, `YYYY-MM-DD`.
- **Day attribution:** an event belongs to the day its step *started*, never the
  day it finished. For a reply that is the day the handler attempt started,
  which `markFirstReply` records in `first_reply_day`.
- **Counting unit:** one install per `install_key`, and one first reply per
  install. Counts are distinct, not raw rows.
- **Exclusions:** test channel and test user ids are dropped before capture by
  `counts()` in `handlers/messageHandler.js`. The startup event has no channel
  and no user, so this exclusion cannot apply to it; see the limitations below.
- **Small samples:** fewer than 30 installs in a cohort is a small sample, and no
  percentage is published for it.
- **Sensitive data:** the install id is random, never a Slack id, and only its
  salted hash leaves the process.

## A1 — Install activation, 1 day (default)

| Field | Value |
| --- | --- |
| Definition | The share of installs that reached a first counted reply within 1 day of install. An install is activated when the first `reply_posted` for it carries `outcome = ok` and its `first_reply_day` is the install day or the next UTC calendar day. The install day is the `day` of that install's `first_run`. |
| Plain-words question | Of the workspaces that first started the app on a given UTC day, how many got a real answer in Slack within a day? |
| Numerator | Count of distinct `install_key` values whose earliest `first_reply_day` is 0 or 1 calendar days after the install's `first_run` day. |
| Denominator | Count of distinct `install_key` values with a `first_run` row whose day is in the window, with a non-null `install_key`. An install row without `install_key` is reported separately and never enters the denominator. |
| Cohort | Installs, grouped by their `first_run` day. There is no team split and no user split: `first_run` fires at startup, before any Slack event, so it carries no `team_id` and no `user_key`. Do not join on either. There is also no channel split, for the same reason. |
| Reporting window | One row per install day and window variant. A day is final for the 1-day variant once the next UTC day is complete, and for the 7-day variant once the seventh following day is complete. Report a day only when it is final, and label an unfinalised day `incomplete` rather than publishing a lower value. A trailing cohort total is a report-layer sum of the daily rows. |
| Events and properties needed | `first_run` with `day` and `install_key`; `ts` is the fallback day when `day` is absent. `reply_posted` with `install_key`, `first_reply_day`, and `outcome`. No journey is excluded: `source` is `message` or `slash_command`, and both count. No other event is read. |
| Salt prerequisite | `install_key` exists only when `ANALYTICS_USER_SALT` is set. `recordFirstRun()` calls `hashUserKey(installId, userSalt())`, and `identify()` does the same through `currentInstallKey()`, which hashes the marker's install id with the same salt; `hashUserKey` returns `undefined` for an empty salt. With no salt, `first_run` carries no `install_key`, `reply_posted` carries none either, and the metric is not computable. Never substitute `team_id`, `user_key`, or the capture `distinct_id`, which is not stored as a property. |
| Source of truth today | None. No `first_run` event and no install marker exist on `main`, and Slack history cannot show a first start. |
| Source of truth after instrumentation | Event store, `first_run` joined to the first `first_reply_day` on `install_key`. |

**Default:** the 1-day variant. Publish it as the activation number. The 7-day
variant is a diagnostic, not a second headline.

## A1-7 — Install activation, 7 days (variant)

| Field | Value |
| --- | --- |
| Definition | The same metric with the window widened to 7 days: the first counted reply's `first_reply_day` is 0 to 7 calendar days after the install day. |
| Numerator | Count of distinct `install_key` values whose earliest `first_reply_day` is between 0 and 7 calendar days after the install's `first_run` day, inclusive. |
| Denominator | Same as A1. |
| Cohort | Same as A1. |
| Reporting window | Same as A1, but a day is final 7 days after the cohort day. |
| Why it exists | It separates a slow install from an install that never activates. The gap between A1-7 and A1 is the count of installs that took 2 to 7 days to get a first answer. A wide gap points at onboarding friction, such as the bot not being invited to a channel on day one. |
| Use | Report A1 as the activation number and A1-7 beside it as the split of slow and fast installs. Do not switch the default to A1-7 to make the number look larger. |

## Exact event shape at `9ac4f5c`

| Event | Properties used here | What the code does |
| --- | --- | --- |
| `first_run` | `day`, `install_key`, `ts` | Fires from `analytics.recordFirstRun()` in `src/index.js`, before `app.start()`. The install marker is claimed first, so a restart over the same marker emits nothing. The properties are built by `identify()` and `recordFirstRun()`: `install_key` and `day`, plus `team_id` and `user_key` only when the caller passes them. At startup the caller passes neither, so both are absent. |
| `reply_posted` | `install_key`, `first_reply_day`, `outcome`, `source`, `ts` | Every counted reply emits it. `markFirstReply({ at: startedAt })` runs only for counted traffic with `outcome = ok`, writes `first_reply_day` to the marker once, and returns it so this one event carries it. |

Two properties of that shape matter for every query and fixture:

- **`first_run` has no `source` property.** The branch's allow-list includes
  `source` and every message-derived event sets it, but `recordFirstRun()` does
  not set it, so a `first_run` row holds `NULL` there. Do not filter
  `first_run` on `source = 'startup'`: no such row exists. Identify the event by
  `event_name` only. For the same reason, do not expect `team_id`, `user_key`,
  `channel`, or `request_id` on it.
- **`first_reply_day` is the attempt's start day, not the send time.** The
  handler passes `startedAt`, the instant the attempt began, so a reply posted
  after UTC midnight stays on its start day, as this repository requires. The
  query compares `first_reply_day` with the `first_run` day and never reads the
  `ts` of `reply_posted`.

## Small samples

- Under 30 installs in a window: label the row `small sample` and publish no
  percentage. The query still returns the arithmetic in `activation_pct`, so a
  reviewer can see the value, and returns `NULL` in `publishable_pct` so a
  dashboard cannot show it by accident.
- Zero installs in a window: print `n/a`, never `0%`. A day with no installs has
  an undefined rate, not a rate of zero. The query sets `sample = 'n/a'` and both
  percentage columns to `NULL`.
- The denominator for a small-sample check is installs, not replies. One install
  with one reply is `100.0%` arithmetically and still `small sample`.
- Report the install count beside every value, finalised or not.

## What the number cannot tell you

- **Who activated.** `first_run` carries no `user_key`, so activation cannot be
  attributed to a person. Do not join an install to a `user_key` from a later
  event and call that person the activator; the first reply may come from a
  different member of the workspace.
- **Which workspace activated.** `first_run` carries no `team_id`. `reply_posted`
  does, but an unactivated install has no reply row, so a `team_id` split would
  silently drop the failures and overstate the rate. Per-team activation is not
  computable from these events.
- **Wall-clock hours to first reply.** Only UTC days are recorded. "Within 1 day"
  therefore means a 0 or 1 calendar-day gap, which can be up to 47 hours and 59
  minutes of wall-clock time. A 24-hour threshold cannot be computed from the
  intended fields without reading the send time of `reply_posted`, which this
  repository forbids for attribution.
- **Whether a test install inflates the denominator.** `first_run` has no channel
  and no user, so `ANALYTICS_TEST_CHANNEL_IDS` and `ANALYTICS_TEST_USER_IDS`
  cannot suppress it. A developer install, or a smoke test that deletes the
  marker, is counted as an install. Leave `ANALYTICS_API_KEY` empty for smoke
  tests, or remove the test install from reports by hand.
- **Whether a restart is really a restart.** A restart with the marker in place
  emits nothing, so it is invisible here. A container recreated without a mounted
  `ANALYTICS_INSTALL_STATE_DIR` loses the marker and writes a new random install
  id, so the same deployment appears as a second install with a different
  `install_key`. That duplicate cannot be detected after the fact, because the
  install id is random per claim. An unstable marker inflates the denominator and
  lowers activation.
- **Whether the answer was good, read, or useful.** Activation counts a posted
  non-fallback reply, not a satisfied user. A fallback answer does not activate,
  because `markFirstReply` runs only for `outcome = ok`.
- **Installs that never enabled analytics.** An install with no
  `ANALYTICS_API_KEY`, or with no salt, produces no usable install row. The
  query reports `first_runs_without_install_key` so a salt gap is visible as
  `n/a`, not as zero activity.
- **History.** No event predates this branch, so there is nothing to backfill.
  Activation starts on the first day after deployment.
- **Retention and revenue.** A first reply says nothing about a second week of
  use or about willingness to pay. Those remain separate families.

## Decision it supports

- **Whether the install path delivers value.** A low A1 means installs start the
  app but never reach a first answer. That points at setup: is the bot invited to
  a channel, does someone know to mention it, does the app have the scopes it
  needs?
- **Whether an onboarding change worked.** Compare the 1-day value for the
  install days before and after the change, with the install count beside it, and
  read A1-7 to see whether the change moved installs from slow to fast.
- **Whether to invest in setup guidance before acquisition.** If most installs
  never activate, more installs do not help. Fix activation first.
- **Not** a growth or health metric on its own. Report it with the M2 reply
  success rate: an install can fail to activate because nobody asked, or because
  the reply path failed.

## Validation before this metric is called complete

1. **Reconcile the denominator.** Count `first_run` rows in the store and compare
   them with the number of distinct install markers, or with the deployment
   count when markers are stable. A difference is a marker problem, not traffic.
2. **Reconcile the numerator.** For one install, read the marker file and confirm
   that `first_reply_day` matches the `first_reply_day` on exactly one
   `reply_posted` row.
3. **Confirm the salt gate.** Run once without `ANALYTICS_USER_SALT` and confirm
   that `first_run` has no `install_key` and the query prints `n/a` with a
   non-zero `first_runs_without_install_key`, never `0%`.
4. **Confirm the restart rule.** Restart the app over the same marker and confirm
   that no second `first_run` row appears.
5. **Confirm counted-only replies.** Send a message from a configured test user
   and confirm that no `first_reply_day` is written, so the install stays
   unactivated.
6. **Recompute by hand.** For one install day, recompute A1 from raw rows and
   compare it with the query. A mismatch blocks publication.

## Open questions

- **Activation window.** 1 day is proposed as the default because the first
  session is where setup problems show. The owner must confirm it, and confirm
  that 7 days stays a diagnostic.
- **Install stability.** The metric is only as good as the marker. Decide whether
  production mounts `ANALYTICS_INSTALL_STATE_DIR`, and treat a lost marker as a
  known, unfixable duplicate.
- **Test installs.** Decide how a developer install is kept out of reports, since
  the event cannot carry a test flag at startup without a new property.
