-- Reference queries for the seven KPIs defined in metric-definitions.md.
--
-- These are reference queries over a table named `events`, not the production
-- store. Every query runs unchanged on SQLite (>= 3.25) and on Postgres, and
-- reads one table with these columns:
--
--   event_name, distinct_id, request_id, team_id, user_key, source, outcome,
--   failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply,
--   channel_type, model, message_length_bucket, response_length_bucket,
--   context_message_count, ts
--
-- `distinct_id` arrives with #27, which is inside the landing order, so every
-- store fed by that order carries it. The remaining columns do not share one
-- release: run the preflight below before you trust a number.
--
-- `ts` is ISO-8601 UTC text, so `substr(ts, 1, 10)` is the UTC calendar day and
-- string order is time order.
--
-- Attempt key. An attempt is one message or one /ask-ai command and every event
-- it emits. `request_id` is that key, and it is exact: #31 emits it, one v4 UUID
-- per attempt, shared by all of the attempt's events. #31 sits outside the
-- landing order, so a store fed by the seven-PR order has no `request_id` at
-- all. Every statement therefore keys an attempt with
--
--   COALESCE(e.request_id, e.distinct_id || '|' || e.ts)
--
-- `request_id` when the store carries it, and a weaker fallback key otherwise:
-- the sender's `distinct_id` plus the event's own `ts`. The fallback is not the
-- attempt, and its error runs in two directions. Two events from one sender that
-- land on the same timestamp collapse into one row, so a count under-reports. One
-- attempt whose events carry different timestamps splits into one row per event,
-- so a count over-reports. Read any number taken through the fallback key as a
-- bound in the direction named here, never as an exact count.
-- A row with neither key is unattributable and groups with every other such row.
--
-- Day attribution: every query dates an attempt by its start event, not by the
-- last event it emitted, so an attempt that starts before UTC midnight and
-- finishes after it counts on its start day. The start event is
-- `message_received` for a message and `ask_ai_command_invoked` for a /ask-ai
-- command. Each query builds a `started` CTE with one start day per attempt key
-- and joins it to the attempt rows. An attempt with neither event (a store that
-- predates them) falls back to the earliest day among its own counted events.
--
-- Every query drops test traffic with the same guard. The app drops ids in
-- ANALYTICS_TEST_CHANNEL_IDS and ANALYTICS_TEST_USER_IDS before it sends, so the
-- guard only matters for stores that hold rows from before the lists were set:
-- replace the two literals with the configured lists.
--
-- Dialect notes are inline, one line per query. ClickHouse needs a different
-- statement, not a different spelling; the note names the replacement.
--
-- Verify the queries with kpi-queries-check.sql, which runs a store that carries
-- every #31 field, and kpi-queries-check-no31.sql, which runs a store that does
-- not.

