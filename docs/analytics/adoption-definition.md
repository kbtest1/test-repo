# Adoption — active teams, active people, new teams

**Status: proposed.** Every event this definition reads is instrumented in
https://github.com/kbtest1/test-repo/pull/27 (branch
`vorflux/slack-ai-app-analytics`, head `a112056`). This branch stacks on that
head, so the definition can read the event shape that #27 sends and nothing
else. Nothing is tracked on `main` yet, so every metric below is computable only
after #27 lands and `ANALYTICS_API_KEY` is set.

This definition covers the **adoption** family named as the largest remaining
verified gap in the coverage inventory of
https://github.com/kbtest1/test-repo/pull/28. It does not edit #28's files and
it does not assign an `M` number, because #28's index stops at M10. The metrics
are called **A-D1**, **A-W1**, **A-N1**, and **A-P1** here.

The companion files are [adoption-queries.sql](./adoption-queries.sql) (the
reference statements) and [adoption-queries-check.sql](./adoption-queries-check.sql)
(the self-checking fixture). The wire proof is
`slack-ai-app/scripts/proof-adoption.mjs`, run with `npm run proof:adoption`.

## Conventions this definition inherits

The conventions in #28's `metric-definitions.md` apply unchanged, and are
restated here only where adoption differs:

- **Day boundary:** UTC calendar day, `YYYY-MM-DD`.
- **Day attribution:** the event's own `ts` in UTC, so
  `substr(ts, 1, 10)` is the day. No event in #27 carries a separate `day`
  property, so there is nothing else to read and nothing to fall back to. One
  consequence is named under A-D1: two messages from one team that straddle UTC
  midnight count on two different days.
- **Dedupe:** a team counts once per day however many messages it sends, and a
  person counts once per team per day however many messages they send. Every
  count is `DISTINCT`, never a raw row count.
- **Counting unit:** one `message_received` row is one message. A team is active
  on a day when it emitted at least one `message_received` that day. No other
  event makes a team active.
- **Exclusions:** test channel and test user ids are dropped before capture by
  `counts()` in `handlers/messageHandler.js`. The reference statements also drop
  the configured ids, because a store can hold rows from before the lists were
  set. A row with no `team_id` cannot be counted as a team and is excluded; a
  `/ask-ai` command is not a message and does not make a team active.
- **Sensitive data:** only `team_id` and the salted 32-character `user_key`
  leave the process. The statements never read a raw Slack id, and no statement
  prints one.

## A-D1 — Daily active teams

| Field | Value |
| --- | --- |
| Definition | Distinct `team_id` values that emitted at least one `message_received` on a UTC day. |
| Plain-words question | How many workspaces used the bot on this day? |
| Numerator | The metric itself: `COUNT(DISTINCT team_id)` per day. |
| Denominator | None. It is a count, not a rate. The statement also prints `message_events`, the raw `message_received` row count of the day, so a reader sees breadth and depth side by side. |
| Cohort | Teams. No user split: see A-P1. |
| Reporting window | One row per UTC day that carries at least one `message_received`. A day with no message prints no row. It is never printed as `0`, because a day without messages is not evidence that no team was active. |
| Events and properties needed | `message_received` with `team_id` and `ts`. |
| Day attribution | `substr(ts, 1, 10)` of `message_received`. A message received at `23:59:50Z` is on that day and a message received at `00:00:05Z` the next morning is on the next day, even when both come from one team. |
| Source of truth today | None. No event is on `main`, so the count is unknown, not zero. |
| Source of truth after #27 | Event store, `message_received` grouped by UTC day. |

## A-W1 — Trailing 7-day active teams

| Field | Value |
| --- | --- |
| Definition | Distinct `team_id` values over the 7 UTC calendar days ending on the reported day, inclusive of both ends. |
| Plain-words question | How many workspaces used the bot at least once in the last week? |
| Numerator | The metric itself: `COUNT(DISTINCT team_id)` over the window. |
| Denominator | None. The statement prints `team_days`, the number of distinct (team, day) pairs in the window, and `avg_active_teams_per_day` = `team_days / window_days`, as a diagnostic for how often each active team appears. |
| Cohort | Teams. |
| Reporting window | One row per UTC calendar day in the store's span, including days with no `message_received`: a trailing window that ends on an idle day still holds the earlier traffic, so it is not zero and is not suppressed. `window_days` is 7 except on the store's first six days, where the window is shorter and the row is partial. |
| Events and properties needed | `message_received` with `team_id` and `ts`. |
| Day attribution | Both ends are UTC calendar days. The anchor day is the day being reported; `window_start` is 6 calendar days before it, or the store's first day when that is later. The window is calendar arithmetic, not "the 7 most recent days that had traffic", so a gap inside the week does not stretch the window. |
| Source of truth today | None, for the same reason as A-D1. |

## A-N1 — New teams

