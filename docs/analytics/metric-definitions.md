# Metric definitions

Companion to [feature-metric-coverage.md](./feature-metric-coverage.md).

The Slack events come from https://github.com/kbtest1/test-repo/pull/27, corrected
by https://github.com/kbtest1/test-repo/pull/31, which stacks on #27. Nothing is
tracked on `main` yet: #27 and this documentation PR (#28) are both unmerged, so
no event leaves the process today. The website emits no event either. Every
metric below is **proposed** until the merged code is deployed and a destination
is configured; without `ANALYTICS_API_KEY` the analytics client is inert. Event
names and properties are taken from the commit that adds the bounded fields
(`2a44f18`, atop #27). The code references
below name symbols instead of line numbers, so they stay correct through every
stacked merge.

## Conventions

- **Day boundary:** UTC calendar day, and an attempt belongs to the day of its
  start event, `message_received` for a message and `ask_ai_command_invoked` for
  /ask-ai, so an attempt that crosses midnight counts on its start day; a daily
  report for 2026-11-26 covers `2026-11-26T00:00:00Z` to
  `2026-11-26T23:59:59.999Z`.
- **Reporting window:** a KPI day is the UTC calendar day, so a report must
  label the UTC day it covers. A report that labels a UTC bucket as an Eastern
  day would move every attempt between 19:00 and 24:00 Eastern into the next
  bucket, so quote the UTC day in the label and in the comparison. A day is
  final once every attempt that started on it has ended, so republish the last
  day after that; an attempt still in flight is absent from its day.
- **Rejected option, Eastern day windows:** rejected because an Eastern day
  needs a different half-open UTC interval for each date, `04:00Z` to `04:00Z`
  under daylight saving and `05:00Z` to `05:00Z` outside it, so the window would
  disagree with the UTC `ts` of every stored event and would need a timezone
  conversion on every read.
- **Counting unit:** one attempt per `request_id`, a v4 UUID minted per handler
  attempt and shared by that attempt's events. Counts are distinct, not raw
  event rows, so a retried delivery cannot double count.
- **Exclusions:** the app drops messages from the Slack ids listed in
  `ANALYTICS_TEST_CHANNEL_IDS` and `ANALYTICS_TEST_USER_IDS`, drops a redelivered
  `ts`, and ignores its own bot posts. Keep the id lists in configuration. Until
  they are set, every number is an estimate that includes test traffic.
- **Small samples:** label any rate computed from fewer than 30 attempts as
  `small sample`. Do not publish a percentage for it.
- **Sensitive data:** no message text, prompt, completion text, or user profile
  enters an event. A Slack `user_id` never leaves raw: it becomes `user_key`, a
  salted HMAC-SHA256 truncated to 32 hex characters, and only when
  `ANALYTICS_USER_SALT` is set. `team_id` is the only raw Slack identifier sent.
- **Percentiles:** nearest-rank, computed over raw `latency_ms` values, never over
  pre-averaged buckets.
- **Website dependency:** M1 to M7 depend on the Slack app only. M8, M9, and M10
  depend on the website being functional. The site is scaffold content today, so
  those three are definitions for later, not instrumentation targets now. Do not
  build a dashboard on them before a user can complete a journey there.

## Queries

[kpi-queries.sql](./kpi-queries.sql) holds one query for each of M1 to M7, and
[kpi-queries-check.sql](./kpi-queries-check.sql) holds a self-checking fixture
with several synthetic days, including zero-traffic days. Both files run
unchanged on SQLite 3.25 or later and on Postgres, and both read a table named
`events` whose columns are the documented properties: `event_name`,
`request_id`, `team_id`, `user_key`, `source`, `outcome`, `failed_step`,
`error_class`, `latency_ms`, `duration_ms`, `slack_ok`, `thread_reply`,
`channel_type`, `model`, `message_length_bucket`, `response_length_bucket`,
`context_message_count`, and `ts` (ISO-8601 UTC text).
These are reference queries, not the production store. Run them with
`sqlite3 /tmp/kpi.db < docs/analytics/kpi-queries-check.sql`; every assertion
prints `PASS`.

## Metric index

| ID | Metric | Answers | Status |
| --- | --- | --- | --- |
| M1 | Messages handled per day | How much demand the bot serves | Instrumented in #27; not tracked on `main` |
| M2 | Reply success rate | Whether the bot answered | Instrumented in #27; not tracked on `main` |
| M3 | Model latency (p50, p95) | Whether the bot is fast enough | Instrumented in #27; not tracked on `main` |
| M4 | Error rate | How often and where the bot fails | Instrumented in #27 (partial logs on `main`) |
| M5 | Completion fallback rate | How often the model returns no usable text | Instrumented in #27; not tracked on `main` |
| M6 | Thread context load failure rate | Whether context retrieval is a failure source | Instrumented in #27; not tracked on `main` |
| M7 | `/ask-ai` usage | Whether the slash command earns its support cost | Instrumented in #27; not tracked on `main` |
| M8 | Website page views | Site reach and traffic mix | Not tracked; needs a functional website |
| M9 | Speaker section engagement rate | Whether visitors reach the speaker programme | Not tracked; needs a functional website |
| M10 | Register CTA click-through rate | Whether the page drives registration intent | Not tracked; needs a functional website |

### Families the metric index does not cover

M1 to M10 measure the Slack answer journey and, for M8 to M10, the website once it works. They do not measure adoption, activation, retention, or revenue. [feature-metric-coverage.md](./feature-metric-coverage.md) names what each family needs and why it is uncovered: no landed events, an optional `user_key` for per-person identity, no first-seen marker, no consent rule for cross-day user history, and no billing path for revenue. Treat those families as unmeasured, not zero, and do not derive them from M1, M2, or M7 by relabelling a proxy.

## M1 — Messages handled per day

| Field | Value |
| --- | --- |
| Definition | The number of Slack message events for which the bot attempted an answer, including attempts that ended in an error reply. An attempt starts when a message passes the subtype guard in `handlers/messageHandler.js`, which filters on `message.subtype`, and ends after `say` resolves or rejects. |
| Numerator | Count of distinct `request_id` values that reached at least one of `model_completion_finished`, `reply_posted`, or `handler_failed`, with `source = message`. |
| Denominator | Not applicable. This is a count metric, not a ratio. |
| Cohort | All channels where the app is a member, excluding test channels. Report total, plus a split by `channel_type` (`channel`, `group`, `dm`) and by `thread_reply`. `channel_type` is `channel` for every message-derived event until the manifest subscribes `message.im` and `message.groups`; the `group` and `dm` values describe the `/ask-ai` journey only. |
| Reporting window | Daily. M1 returns that day's count and nothing else. The report computes the prior-day and trailing 7-day baselines from the same daily series; the median for the same weekday is a report-layer comparison over earlier daily values, not a number M1 returns. |
| Source of truth today | None. Nothing is emitted on `main`; Slack message history shows messages the bot posted, which is a lower bound only: a skipped message, a failed attempt, and a failed error reply all leave no bot message. |
| Source of truth after instrumentation | Event store, `model_completion_finished`, `reply_posted`, and `handler_failed` with `source = message`, deduplicated on `request_id`. |
| Notes | Do not substitute raw Slack message volume. The subtype filter drops edits, joins, and other non-`bot_message` subtypes, so raw volume overstates handled messages. The code emits no event for a skipped message, so the size of that drop cannot be measured from analytics. An attempt is dated by its `message_received` event, so a reply posted after UTC midnight stays on its start day; an attempt with no `message_received` row falls back to the earliest day among its own counted events. |

## M2 — Reply success rate

| Field | Value |
| --- | --- |
| Definition | The share of message attempts that ended with a bot reply containing real model output and a send that did not throw. An attempt counts as a success only when `reply_posted` carries `outcome = ok` and `slack_ok = true`. The handler sets `outcome` from the text it is about to post, with `outcomeOf` in `handlers/messageHandler.js`. |
| Numerator | Count of distinct `request_id` values with `reply_posted` where `outcome = ok` and `slack_ok = true`, and `source = message`. |
| Denominator | Count of distinct `request_id` values with `model_completion_finished`, `reply_posted`, or `handler_failed` (that is, M1). |
| Cohort | Per team, per `channel_type`, and split by `thread_reply` and by `model`. Exclude test channels and test users. These message events all carry `channel_type: channel` until the manifest subscribes `message.im` and `message.groups`; the `group` and `dm` values describe the `/ask-ai` journey only. |
| Reporting window | 7-day rolling, reported each day, with the daily value alongside it. |
| Source of truth today | None on `main`. Slack history cannot separate a real answer from the `FALLBACK_REPLY` constant in `services/openAiClient.js` without reading every reply's text, and even then the sentence is not unique to the fallback path. |
| Source of truth after instrumentation | Event store, join of `reply_posted` and `model_completion_finished` on `request_id`, with `outcome` set at the source. |
| Notes | This metric is misleading if `outcome` is derived from the reply text after the fact. The code sets `outcome` to `ok` or `fallback` where the reply is produced, and it records delivery optimistically: a reply Slack rejects without throwing is not a handler failure, so it does not appear in M4, and at #27 and #31 `reply_posted` records `slack_ok` as true at every send site, so such a reply still counts as a success in M2 until #32 records the send result. A rise in M5 depresses M2 by construction. |

## M3 — Model latency

| Field | Value |
| --- | --- |
| Definition | The p50 and p95 wall-clock time of one model call, measured from immediately before `complete()` to the moment it resolves, for calls that return non-fallback text (`outcome = ok`). `latency_ms` and `duration_ms` carry the same value on these events. Report per journey, because the message path includes thread context and the `/ask-ai` path does not. |
| Numerator | Not applicable. This is a distribution metric. The sample size is the number of qualifying calls in the window and must be reported with the percentiles. |
| Denominator | Not applicable. Report `n` (qualifying calls) for every percentile. |
| Cohort | Split by `model`, by `source` (`message`, `slash_command`), and by `context_message_count` bucket (0 for `/ask-ai`, then 1-5, 6-20, 21+; the message path reads at least one message because `inclusive: true` is set in the `conversations.replies` call in `handlers/messageHandler.js`). |
| Reporting window | Two rows per day and split, told apart by the `window_kind` column. `daily` holds that day's own p50 and p95. `7-day` holds the rolling window that ends on that day: the day plus up to six days before it that have data, so early days carry a shorter window. `calls` is the sample size `n` of the row it is on, and the two windows usually differ in `n`, so report each percentile with the `n` from its own row. |
| Source of truth today | None. No timestamps are recorded around the call on `main`, and the OpenAI dashboard reports usage and tokens for the account, not per-request latency tied to a Slack message. |
| Source of truth after instrumentation | Event store, percentile of `latency_ms` on `model_completion_finished` where `outcome = ok` and `source` is `message` or `slash_command`. Both journeys emit the same event name. |
| Notes | Measure on the server, not in Slack. Slack's own delivery time is not model latency. There is no provider request id in the allow-list, so a slow tail cannot be tied to a provider request through events. End-to-end latency (attempt start to reply posted) is the `latency_ms` on `reply_posted`; report it as a separate number. |

## M4 — Error rate

| Field | Value |
| --- | --- |
| Definition | The share of attempts that threw an exception and reached the `catch` block, per journey. An error is counted once per `request_id`, at the step where it first failed. |
| Numerator | Count of distinct `request_id` values with `handler_failed`, split by `source` (`message` or `slash_command`). |
| Denominator | M1 for the message journey; count of `ask_ai_command_invoked` for the `/ask-ai` journey. |
| Cohort | Split by `error_class`, by `failed_step`, by `channel_type`, and by `source`. `channel_type` is `channel` for every failure on the message journey until the manifest subscribes `message.im` and `message.groups`; the `group` and `dm` values describe the `/ask-ai` journey only. |
| Reporting window | Daily, with a 7-day rolling value and the count of errors by `error_class`. |
| Source of truth today | Partial, and only from logs. On `main` the handler calls `logger.error(error)` with no context, and both catch blocks merge every failed step into one line. An error inside the error reply is logged by a nested `catch`, with no attempt denominator, channel, user, or failed step. |
| Source of truth after instrumentation | Event store, `handler_failed` joined to its attempt denominator on `request_id`. |
| Notes | `error_class` is a bounded set: `auth_error`, `rate_limit`, `timeout`, `network_error`, `slack_error`, `model_error`, `unknown_error`. `failed_step` is the event name where the attempt failed: `message_received`, `thread_context_loaded`, `model_completion_finished`, or `reply_posted`. The raw error message is not sent; only `error_type` (the error's name) is forwarded. The `ack()` call in `handlers/messageHandler.js` sits outside the `try`, so an acknowledgement failure emits no event and must be checked in Bolt's own logs. |

## M5 — Completion fallback rate

| Field | Value |
| --- | --- |
| Definition | The share of model calls that returned `FALLBACK_REPLY` instead of usable text. The `FALLBACK_REPLY` constant is in `services/openAiClient.js` and `getChatCompletion` returns it. These are silent failures: the handler treats them as success and posts them as a normal reply. |
| Numerator | Count of distinct `request_id` values with `model_completion_finished` where `outcome = fallback`. |
| Denominator | Count of all `model_completion_finished` events for the journey. |
| Cohort | Split by `model`, `source`, and `context_message_count` bucket. |
| Reporting window | Daily, with a 7-day rolling value. |
| Source of truth today | None. The fallback value is returned as an ordinary string, so it is indistinguishable from model output in Slack history and in the logs. |
| Source of truth after instrumentation | Event store, `outcome = fallback` on `model_completion_finished`. |
| Notes | Do not compute this by string-matching replies after the fact. The string can change, and a user can post the same sentence. |

## M6 — Thread context load failure rate

| Field | Value |
| --- | --- |
| Definition | The share of message attempts where `client.conversations.replies` failed, causing the attempt to end without a model call. The `client.conversations.replies` call is in `handlers/messageHandler.js`. |
| Numerator | Count of distinct `request_id` values with `handler_failed` where `failed_step = thread_context_loaded` and `source = message`. |
| Denominator | M1 for the message journey. |
| Cohort | Split by `channel_type` and `thread_reply`. `channel_type` is `channel` for every event here until the manifest subscribes `message.im` and `message.groups`; the `group` and `dm` values describe the `/ask-ai` journey only. |
| Reporting window | 7-day rolling, reported daily. |
| Source of truth today | None. The single `catch` merges context failures, model failures, and reply failures into one `logger.error` line on `main`, so they cannot be separated after the fact. |
| Source of truth after instrumentation | Event store, `failed_step` on `handler_failed`. |
| Notes | Requires `failed_step` at the source. Without it, this metric cannot be backfilled from existing logs. `context_message_count` exists only for reads that succeeded, so a failed read has no thread length. |

## M7 — `/ask-ai` usage

| Field | Value |
| --- | --- |
| Definition | The number of `/ask-ai` invocations per day and the number of distinct users who invoked it, plus the success rate of those invocations. |
| Numerator | Count of distinct `request_id` values with `reply_posted` where `source = slash_command` and `outcome = ok`, and count of distinct `user_key` values with `ask_ai_command_invoked`. |
| Denominator | Count of distinct `request_id` values with `ask_ai_command_invoked`. |
| Cohort | Per team and per `user_key`, excluding test users. Report aggregates only. |
| Reporting window | Daily, with a 7-day rolling value. |
| Source of truth today | None. On `main` the command path emits no event and no log line on the success path. |
| Source of truth after instrumentation | Event store, `/ask-ai` events joined on `request_id`. |
| Notes | Slack slash command payloads are a separate traffic class from channel messages. Never merge the two denominators. The `/ask-ai` path emits `ask_ai_command_invoked` on entry, then reuses `model_completion_finished`, `reply_posted`, and `handler_failed` with `source = slash_command`. |

## M8 — Website page views

**Depends on a functional website:** yes. The page is placeholder content and has
no analytics script. Do not instrument it until the site has real content and a
hosting setup whose logs, or an approved client script, can be read.

| Field | Value |
| --- | --- |
| Definition | The number of page loads of the landing page per day, and the number of distinct sessions, split by path and by referrer class (direct, search, social, internal). |
| Numerator | Count of `web_page_view` events; distinct sessions, counted by the session identifier the future web event defines. |
| Denominator | Not applicable. This is a count metric. |
| Cohort | All visitors, excluding internal and test traffic. Split by path, referrer class, and device class. |
| Reporting window | Daily, with a 7-day rolling value, and a week-over-week comparison. |
| Source of truth today | None that this repository can confirm. The site is static with no analytics script (`website/main.js` only renders speaker cards and the footer year). Hosting is not defined in the repository, so we could not verify whether a host or CDN keeps request logs. If such logs exist, they become the only interim source. |
| Source of truth after instrumentation | Event store, `web_page_view`. No website event or property is on the emitted allow-list yet; a website change must extend that list first. |
| Notes | The page uses in-page anchors (`#about`, `#speakers`, and others), which do not load a new document. A page-load-only counter will therefore report one view per session, not one view per section. Do not treat anchor use as a page view. |

## M9 — Speaker section engagement rate

**Depends on a functional website:** yes. Speaker cards hold empty titles,
companies, and bios, and they are not interactive, so there is no real
engagement to measure.

| Field | Value |
| --- | --- |
| Definition | The share of sessions with a page view that reached the speaker section, by anchor navigation or by scrolling the section into view. |
| Numerator | Count of distinct sessions with `web_section_view` for the speaker section. |
| Denominator | Count of distinct sessions with `web_page_view`. |
| Cohort | All sessions, excluding internal and test traffic. Split by referrer class. |
| Reporting window | 7-day rolling, reported daily. |
| Source of truth today | None. There is no section tracking and no scroll listener. |
| Source of truth after instrumentation | Event store, `web_section_view` with the section and the trigger (`anchor` or `scroll`). |
| Notes | A speaker card click cannot be measured today because the cards are non-interactive `<article>` elements with no link and no listener (`website/main.js:6-19`). If cards become links, track `web_speaker_card_clicked` as a separate step from section engagement. |

## M10 — Register CTA click-through rate

**Depends on a functional website:** yes. No CTA has a destination that can
complete a registration, so clicks could be counted but never converted.

| Field | Value |
| --- | --- |
| Definition | The share of sessions with a page view that clicked any register call to action: the header `Register`, the hero `Get tickets`, or the closing `Register now`. |
| Numerator | Count of distinct sessions with `web_cta_clicked` for the `nav_register`, `hero_get_tickets`, or `register_now` placement. |
| Denominator | Count of distinct sessions with `web_page_view`. |
| Cohort | All sessions, excluding internal and test traffic. Split by placement, referrer class, and device class. |
| Reporting window | 7-day rolling, reported daily. |
| Source of truth today | None. There is no click handler on any CTA. In addition, the closing CTA at `website/index.html:85` has `href="#"`, so it has no destination and cannot lead to a registration. |
| Source of truth after instrumentation | Event store, `web_cta_clicked`, plus a registration-complete event from the chosen ticketing destination. |
| Notes | Click-through is not conversion. There is no registration system in this repository, so the terminal conversion metric has no source of truth at all until a ticketing destination is chosen. Report clicks as intent only, and never label them `registrations`. |

## Validation before any metric is called complete

1. **Reconcile counts.** Compare one day of stored events with the Slack history
   count of bot replies in the same window. Investigate every gap and record its
   cause before you publish the metric; a gap is a defect in the events or in the
   query, not a traffic fact.
2. **Deduplicate.** Confirm that a redelivered Slack event with the same
   `request_id` produces one counted attempt.
3. **Check identities.** Confirm that distinct `user_key` counts match Slack's own
   membership for a sampled channel after the same salted hash, that no raw Slack
   user id or profile field is stored, and that `user_key` is absent when the salt
   is not set.
4. **Confirm exclusions.** Send a message from a test channel or test user and
   confirm that no metric changes.
5. **Compare model volume.** Compare completion counts with the OpenAI dashboard
   usage for the same period. Expect a difference for retries and for other
   applications that share the API key; record the difference rather than
   adjusting the event data.
6. **Recompute by hand.** For a single day, recompute M2 and M4 from raw events
   and compare them with the dashboard. A mismatch blocks publication.

## Open questions

These need an owner decision before implementation. This document does not
assume an answer.

- **Analytics destination.** No analytics project exists for this repository. The
  client sends to a PostHog-compatible capture endpoint when `ANALYTICS_API_KEY`
  is set, and no key is configured. Choose the project before event names become
  final.
- **Company KPIs.** No KPI set is documented. M2 and M4 are proposed as the
  primary health metrics because they describe the product's core promise; the
  owner must confirm this.
- **Metric definitions.** The definitions above are proposals. Each needs an
  explicit owner sign-off, especially the denominator choice for M2.
- **Registration destination.** The website has no ticketing endpoint, so no
  conversion metric is possible yet.
- **Hosting and logs.** The site's host is not defined in the repository, so we
  could not verify whether request logs exist or are retained.
- **Data retention and access.** Retention period, dashboard access, and who may
  query customer-level data are undecided.