-- Preflight — which KPIs this store can compute.
--
-- Run this before any statement below. PostHog keeps one wide `events` table, so
-- a property the sender never set is a NULL column: it is never an error. That
-- is the trap this section closes. Without `slack_ok`, M2 does not fail, it
-- prints 0%, and a false number can reach a report where a missing one cannot.
--
-- One row per metric names the field that decides the metric, whether the store
-- holds that field, and whether the metric is `computable` or `not computable`.
-- The verdict follows the field: a metric is `not computable` when a #31 field
-- its definition relies on is absent, because the statement then prints a wrong
-- or a missing number, or a cohort where the definition names a real split.
-- M1 is the exception, and the reason the fallback key is worth having: its
-- count comes from the attempt key alone, so the fallback keeps it exact and
-- only its `channel_type` and `thread_reply` splits read `unknown`.
--
-- The probe ignores the test-traffic guard on purpose. It asks whether the
-- sender sets a field at all, and one row from any channel answers that.
--
-- Dialect: Postgres and ClickHouse run this unchanged. A store whose `events`
-- table omits these columns entirely, rather than holding them NULL, needs one
-- edit: read the column list instead of the rows.
WITH probe AS (
    SELECT
        MAX(CASE WHEN request_id IS NOT NULL THEN 1 ELSE 0 END) AS has_request_id,
        MAX(CASE WHEN slack_ok IS NOT NULL THEN 1 ELSE 0 END) AS has_slack_ok,
        MAX(CASE WHEN error_class IS NOT NULL THEN 1 ELSE 0 END) AS has_error_class,
        MAX(CASE WHEN latency_ms IS NOT NULL THEN 1 ELSE 0 END) AS has_latency_ms,
        MAX(CASE WHEN channel_type IS NOT NULL THEN 1 ELSE 0 END) AS has_channel_type,
        MAX(CASE WHEN model IS NOT NULL THEN 1 ELSE 0 END) AS has_model
    FROM events
)
SELECT p.metric, p.required_field, p.field_state, p.verdict, p.why
FROM (
    SELECT 'M1' AS metric,
           'request_id' AS required_field,
           CASE WHEN has_request_id = 1 THEN 'present' ELSE 'absent (fallback key)' END AS field_state,
           'computable' AS verdict,
           'the attempt key keeps the count exact; channel_type and thread_reply splits read unknown' AS why
    FROM probe
    UNION ALL
    SELECT 'M2', 'slack_ok',
           CASE WHEN has_slack_ok = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_slack_ok = 1 THEN 'computable' ELSE 'not computable' END,
           'without it every attempt reads as a non-success, so the rate prints 0.0%; also reads channel_type and model'
    FROM probe
    UNION ALL
    SELECT 'M3', 'latency_ms',
           CASE WHEN has_latency_ms = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_latency_ms = 1 THEN 'computable' ELSE 'not computable' END,
           'without it p50 and p95 are NULL for every call; also reads model'
    FROM probe
    UNION ALL
    SELECT 'M4', 'error_class',
           CASE WHEN has_error_class = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_error_class = 1 THEN 'computable' ELSE 'not computable' END,
           'without it the error-class cohort reads unknown for every failure; also reads channel_type'
    FROM probe
    UNION ALL
    SELECT 'M5', 'model',
           CASE WHEN has_model = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_model = 1 THEN 'computable' ELSE 'not computable' END,
           'without it the model split reads unknown for every completion'
    FROM probe
    UNION ALL
    SELECT 'M6', 'channel_type',
           CASE WHEN has_channel_type = 1 THEN 'present' ELSE 'absent' END,
           CASE WHEN has_channel_type = 1 THEN 'computable' ELSE 'not computable' END,
           'without it both cohort splits read unknown; also reads thread_reply'
    FROM probe
    UNION ALL
    SELECT 'M7', 'request_id',
           CASE WHEN has_request_id = 1 THEN 'present' ELSE 'absent (fallback key)' END,
           CASE WHEN has_request_id = 1 THEN 'computable' ELSE 'not computable' END,
           'without the shared key the success rate is NULL, never 0; calls and users still print'
    FROM probe
) p
ORDER BY p.metric;

-- M1 — Messages handled per day.
--
-- Counting unit: distinct attempt with source = message. Window: daily.
-- Splits: total, channel_type, thread_reply.
-- Day: the day of the attempt's message_received event, so an attempt that
-- crosses UTC midnight stays on its start day.
-- Dialect: Postgres may use ts::date and GROUPING SETS; ClickHouse uses
-- toDate(ts) and WITH TOTALS.
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
handled AS (
    SELECT
        e.attempt,
        COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
        MAX(e.channel_type) AS channel_type,
        MAX(e.thread_reply) AS thread_reply
    FROM eligible e
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.source = 'message'
      AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
    GROUP BY e.attempt
)
SELECT h.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS messages_handled
FROM handled h
GROUP BY h.day
UNION ALL
SELECT h.day, 'by_channel_type', COALESCE(h.channel_type, 'unknown'), COUNT(*)
FROM handled h
GROUP BY h.day, COALESCE(h.channel_type, 'unknown')
UNION ALL
SELECT h.day, 'by_thread_reply', COALESCE(h.thread_reply, 'unknown'), COUNT(*)
FROM handled h
GROUP BY h.day, COALESCE(h.thread_reply, 'unknown')
UNION ALL
SELECT '(no data)', 'total', 'all', 0
WHERE NOT EXISTS (SELECT 1 FROM handled)
ORDER BY 1, 2, 3;