| Field | Value |
| --- | --- |
| Definition | Teams whose first `message_received` falls on that UTC day, counted from the full event history. |
| Plain-words question | How many workspaces started using the bot on this day? |
| Numerator | The metric itself: distinct `team_id` values with `MIN(day) = day`, where the minimum runs over every `message_received` row the store holds, not only the reported day or the reported window. |
| Denominator | None. The statement prints `active_teams` (A-D1) and `new_share_pct` = `100 * new_teams / active_teams`, so a reader sees how much of the day is genuinely new. |
| Cohort | Teams. |
| Reporting window | One row per UTC day that carries at least one `message_received`. A day with no message prints no row. |
| Events and properties needed | `message_received` with `team_id` and `ts`. |
| Day attribution | `substr(ts, 1, 10)` of the team's earliest `message_received`, and of the day being reported. |
| Known limit — first observed, not first installed | A team that is already in the store when observation starts is "new" on the store's first observed day. That day appears in the `first_observed_day` column and in the caveat below. No `install` or `first_run` event exists in #27, so a team's real install date is not in this data and must not be inferred from it. |
| Source of truth today | None. #27 emits no install marker, so a first-observed team and a first-installed workspace cannot be told apart. |

The first-observed rule is the important one: **a team present in the store today
is "new" only relative to the store's first observed event, not to its real
install date.** Teams that existed before the first `message_received` row are
indistinguishable from teams that joined on that day, so a first observed day
over-reports and must be labelled. The earliest day in the store is a property of
the store's retention, not of the product.

## A-P1 — People per active team

| Field | Value |
| --- | --- |
| Definition | Distinct `user_key` values per team per day. The published figure is `people_per_team`, the mean of that per-team count over the team-days that carry a key. |
| Plain-words question | How many people in each active workspace are actually asking? |
| Numerator | `COUNT(DISTINCT user_key)` per team per day, summed to `people` across the day's keyed team-days. |
| Denominator | `keyed_teams`, the team-days with at least one `user_key`. `people_per_team = people / keyed_teams`. `teams_without_key` counts the team-days that carry none. |
| Cohort | Teams and the people inside them. |
| Reporting window | One row per UTC day that carries at least one `message_received` with a `team_id`. |
| Events and properties needed | `message_received` with `team_id`, `user_key`, and `ts`. |
| Day attribution | `substr(ts, 1, 10)` of `message_received`. |
| Salt prerequisite — plainly uncomputable without it | `user_key` exists only when `ANALYTICS_USER_SALT` is set: `hashUserKey` in `services/analytics.js` returns `undefined` for an empty salt, and the client then omits the property. **When the salt is unset, no `user_key` exists at all and A-P1 is not computable.** The statement then prints `people` and `people_per_team` as `NULL` and `identity_state = 'not computable (no user_key)'`, never as `0` people in one team. |
| No fallback identity | Do not substitute `distinct_id`, `team_id`, or any capture-side column for the missing key. `distinct_id` falls back to the bare `team_id`, or to the literal `unknown-slack-identity`, so it is not a person and counting distinct values of it would report one person per team at best and one person in total at worst. |

## Exact event shape at `a112056`

| Event | Properties used here | What the code does |
| --- | --- | --- |
| `message_received` | `team_id`, `user_key`, `ts`, `source` | Fires once per counted message, after the subtype filter and the test-traffic guard, so it counts messages the bot will answer. `team_id` comes from the Bolt context or the message, `user_key` from the salted hash of the Slack user id, and `ts` from the capture timestamp. |

`source = 'message'` holds on every one of these rows because
`handlers/messageHandler.js` sets it for the message journey, and A-D1, A-W1,
A-N1 and A-P1 now filter on it (`AND e.source = 'message'`), the way the KPI
statements in `kpi-queries.sql` already do. The filter is load-bearing:
`npm run verify:analytics` sends one `message_received` with
`source = 'verification'` and a real-looking `team_id`, so without the filter a
single operator ingestion check counts as an active team, a new team, and a team
without a key. The `source = 'verification'` row is excluded from every adoption
count, and the R1-R8 assertions in `adoption-queries-check.sql` pin that.

## What the number cannot tell you

- **A first observed day is not an install day.** See A-N1. Label it.
- **Which channel a team used.** #27 emits no channel id, and `channel_type`
  arrives only in #31. Adoption counts workspaces, not channels.
- **Whether an active team is a paying one.** Nothing in the app knows a plan.
  Revenue is a separate family with nothing to count.
- **A `/ask-ai`-only team.** A workspace that only uses the slash command emits
  `ask_ai_command_invoked`, not `message_received`, so it is not active under
  these definitions. That is deliberate: the family is defined on the message
  journey. Report `/ask-ai` usage through M7 until a definition covers it.
- **A day that looks empty.** A zero-traffic day prints no row in A-D1, A-N1 and
  A-P1. Do not read an absent row as zero activity until the store's capture is
  known to be complete for that day.
