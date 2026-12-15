# Feature-to-metric coverage inventory

Scope: `slack-ai-app/` (Slack Bolt + OpenAI bot) and `website/` (static landing page).

Baseline: `main`, read on 2026-11-28, plus the analytics code in
https://github.com/kbtest1/test-repo/pull/27, on branch
`vorflux/slack-ai-app-analytics`, and its stacked correction
https://github.com/kbtest1/test-repo/pull/31, on branch
`vorflux/kpi-schema-gap`, the commit that adds the bounded fields atop
#27. Both branches were read on 2026-12-15. The `slack-ai-app` references below
name symbols instead of line numbers, so they stay correct through every
stacked merge.

Result: **1 journey, 6 steps, 0 tracked on `main`.** All six steps emit at least
one event in #27, so they are **instrumented in #27, tracked once it lands**.
Nothing is tracked on `main` yet, because #27 and this documentation PR (#28) are
unmerged.

Only journeys that a real user can complete end to end are counted. The Slack bot
qualifies. The website does not: it is scaffold content with placeholder copy and
no registration destination, so its steps are listed separately and excluded from
the denominator.

## How the tracking state was checked

This inventory is based on reading the code, not on assumption. The checks below
were run against the tracked files of `main` on the read date; the last column
states what #27 changes.

| Check | Method | Result |
| --- | --- | --- |
| Analytics or telemetry library | Search of all tracked files for known analytics names (pattern below) | No matches on `main` at the read date; #27 adds `slack-ai-app/src/services/analytics.js`, a PostHog-compatible client over `fetch` with no new dependency |
| Event attributes in the page markup | `git grep -n "data-" -- website` | No matches |
| Instrumentation dependencies | `slack-ai-app/package.json` | Only `@slack/bolt`, `dotenv`, `openai`; #27 adds no package |
| Log statements | `git grep -n -E "console\.\|logger\." -- slack-ai-app/src website` | 2 `logger.error` calls and 2 startup `console` calls on `main` at the read date; the #31 handler has 4 `logger.error` calls in `handlers/messageHandler.js` |
| Placeholder copy in the website | `git grep -n -i -E "event name\|date tbd\|goes here\|describe the event" -- website` | 7 matches, listed below |
| Deployment or CI definition | `git ls-files` | No `.github/` directory and no deploy config tracked |
| Tests | `slack-ai-app/package.json` | No `test` script on `main` at the read date; #27 adds `"test": "node --test"` and `slack-ai-app/test/`. The suite passes on Node 24: 23 tests on the #27 branch and 31 with #31, both read on 2026-12-15 |

The analytics search pattern was:

```
git grep -n -iE "posthog|segment|mixpanel|amplitude|gtag|googletagmanager|analytics|metrics|track\(|trackEvent|dataLayer|plausible|umami|sentry|datadog|matomo|fathom|statsd|prometheus|opentelemetry" -- . ':!*package-lock.json'
```

Files read in full: `slack-ai-app/src/index.js`,
`slack-ai-app/src/handlers/messageHandler.js`,
`slack-ai-app/src/services/openAiClient.js`,
`slack-ai-app/src/services/analytics.js`, `website/index.html`,
`website/main.js`, `website/speakers.js`.

## The counted journey

Journey: **a Slack user asks a question and gets an answer.** It has two entry
points, a channel message and the `/ask-ai` command, and six steps. All six emit at
least one event in #27; none is tracked on `main`.