-- M2 — Reply success rate.
--
-- Numerator: distinct attempts with reply_posted, outcome = ok, slack_ok true.
-- Denominator: M1, distinct attempts. Window: 7-day rolling and the daily value.
-- Splits: total, team_id, channel_type, thread_reply, model.
-- Day: the day of the attempt's message_received event, so an attempt that
-- crosses UTC midnight stays on its start day.
-- The rolling figures sum the last seven rows of the day series; a calendar day
-- with no attempt is absent from that series, so insert a zero day for it.
-- Dialect: Postgres may use RANGE BETWEEN INTERVAL '6 days' PRECEDING; ClickHouse
-- needs a time-bucketed window over toDate(ts).
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
attempts AS (
    SELECT
        e.attempt,
        COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
        MAX(e.team_id) AS team_id,
        MAX(e.channel_type) AS channel_type,
        MAX(e.thread_reply) AS thread_reply,
        MAX(e.model) AS model,
        MAX(CASE
                WHEN e.event_name = 'reply_posted'
                 AND e.outcome = 'ok'
                 AND LOWER(CAST(e.slack_ok AS TEXT)) = 'true'
                THEN 1
                ELSE 0
            END) AS is_success
    FROM eligible e
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.source = 'message'
      AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
    GROUP BY e.attempt
),
cohorts AS (
    SELECT a.day, 'total' AS split, 'all' AS cohort_value,
           COUNT(*) AS attempts, SUM(a.is_success) AS successes
    FROM attempts a
    GROUP BY a.day
    UNION ALL
    SELECT a.day, 'by_team', COALESCE(a.team_id, 'unknown'), COUNT(*), SUM(a.is_success)
    FROM attempts a
    GROUP BY a.day, COALESCE(a.team_id, 'unknown')
    UNION ALL
    SELECT a.day, 'by_channel_type', COALESCE(a.channel_type, 'unknown'), COUNT(*), SUM(a.is_success)
    FROM attempts a
    GROUP BY a.day, COALESCE(a.channel_type, 'unknown')
    UNION ALL
    SELECT a.day, 'by_thread_reply', COALESCE(a.thread_reply, 'unknown'), COUNT(*), SUM(a.is_success)
    FROM attempts a
    GROUP BY a.day, COALESCE(a.thread_reply, 'unknown')
    UNION ALL
    SELECT a.day, 'by_model', COALESCE(a.model, 'unknown'), COUNT(*), SUM(a.is_success)
    FROM attempts a
    GROUP BY a.day, COALESCE(a.model, 'unknown')
),
scored AS (
    SELECT
        c.day,
        c.split,
        c.cohort_value,
        c.attempts,
        c.successes,
        SUM(c.attempts) OVER (
            PARTITION BY c.split, c.cohort_value ORDER BY c.day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS rolling_attempts,
        SUM(c.successes) OVER (
            PARTITION BY c.split, c.cohort_value ORDER BY c.day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS rolling_successes
    FROM cohorts c
)
SELECT
    s.day,
    s.split,
    s.cohort_value,
    s.attempts,
    s.successes,
    CASE WHEN s.attempts = 0 THEN NULL
         ELSE round(100.0 * s.successes / s.attempts, 1) END AS daily_rate_pct,
    s.rolling_attempts,
    s.rolling_successes,
    CASE WHEN s.rolling_attempts = 0 THEN NULL
         ELSE round(100.0 * s.rolling_successes / s.rolling_attempts, 1) END AS rolling_rate_pct
FROM scored s
UNION ALL
SELECT '(no data)', 'total', 'all', 0, 0, NULL, 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM scored)
ORDER BY 1, 2, 3;

-- M3 — Model latency, p50 and p95 in one query.
--
-- Sample: distinct attempts with model_completion_finished and outcome = ok.
-- Percentiles: nearest rank over raw latency_ms, rank = ceil(p * n), computed
-- with integer arithmetic, p95 rank = ceil(19 * n / 20).
-- Window: two rows per day and split, told apart by window_kind. 'daily' is
-- that day's own sample. '7-day' is the rolling window that ends on that day:
-- the anchor day plus up to six days before it that have data, so early days
-- carry a shorter window. calls is the sample size n of the row it is on, so
-- report each percentile with the n from the same row. Rows sort by day, then
-- daily before 7-day, then the splits. An empty input returns one (no data)
-- row with window_kind 'none'.
-- Splits: source, model, context_message_count bucket (0 for /ask-ai, then
-- 1-5, 6-20, 21+).
-- Day: the day of the attempt's start event, message_received or
-- ask_ai_command_invoked, so a /ask-ai call is dated by its invocation.
-- Dialect: Postgres may use percentile_disc(0.5) and percentile_disc(0.95);
-- ClickHouse uses quantile(0.5)(latency_ms) and quantile(0.95)(latency_ms).
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
calls AS (
    SELECT
        c.attempt,
        COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
        MAX(c.source) AS source,
        MAX(c.model) AS model,
        MAX(CAST(c.latency_ms AS INTEGER)) AS latency_ms,
        MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
    FROM eligible c
    LEFT JOIN eligible ctx
           ON ctx.attempt = c.attempt
          AND ctx.event_name = 'thread_context_loaded'
    LEFT JOIN started s ON s.attempt = c.attempt
    WHERE c.event_name = 'model_completion_finished'
      AND c.outcome = 'ok'
      AND c.source IN ('message', 'slash_command')
    GROUP BY c.attempt
),
bucketed AS (
    SELECT
        c.attempt,
        c.day,
        c.source,
        COALESCE(c.model, 'unknown') AS model,
        c.latency_ms,
        CASE
            WHEN c.source = 'slash_command' THEN '0'
            WHEN c.context_message_count IS NULL THEN 'unknown'
            WHEN c.context_message_count <= 5 THEN '1-5'
            WHEN c.context_message_count <= 20 THEN '6-20'
            ELSE '21+'
        END AS context_bucket
    FROM calls c
),
days AS (
    SELECT DISTINCT b.day FROM bucketed b
),
ranked_days AS (
    SELECT d.day, (SELECT COUNT(*) FROM days x WHERE x.day <= d.day) AS rn
    FROM days d
),
anchors AS (
    SELECT a.day AS anchor_day, w.rn AS window_rn
    FROM ranked_days a
    JOIN ranked_days w ON w.rn <= a.rn AND w.rn > a.rn - 7
),
samples AS (
    SELECT
        b.day AS label_day,
        'daily' AS window_kind,
        b.source,
        b.model,
        b.context_bucket,
        b.latency_ms
    FROM bucketed b
    UNION ALL
    SELECT
        an.anchor_day,
        '7-day',
        b.source,
        b.model,
        b.context_bucket,
        b.latency_ms
    FROM anchors an
    JOIN ranked_days d ON d.rn = an.window_rn
    JOIN bucketed b ON b.day = d.day
),
scored AS (
    SELECT
        s.label_day,
        s.window_kind,
        s.source,
        s.model,
        s.context_bucket,
        s.latency_ms,
        ROW_NUMBER() OVER (
            PARTITION BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket
            ORDER BY s.latency_ms
        ) AS rn,
        COUNT(*) OVER (
            PARTITION BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket
        ) AS n
    FROM samples s
)
SELECT
    s.label_day AS day,
    s.window_kind,
    s.source,
    s.model,
    s.context_bucket,
    s.n AS calls,
    MAX(CASE WHEN s.rn = (s.n + 1) / 2 THEN s.latency_ms END) AS p50_ms,
    MAX(CASE WHEN s.rn = (19 * s.n + 19) / 20 THEN s.latency_ms END) AS p95_ms
FROM scored s
GROUP BY s.label_day, s.window_kind, s.source, s.model, s.context_bucket, s.n
UNION ALL
SELECT '(no data)', 'none', 'all', 'all', 'all', 0, NULL, NULL
WHERE NOT EXISTS (SELECT 1 FROM scored)
-- daily before 7-day: window_kind DESC, since 'daily' sorts after '7-day'.
ORDER BY 1, 2 DESC, 3, 4, 5;

-- M4 — Error rate.
--
-- Numerator: distinct attempts with handler_failed, one count per attempt at the
-- step where it first failed. Denominator: M1 for the message journey, distinct
-- request_id with ask_ai_command_invoked for the /ask-ai journey.
-- Window: daily; add the 7-day rolling value with the M2 pattern.
-- Splits: source, error_class, failed_step, channel_type. The last three splits
-- count message-journey failures against the M1 denominator; repeat the pattern
-- with source = slash_command for the command journey.
-- Day: the day of the attempt's start event, message_received or
-- ask_ai_command_invoked, so a failure after UTC midnight stays on the day of
-- the message or command that failed, and a /ask-ai failure keeps the same day
-- as its denominator.
-- Dialect: ClickHouse uses toDate(ts); Postgres and ClickHouse both keep the same
-- join, so no substitution is needed beyond the day bucket.
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
message_attempts AS (
    SELECT e.attempt, COALESCE(MIN(s.start_day), MIN(e.day)) AS day
    FROM eligible e
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.source = 'message'
      AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
    GROUP BY e.attempt
),
slash_attempts AS (
    SELECT e.attempt, MIN(e.day) AS day
    FROM eligible e
    WHERE e.event_name = 'ask_ai_command_invoked'
    GROUP BY e.attempt
),
failures AS (
    SELECT
        e.attempt,
        COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
        MAX(e.source) AS source,
        MAX(e.error_class) AS error_class,
        MAX(e.failed_step) AS failed_step,
        MAX(e.channel_type) AS channel_type
    FROM eligible e
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.event_name = 'handler_failed'
    GROUP BY e.attempt
),
denominators AS (
    SELECT a.day, 'message' AS source, COUNT(*) AS attempts
    FROM message_attempts a
    GROUP BY a.day
    UNION ALL
    SELECT a.day, 'slash_command', COUNT(*)
    FROM slash_attempts a
    GROUP BY a.day
),
grouped AS (
    SELECT f.day, 'by_source' AS split, COALESCE(f.source, 'unknown') AS cohort_value,
           COUNT(*) AS errors
    FROM failures f
    GROUP BY f.day, COALESCE(f.source, 'unknown')
    UNION ALL
    SELECT f.day, 'by_error_class', COALESCE(f.error_class, 'unknown'), COUNT(*)
    FROM failures f
    WHERE f.source = 'message'
    GROUP BY f.day, COALESCE(f.error_class, 'unknown')
    UNION ALL
    SELECT f.day, 'by_failed_step', COALESCE(f.failed_step, 'unknown'), COUNT(*)
    FROM failures f
    WHERE f.source = 'message'
    GROUP BY f.day, COALESCE(f.failed_step, 'unknown')
    UNION ALL
    SELECT f.day, 'by_channel_type', COALESCE(f.channel_type, 'unknown'), COUNT(*)
    FROM failures f
    WHERE f.source = 'message'
    GROUP BY f.day, COALESCE(f.channel_type, 'unknown')
)
SELECT
    g.day,
    g.split,
    g.cohort_value,
    g.errors,
    d.attempts,
    CASE WHEN d.attempts IS NULL OR d.attempts = 0 THEN NULL
         ELSE round(100.0 * g.errors / d.attempts, 1) END AS error_rate_pct
FROM grouped g
LEFT JOIN denominators d
       ON d.day = g.day
      AND d.source = CASE WHEN g.split = 'by_source' THEN g.cohort_value ELSE 'message' END
UNION ALL
SELECT '(no data)', 'by_source', 'message', 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM grouped)
ORDER BY 1, 2, 3;