| Journey | Step | User-facing feature | Tracked today | Event that tracks it (instrumented in #27, fields from #31) | Decision the metric supports | Priority |
| --- | --- | --- | --- | --- | --- | --- |
| Answer a question in Slack | S1 Message received | Bot receives a channel message (the `message_received` recording in `handlers/messageHandler.js`) | Instrumented in #27; tracked once it lands | `message_received` (`team_id`, `user_key`, `channel_type`, `thread_reply`, `message_length_bucket`, `source = message`, `request_id`) | Is the bot in the right channels, and how much demand exists? | P1 |
| Answer a question in Slack | S2 Thread context loaded | Bot reads the thread before answering (the `client.conversations.replies` call in `handlers/messageHandler.js`) | Instrumented in #27; tracked once it lands | `thread_context_loaded` (`context_message_count`) | Does context reading fail or slow replies, and does long context correlate with worse answers? | P1 |
| Answer a question in Slack | S3 Model completion returned | OpenAI answer generated (the `model_completion_finished` recording in `handlers/messageHandler.js` and `getChatCompletion` in `services/openAiClient.js`) | Instrumented in #27; tracked once it lands | `model_completion_finished` (`model`, `success`, `outcome` is `ok` or `fallback`, `duration_ms`, `latency_ms`, `response_length_bucket`) | Is the model fast enough, and how often does it return no usable text? | P0 |
| Answer a question in Slack | S4 Reply posted | Answer visible in the thread (the `reply_posted` recording in `handlers/messageHandler.js`) | Instrumented in #27; tracked once it lands | `reply_posted` (`success`, `outcome`, `slack_ok`, `latency_ms`) | Did the user actually get an answer? This is the product's value moment | P0 |
| Answer a question in Slack | S5 Error path | Generic error reply, or no reply at all (the `handler_failed` recording in `handlers/messageHandler.js`) | Instrumented in #27; tracked once it lands | `handler_failed` (`failed_step`, `error_class`, `error_type`, `success`, `slack_ok`, `duration_ms`, `latency_ms`) | How often does the bot fail, and at which step? | P0 |
| Answer a question in Slack | S6 `/ask-ai` answer | Slash command acknowledged, answered in channel (the `/ask-ai` handler in `handlers/messageHandler.js` and its `ack()` call) | Instrumented in #27; tracked once it lands | `ask_ai_command_invoked` (`message_length_bucket`), then `model_completion_finished`, `reply_posted`, and `handler_failed` with `source = slash_command` | Is the second entry point used enough to justify its support cost? | P2 |

Step S6 has four internal stages: acknowledgement, completion, response, and error.
It counts as one step because it is one user action. `ask_ai_command_invoked` marks
entry; the shared completion, reply, and failure events carry `failed_step`, so the
stage is measurable.

The subtype guard on `message.subtype` in `handlers/messageHandler.js` is not
a seventh step. It is an internal gate that drops non-`bot_message` subtypes
silently, so raw Slack volume overstates traffic. `message_received` fires
after the filter, and the code emits no event for a skipped message, so that
difference is not measurable from analytics.

## Placeholder and non-functional content (not counted)

The website is scaffold content, so no visitor can complete a journey there. The
code holds this evidence:

| Evidence | Location |
| --- | --- |
| `Event Name` as the page title, logo, and footer | `website/index.html:6,13,91` |
| `Date TBD · City, Venue` in the hero | `website/index.html:27` |
| `Describe the event: the theme, the format, and what attendees walk away with.` | `website/index.html:41` |
| `Speaker cards are generated from speakers.js. Add a speaker by adding one entry there.` | `website/index.html:54` |
| `Venue and address go here.` / `Answer goes here.` / `Link to it here.` | `website/index.html:75-77` |
| Two speaker entries with empty `title`, `company`, and `bio` | `website/speakers.js:5-6` |

The last two CTAs also have no destination: `Get tickets` and the header
`Register` scroll to `#register`, and `Register now` has `href="#"`. The
`#register` section has no form and no backend.

**What must exist before these steps become a real journey:** a real event
identity and copy, a registration destination with a ticketing backend, speaker
data with a reason to click a card, and hosting whose request logs can be read or
a consent decision for a client-side script.

| Feature | What the code does today | What must exist first | Event to add later |
| --- | --- | --- | --- |
| W1 Page view | Static HTML, no analytics script | Readable host logs, or an approved client script | `web_page_view` |
| W2 In-page anchor navigation | Links scroll to sections; no new document load | Real content in each section | `web_section_view` |
| W3 Speaker grid render | Builds 2 cards from `speakers.js` | Real speaker data | `web_speaker_grid_rendered` |
| W4 Speaker card click | `<article>` with no link and no listener (`main.js:6-19`) | A clickable card and a destination | `web_speaker_card_clicked` |
| W5 Header Register CTA | `href="#register"`, no form (`index.html:19`) | Registration destination | `web_cta_clicked` with placement `nav_register` |
| W6 Hero Get tickets CTA | `href="#register"`, no form (`index.html:31`) | Registration destination | `web_cta_clicked` with placement `hero_get_tickets` |
| W7 Hero Meet the speakers CTA | `href="#speakers"` (`index.html:32`) | Real speaker content | `web_cta_clicked` with placement `hero_meet_speakers` |
| W8 Register now CTA | `href="#"`, no destination (`index.html:85`) | Ticketing endpoint | `web_cta_clicked` with placement `register_now` |

Instrumenting a placeholder page would produce numbers about a page that cannot
convert. These rows are recorded so the work is not lost, not counted as coverage.

## Largest gaps, ranked

These were the gaps; #27 closes the first four. The remaining risk is release and
configuration, not missing events.

1. **Reply outcome (S3, S4).** The bot's core promise is an answer in the thread.
   #27 adds `model_completion_finished` and `reply_posted`; #31 adds the shared
   `request_id`, `latency_ms`, and `model`, so a reply success rate and latency
   percentiles become computable. `FALLBACK_REPLY` is no longer a silent success:
   `outcomeOf` in `handlers/messageHandler.js` marks it `fallback`.
2. **Error path (S5).** #27 adds `handler_failed` with `failed_step` and
   `error_type`; #31 adds `error_class` and `slack_ok`. The error reply also has its own
   `try`, so a failed error reply is still recorded. One exception remains: the
   `ack()` call in `handlers/messageHandler.js` sits outside the `try`, so an
   acknowledgement failure emits nothing.
3. **Eligible traffic (S1).** #27 adds `message_received` with `team_id` and
   `user_key`; #31 adds `channel_type`. Together they give rates a denominator. Messages
   dropped by the subtype filter still leave no trace.
4. **`/ask-ai` usage (S6).** #27 adds `ask_ai_command_invoked`, and the command
   path shares the completion, reply, and failure events with `source =
   slash_command`.

The website's missing registration destination is a product gap, not a coverage
gap, and it does not appear in this ranking.

One operational gap remains after #27: the analytics client is inert until
`ANALYTICS_API_KEY` is set, and `user_key` is omitted until
`ANALYTICS_USER_SALT` is set. Test traffic is excluded only when
`ANALYTICS_TEST_CHANNEL_IDS` and `ANALYTICS_TEST_USER_IDS` are set.

## Uncovered KPI families

M1 to M7 measure whether the Slack bot answers, quickly and without failing. They do
not measure adoption, activation, retention, or revenue. None of the four can be
computed from data on `main`, and each stays unmeasured for a different reason. No
value below is zero; each is unknown.

| KPI family | Question it answers | What the data would need | State today |
| --- | --- | --- | --- |
| Adoption | How many workspaces and people start using the bot, and how fast? | Team-level breadth per day: distinct `team_id` values and distinct `user_key` values per team over a stable reporting window. | Defined as A-D1, A-W1, A-N1 and A-P1 in https://github.com/kbtest1/test-repo/pull/36, and proven on synthetic capture traffic. Still uncomputable on real data: no event is on `main`, no provider is confirmed, and no `ANALYTICS_API_KEY` exists. `user_key` is also omitted unless `ANALYTICS_USER_SALT` is set, so per-person breadth has no identity at all. |
| Activation | Of the workspaces that first start the bot, how many reach the value moment, an answer in the thread, within a day? | An install marker that survives restarts, a first-run day per install, and a reply outcome joined on the same install key. | Defined as A1 in https://github.com/kbtest1/test-repo/pull/35, which is still a draft, and proven on synthetic capture traffic. Still uncomputable: `first_run`, `install_key` and `first_reply_day` are not on `main`, and no provider or salt is configured. |
| Retention | Do the same installs come back for another counted reply on a later day or week? | Stable install identity across days, a cohort window, and a reply day that survives the UTC midnight boundary. | Defined as R1 and R7 on the branch `vorflux/retention-definition`, which has no pull request, and proven on 10 synthetic installs. Still uncomputable, for the same landing prerequisites as activation. |
| Revenue | Does usage turn into money? | A billing or plan event with workspace id, plan, and amount, joined from the billing system, not from product analytics. | No definition and nothing to measure: there is no plan, billing, payment, or trial step in `slack-ai-app/` or `website/`, and the closing CTA has no destination. |

### Activation and retention now have definitions

Activation is defined as **A1** in
https://github.com/kbtest1/test-repo/pull/35, in `docs/analytics/activation-definition.md`.
The pull request is a draft, it stacks on `vorflux/slack-ai-app-analytics`, and it sits
outside the seven-pull-request landing order that ends at #28. The branch is
`vorflux/activation-events`, and the figures below were read on 2026-12-14.
A1 is the share of installs that reach a first counted reply within one day of install:
`recordFirstRun()` writes a `first_run` row with `day` and `install_key`, and
`markFirstReply()` writes `first_reply_day` on the counted `reply_posted`, so both rows
join on the same install key. `npm run proof:activation`, which runs
`scripts/proof-activation-join.mjs` over the shipped capture path, prints `RESULT ok`
with 19 of 19 checks passing. A1 reads 50.0% on its one synthetic install day, and both
controls change a printed value: removing the salt turns the keyed installs into unkeyed
ones, and widening the 1-day window moves one install from unactivated to activated.
That is **single-run synthetic traffic, not a production number**. The activation gap
stays open until #35 lands, and #35 needs #27 as well.

Retention is defined as **R1** (D1) and **R7** (D7) on the branch
`vorflux/retention-definition`, which has no pull request. The figures below were
read on 2026-12-14. R1 is
the share of keyed installs that post a counted reply one UTC day after install, and R7
is the same for seven days after install. `first_run` supplies the install day and the
`ts` of `reply_posted` supplies the return day, because `reply_posted` does not yet
carry a `day` property. `docs/analytics/retention-queries-check.sql` passes with
`TOTAL|38|38|0|PASS`, and `npm run proof:retention` proves the same queries on the
capture wire: R1 reads 20.0% and R7 reads 30.0% on 10 synthetic installs. Ten installs
is a **small sample**, so both percentages stay withheld from publication until a
cohort reaches 30 installs. That is synthetic traffic, not a production number.

Neither definition changes the count at the top of this page. They add no file to this
pull request, and no step is tracked on `main`.

Adoption is defined as **A-D1** (daily active teams), **A-W1** (trailing 7-day active
teams), **A-N1** (new teams) and **A-P1** (people per active team) in
https://github.com/kbtest1/test-repo/pull/36, on the branch
`vorflux/adoption-definition`, which stacks on `vorflux/slack-ai-app-analytics`. All four
read `message_received` and nothing else: A-D1 counts distinct `team_id` values per UTC
day, A-W1 widens that to the 7 UTC days ending on the reported day, and A-N1 counts a
team on its first `message_received` in the store. `docs/analytics/adoption-queries-check.sql`
passes with `TOTAL|46|46|0|PASS`, and `npm run proof:adoption` runs the shipped statements
over captured bodies and prints `RESULT ok`. Both figures are **single-run synthetic
capture traffic, not production numbers.** Two limits travel with the results: A-N1's
"new" means first observed in the store, not first installed, because #27 emits no
install marker, so the first observed day over-reports. A-P1 is uncomputable when
`ANALYTICS_USER_SALT` is unset, because then no `user_key` exists at all; the statement
prints NULL and names that state instead of reporting zero people.

Adoption has now gone exactly as far as activation and retention, and the same
prerequisite blocks all three. **The largest remaining verified gap is that no family
metric runs on real data.** Every one of them has a definition, a query and a proof that
pass on synthetic traffic, and none has a destination: no provider is confirmed, no
project exists, and no `ANALYTICS_API_KEY` is set, so each store these statements would
read is empty. Revenue is not the gap to close next, and no analytics change can close
it: there is no paid path, so there is nothing to count until one ships.

Two consequences follow. First, the nearest existing metrics are proxies, not family
metrics: M1 counts messages, not adopting teams; M2 is a per-attempt success rate, not
an activation rate; M7 says whether `/ask-ai` is used, not whether those users return.
Second, any later family metric needs `team_id` and `user_key` to stay stable and needs
a provider that keeps daily rows; a dashboard built before the provider exists would be
empty rather than wrong, which is the honest state.

## Query coverage

`kpi-queries.sql` ships statements for M1 to M7, and `kpi-queries-check.sql`
proves each one against a synthetic fixture. M8, M9, and M10 are defined in
`metric-definitions.md` but have no query: they need a working website journey
before they can count anything, and a confirmed analytics provider before any
statement can run against real data.

The adoption, activation and retention queries are not in this pull request. Adoption's
live in https://github.com/kbtest1/test-repo/pull/36, activation's in
https://github.com/kbtest1/test-repo/pull/35, and retention's on
`vorflux/retention-definition`, each beside its definition, as described
under [Uncovered KPI families](#uncovered-kpi-families).

Six of the `events` columns exist only in #31: `request_id`, `channel_type`,
`model`, `slack_ok`, `error_class`, and `latency_ms`. The query set therefore
keys every attempt with

`COALESCE(request_id, distinct_id || '|' || ts)`

`request_id` when the store carries it, and a fallback of `distinct_id` plus the
event's own `ts` when it does not. That fallback is weaker than the exact key:
two redeliveries of one attempt at the same timestamp collapse into one row, so
a count under-reports, and one attempt whose events carry different timestamps
splits into one row per event, so a count over-reports. The statements run on a
store fed by the seven-PR landing order, which ends at #28, and their counts
here are bounds in one of those directions.

Running is not the same as being computable. The preflight at the top of
`kpi-queries.sql` prints one row per metric and names the field that decides it,
so a reader sees which KPIs are trustworthy before reading a number. On a store
fed by that order only M1 is computable: its count comes from the attempt key
alone, and its `channel_type` and `thread_reply` splits read `unknown`. M2 to M7
read `not computable`, because `slack_ok`, `latency_ms`, `error_class`, `model`,
`channel_type`, and `request_id` are absent, and a metric that cannot be
computed must not print a number a report can quote. Without that guard M2 would
print 0.0% rather than nothing.

`kpi-queries-check.sql` proves the statements against a fixture that carries
every #31 field. `kpi-queries-check-no31.sql` proves them against a store
without those fields: M1 counts three attempts through the fallback key where the
`request_id` key counted one, and the preflight marks M2 to M7 as not computable
there. Each gate flips to `computable` once its own field is present: `slack_ok`
for M2, `latency_ms` for M3, `error_class` for M4, `model` for M5,
`channel_type` for M6, and `request_id` for M7. One cost remains: keyed by the
fallback, one attempt with a second handled event counts twice, so M1
over-reports its total.

## Questions that cannot be answered today

These cannot be answered on `main`. #27 adds the event in the last column; each
question becomes answerable after #27 and #28 merge and a destination is
configured.

| Question | Why it cannot be answered | Smallest instrumentation change |
| --- | --- | --- |
| How many messages does the bot answer per day? | No event on message receipt; Slack history shows replies, not attempts or skips | `message_received` in `handlers/messageHandler.js`, plus the attempt events, deduplicated on `request_id` |
| What share of attempts produce a real answer? | The fallback sentence is posted as normal text; no outcome field exists on `main` | `outcome = fallback` on `model_completion_finished` in `handlers/messageHandler.js`, and `reply_posted` after `say` |
| How fast is the bot? | No timestamps are recorded around the thread read or the model call on `main` | `latency_ms` around `complete()` in `handlers/messageHandler.js`, and on `reply_posted` |
| How often does the bot fail, and where? | Two `logger.error` calls carry no context, and both catch blocks merge all failure steps into one line | `error_class` and `failed_step` on `handler_failed` in `handlers/messageHandler.js` |
| Does the bot fail more on long threads? | Thread length is never recorded | `context_message_count` on `thread_context_loaded` in `handlers/messageHandler.js`; a failed read has no count |
| Is `/ask-ai` used? | No event on command receipt or response | `ask_ai_command_invoked` in `handlers/messageHandler.js` |
| How many messages are skipped by the subtype filter? | The filter returns silently | None in #27: no skip event is emitted, so this cannot be measured from analytics |

These questions are blocked until the website is functional. They are not
coverage gaps today:

| Question | Blocked by |
| --- | --- |
| How many people visit the site, and from where? | No analytics script; hosting logs unconfirmed |
| Which sections or speakers draw attention? | Placeholder content; speaker cards are not interactive |
| Do the CTAs convert? | No registration destination or ticketing backend |

## Notes and caveats

- **No traffic or volume numbers are reported.** The page copy shows `1 day`,
  `10+ speakers`, and `300 attendees` (`index.html:44-46`), but the rest of the
  page is placeholder text, so treat these as template values with no data source.
- **`speakers.js` has 2 entries**, while the page copy claims `10+ speakers`. Both
  are placeholder content. The section intro also tells developers how to edit the
  file, which confirms the page is not in a user-facing state.
- **Bot-authored thread messages are detected by `isBotAuthoredMessage`** in
  `handlers/messageHandler.js`, which #26 added. It maps a message to the
  `assistant` role when it has a `bot_id`, the `bot_message` subtype, the
  legacy `user: 'assistant'` value, or the app's own bot user id, the
  own-bot-user-id check that `isBotMessage` also makes in
  `handlers/messageHandler.js`. The legacy `user === 'assistant'` clause is
  one of four checks, not the mechanism.
- **User identity is hashed, not stored raw.** The app sends `user_key`, a salted
  HMAC-SHA256 of the Slack user id truncated to 32 hex characters, and never the
  raw id. Without `ANALYTICS_USER_SALT` the field is omitted, so unique-user counts
  require the salt to be configured.
- **Log retention and access were not verified.** The inventory does not assume
  that production logs exist, are retained, or are readable by the team. The same
  applies to the analytics destination: no project or key is configured.

## Proposed event properties

The allow-list `ALLOWED_PROPERTY_KEYS` in `services/analytics.js` is the schema.
Exactly these keys can leave the process; every other key is dropped, and #31 adds
`request_id`, `model`, `latency_ms`, `slack_ok`, `channel_type`, and `error_class`.
Keep payloads free of message content, prompts, and completions.

| Property | Applies to | Purpose |
| --- | --- | --- |
| `team_id` | All Slack events | Workspace identity, from the Bolt team id |
| `user_key` | All Slack events | Salted HMAC-SHA256 of the Slack user id, 32 hex characters; omitted without a salt |
| `source` | All Slack events | `message` or `slash_command`; separates the two journeys |
| `outcome` | Completion and reply events | `ok` or `fallback`, set from the posted text |
| `failed_step` | `handler_failed` | The event name where the attempt failed |
| `error_type` | `handler_failed` | The thrown error's name |
| `error_class` | `handler_failed` | Bounded vocabulary: `auth_error`, `rate_limit`, `timeout`, `network_error`, `slack_error`, `model_error`, `unknown_error` |
| `duration_ms` | Completion and failure events | Model call or attempt duration |
| `latency_ms` | Completion, reply, and failure events | Percentiles; equals `duration_ms` on the completion events |
| `success` | Completion, reply, and failure events | `true` on the success events, `false` on `handler_failed` |
| `thread_reply` | `message_received` only | Whether the trigger message is a thread reply |
| `channel_type` | Message and `/ask-ai` events | `channel` for every message-derived event, because the manifest subscribes `message.channels` only; `group` and `dm` describe the `/ask-ai` journey, where the channel id prefix decides. Never a channel id; omitted when unrecognised |
| `request_id` | All Slack events | v4 UUID per attempt, shared by that attempt's events |
| `model` | Completion events | Model name, from `getModelName()` |
| `slack_ok` | Reply and failure events | Whether Slack accepted the post |
| `message_length_bucket` | `message_received`, `ask_ai_command_invoked` | Coarse input size |
| `response_length_bucket` | Completion events | Coarse output size |
| `context_message_count` | `thread_context_loaded` | Turns read from the thread |

The website emits nothing. Any website instrumentation must extend this allow-list
before its properties can be sent.

## Non-goals of this PR

This PR adds documentation only. It changes no file under `slack-ai-app/src` or
`website`, and it adds no dependency or configuration. #27 supplies the code and
#31 corrects the shared fields; this PR must merge after #27. Nothing is tracked on
`main` until #27 and #28 merge.

The inventory base is `main`, read on 2026-11-28. If a later pull request changes
the event set or the allow-list, re-check both tables against
`ALLOWED_PROPERTY_KEYS` before you use them.