-- M5 — Completion fallback rate.
--
-- Numerator: distinct attempts with model_completion_finished and
-- outcome = fallback. Denominator: all model_completion_finished attempts.
-- Window: daily with the 7-day rolling value. Splits: total, model, source,
-- context_message_count bucket.
-- Day: the day of the attempt's start event, message_received or
-- ask_ai_command_invoked, so a /ask-ai call is dated by its invocation.
-- Dialect: Postgres may use RANGE BETWEEN INTERVAL '6 days' PRECEDING; ClickHouse
-- uses quantile-free sums over toDate(ts) with a 7-day range.
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
calls AS (
    SELECT
        c.attempt,
        COALESCE(MIN(s.start_day), MIN(c.day)) AS day,
        MAX(c.source) AS source,
        MAX(c.model) AS model,
        MAX(CASE WHEN c.outcome = 'fallback' THEN 1 ELSE 0 END) AS is_fallback,
        MAX(CAST(ctx.context_message_count AS INTEGER)) AS context_message_count
    FROM eligible c
    LEFT JOIN eligible ctx
           ON ctx.attempt = c.attempt
          AND ctx.event_name = 'thread_context_loaded'
    LEFT JOIN started s ON s.attempt = c.attempt
    WHERE c.event_name = 'model_completion_finished'
    GROUP BY c.attempt
),
bucketed AS (
    SELECT
        c.day,
        COALESCE(c.source, 'unknown') AS source,
        COALESCE(c.model, 'unknown') AS model,
        c.is_fallback,
        CASE
            WHEN c.source = 'slash_command' THEN '0'
            WHEN c.context_message_count IS NULL THEN 'unknown'
            WHEN c.context_message_count <= 5 THEN '1-5'
            WHEN c.context_message_count <= 20 THEN '6-20'
            ELSE '21+'
        END AS context_bucket
    FROM calls c
),
cohorts AS (
    SELECT b.day, 'total' AS split, 'all' AS cohort_value, COUNT(*) AS calls, SUM(b.is_fallback) AS fallbacks
    FROM bucketed b
    GROUP BY b.day
    UNION ALL
    SELECT b.day, 'by_model', b.model, COUNT(*), SUM(b.is_fallback)
    FROM bucketed b
    GROUP BY b.day, b.model
    UNION ALL
    SELECT b.day, 'by_source', b.source, COUNT(*), SUM(b.is_fallback)
    FROM bucketed b
    GROUP BY b.day, b.source
    UNION ALL
    SELECT b.day, 'by_context_bucket', b.context_bucket, COUNT(*), SUM(b.is_fallback)
    FROM bucketed b
    GROUP BY b.day, b.context_bucket
),
scored AS (
    SELECT
        c.day,
        c.split,
        c.cohort_value,
        c.calls,
        c.fallbacks,
        SUM(c.calls) OVER (
            PARTITION BY c.split, c.cohort_value ORDER BY c.day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS rolling_calls,
        SUM(c.fallbacks) OVER (
            PARTITION BY c.split, c.cohort_value ORDER BY c.day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS rolling_fallbacks
    FROM cohorts c
)
SELECT
    s.day,
    s.split,
    s.cohort_value,
    s.calls,
    s.fallbacks,
    CASE WHEN s.calls = 0 THEN NULL
         ELSE round(100.0 * s.fallbacks / s.calls, 1) END AS daily_rate_pct,
    s.rolling_calls,
    s.rolling_fallbacks,
    CASE WHEN s.rolling_calls = 0 THEN NULL
         ELSE round(100.0 * s.rolling_fallbacks / s.rolling_calls, 1) END AS rolling_rate_pct
FROM scored s
UNION ALL
SELECT '(no data)', 'total', 'all', 0, 0, NULL, 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM scored)
ORDER BY 1, 2, 3;

-- M6 — Thread context load failure rate.
--
-- Numerator: distinct attempts with handler_failed where
-- failed_step = 'thread_context_loaded' and source = message. Denominator: M1
-- for the message journey, so a thread read that failed counts against every
-- message attempt, including the ones that never reached a model call.
-- Window: two rows per day and split, told apart by window_kind. 'daily' holds
-- that day's own rate, and '7-day' the rolling window that ends on it, so
-- `calls` is the sample size of the row it is on. Report the rate with both
-- counts.
-- Splits: total, channel_type, thread_reply. Those two columns arrive only with
-- #31, so a store that predates it leaves them NULL; the attempt stays in the
-- denominator and its cohort reads NULL rather than being dropped.
-- Day: the day of the attempt's message_received event, so a failure after UTC
-- midnight stays on its start day. In a store that predates #31 the attempt key
-- is the fallback key, so one attempt's events stay separate rows and `calls`
-- counts events rather than attempts.
-- Dialect: Postgres may use ts::date and RANGE BETWEEN INTERVAL '6 days'
-- PRECEDING; ClickHouse uses toDate(ts) and WITH TOTALS.
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
attempts AS (
    SELECT
        e.attempt,
        COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
        MAX(e.channel_type) AS channel_type,
        MAX(e.thread_reply) AS thread_reply,
        MAX(CASE
                WHEN e.event_name = 'handler_failed'
                 AND e.failed_step = 'thread_context_loaded'
                THEN 1
                ELSE 0
            END) AS is_context_failure
    FROM eligible e
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.source = 'message'
      AND e.event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed')
    GROUP BY e.attempt
),
cohorts AS (
    SELECT a.day, 'total' AS split, 'all' AS cohort_value,
           COUNT(*) AS calls, SUM(a.is_context_failure) AS failures
    FROM attempts a
    GROUP BY a.day
    UNION ALL
    SELECT a.day, 'by_channel_type', a.channel_type, COUNT(*), SUM(a.is_context_failure)
    FROM attempts a
    GROUP BY a.day, a.channel_type
    UNION ALL
    SELECT a.day, 'by_thread_reply', a.thread_reply, COUNT(*), SUM(a.is_context_failure)
    FROM attempts a
    GROUP BY a.day, a.thread_reply
),
scored AS (
    SELECT
        c.day,
        c.split,
        c.cohort_value,
        c.calls,
        c.failures,
        SUM(c.calls) OVER (
            PARTITION BY c.split, c.cohort_value ORDER BY c.day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS rolling_calls,
        SUM(c.failures) OVER (
            PARTITION BY c.split, c.cohort_value ORDER BY c.day
            ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
        ) AS rolling_failures
    FROM cohorts c
)
SELECT
    s.day,
    'daily' AS window_kind,
    s.split,
    s.cohort_value,
    s.failures,
    s.calls,
    CASE WHEN s.calls = 0 THEN NULL
         ELSE round(100.0 * s.failures / s.calls, 1) END AS failure_rate_pct
FROM scored s
UNION ALL
SELECT
    s.day,
    '7-day',
    s.split,
    s.cohort_value,
    s.rolling_failures,
    s.rolling_calls,
    CASE WHEN s.rolling_calls = 0 THEN NULL
         ELSE round(100.0 * s.rolling_failures / s.rolling_calls, 1) END
FROM scored s
UNION ALL
SELECT '(no data)', 'none', 'total', 'all', 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM scored)
-- daily before 7-day: window_kind DESC, since 'daily' sorts after '7-day'.
ORDER BY 1, 2 DESC, 3, 4;

-- M7 — /ask-ai usage.
--
-- Counting unit: one /ask-ai attempt per request_id. `calls` is the invocation
-- count, `users` the distinct user_key count, `successes` the attempts that
-- posted a reply with outcome = ok, and success_rate_pct is successes over
-- calls.
-- Window: two rows per day, told apart by window_kind. 'daily' holds that day's
-- own counts, and '7-day' the rolling window that ends on it; `users` is
-- counted distinct over the whole window, never summed from daily values.
-- Cohort: aggregates only, as the definition asks. The split column names the
-- aggregate, so the row shape matches M6; group commands on team_id for a
-- per-team split.
-- Day: the day of the attempt's ask_ai_command_invoked event, so a reply posted
-- after UTC midnight stays on the day of its command.
-- Join key: request_id arrives with #31. A store that predates it has no key to
-- pair an invocation with its reply, so success_rate_pct is NULL on any row that
-- holds an invocation without a key, never 0, and the query never pairs rows
-- that share no key. Under the fallback key an invocation and its reply also
-- carry different keys, because their timestamps differ, so the same rule holds:
-- `calls` and `users` still report that traffic and the rate stays NULL.
-- Dialect: Postgres may use ts::date and RANGE BETWEEN INTERVAL '6 days'
-- PRECEDING; ClickHouse uses toDate(ts) with a 7-day range.
WITH test_traffic AS (
    SELECT 'TTEST' AS team_id, 'test-user' AS user_key
),
eligible AS (
    SELECT substr(e.ts, 1, 10) AS day,
           COALESCE(e.request_id, e.distinct_id || '|' || e.ts) AS attempt,
           e.*
    FROM events e
    WHERE NOT EXISTS (
        SELECT 1 FROM test_traffic t
        WHERE t.team_id = e.team_id OR t.user_key = e.user_key
    )
),
started AS (
    SELECT attempt, MIN(substr(ts, 1, 10)) AS start_day
    FROM eligible
    WHERE event_name IN ('message_received', 'ask_ai_command_invoked')
    GROUP BY attempt
),
commands AS (
    SELECT
        e.attempt,
        COALESCE(MIN(s.start_day), MIN(e.day)) AS day,
        MAX(CASE WHEN e.event_name = 'ask_ai_command_invoked' THEN 1 ELSE 0 END) AS is_invocation,
        MAX(CASE WHEN e.event_name = 'reply_posted' AND e.outcome = 'ok' THEN 1 ELSE 0 END) AS is_success,
        MAX(CASE WHEN e.request_id IS NOT NULL THEN 1 ELSE 0 END) AS is_keyed,
        MAX(e.team_id) AS team_id,
        MAX(e.user_key) AS user_key
    FROM eligible e
    LEFT JOIN started s ON s.attempt = e.attempt
    WHERE e.source = 'slash_command'
      AND e.event_name IN ('ask_ai_command_invoked', 'reply_posted', 'handler_failed')
    GROUP BY e.attempt
),
daily AS (
    SELECT
        c.day,
        COUNT(*) AS calls,
        COUNT(DISTINCT c.user_key) AS users,
        SUM(c.is_success) AS successes,
        MIN(c.is_keyed) AS has_request_id
    FROM commands c
    WHERE c.is_invocation = 1
    GROUP BY c.day
),
days AS (
    SELECT d.day FROM daily d
),
ranked_days AS (
    SELECT d.day, (SELECT COUNT(*) FROM days x WHERE x.day <= d.day) AS rn
    FROM days d
),
anchors AS (
    SELECT a.day AS anchor_day, w.rn AS window_rn
    FROM ranked_days a
    JOIN ranked_days w ON w.rn <= a.rn AND w.rn > a.rn - 7
),
windowed AS (
    SELECT
        an.anchor_day AS day,
        COUNT(*) AS calls,
        COUNT(DISTINCT c.user_key) AS users,
        SUM(c.is_success) AS successes,
        MIN(c.is_keyed) AS has_request_id
    FROM anchors an
    JOIN ranked_days d ON d.rn = an.window_rn
    JOIN commands c ON c.day = d.day
    WHERE c.is_invocation = 1
    GROUP BY an.anchor_day
),
scored AS (
    SELECT d.day, 'daily' AS window_kind, d.calls, d.users, d.successes, d.has_request_id
    FROM daily d
    UNION ALL
    SELECT w.day, '7-day', w.calls, w.users, w.successes, w.has_request_id
    FROM windowed w
)
SELECT
    s.day,
    s.window_kind,
    'total' AS split,
    'all' AS cohort_value,
    s.calls,
    s.users,
    s.successes,
    CASE WHEN s.calls = 0 OR s.has_request_id = 0 THEN NULL
         ELSE round(100.0 * s.successes / s.calls, 1) END AS success_rate_pct
FROM scored s
UNION ALL
SELECT '(no data)', 'none', 'total', 'all', 0, 0, 0, NULL
WHERE NOT EXISTS (SELECT 1 FROM scored)
-- daily before 7-day: window_kind DESC, since 'daily' sorts after '7-day'.
ORDER BY 1, 2 DESC;
