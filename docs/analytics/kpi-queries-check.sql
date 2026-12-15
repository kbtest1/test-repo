-- Self-check for kpi-queries.sql.
--
-- Run: sqlite3 /tmp/kpi.db < docs/analytics/kpi-queries-check.sql
-- python3 -c "import sqlite3,functools as F;c=sqlite3.connect(':memory:');L=F.reduce(lambda a,l:(a[:-1]+[a[-1]+l,'']) if sqlite3.complete_statement(a[-1]+l) else a[:-1]+[a[-1]+l],open('docs/analytics/kpi-queries-check.sql'),['']);[print('\n'.join('|'.join(map(str,r)) for r in q.fetchall())) if (q:=c.execute(s)).description else None for s in L if s.strip()]"  # no sqlite3 CLI needed: Python 3.8+ stdlib, checked on 3.12
--
-- `distinct_id` is populated after each insert with `team_id:user_key`, which is
-- the value #27's client sends. Every row keeps a `request_id`, so the fallback
-- attempt key never decides a group here and no assertion value changes.
--
-- The file spans 2026-11-26 to 2026-11-30, including zero-traffic days, and
-- runs the seven reference queries from kpi-queries.sql over that fixture,
-- unchanged. Every row must print PASS. The base synthetic day is 2026-11-26:
-- 21 raw rows over 6 attempts, 10 of which carry a handled event, so
-- deduplication by request_id changes the answer: M1 is 6, not 10. The later
-- blocks add exclusion rows, three attempts that cross UTC midnight on
-- 2026-11-29/2026-11-30, and the M6 and M7 rows.
--
-- Expected values: M1 = 6, M2 = 2/6 = 33.3%, M3 p50 = 200 ms and p95 = 300 ms
-- with n = 3 in both the daily and the 7-day window, M4 = 2/6 = 33.3%,
-- M5 = 1/4 = 25.0%.
--
-- M3 has six assertion branches, one per window and percentile, and SQLite
-- rejects the wrapped `WITH q AS (<statement>)` form at that count with
-- "VIEWs and/or subqueries nested too deep". Its two blocks therefore
-- materialise the statement's rows in a temp table and assert against that.
--
-- The file then adds three attempts that cross UTC midnight: a message received
-- at 2026-11-29T23:59:50Z and answered at 2026-11-30T00:00:02Z, a message
-- received at 2026-11-29T23:59:55Z and failed at 2026-11-30T00:00:05Z, and a
-- /ask-ai command invoked at 2026-11-29T23:59:50Z and failed at
-- 2026-11-30T00:00:05Z. Every statement must count all three on their start day,
-- 2026-11-29, and add no row for 2026-11-30. Those rows are deleted at the end,
-- so the values listed above stay as they are.

DROP TABLE IF EXISTS events;

CREATE TABLE events (
    event_name TEXT,
    distinct_id TEXT,
    request_id TEXT,
    team_id TEXT,
    user_key TEXT,
    source TEXT,
    outcome TEXT,
    failed_step TEXT,
    error_class TEXT,
    latency_ms INTEGER,
    duration_ms INTEGER,
    slack_ok TEXT,
    thread_reply TEXT,
    channel_type TEXT,
    model TEXT,
    message_length_bucket TEXT,
    response_length_bucket TEXT,
    context_message_count INTEGER,
    ts TEXT
);

-- Base fixture day, 2026-11-26. Six attempts on team T01: A1 and A2 answer and
-- post, A3 answers but Slack rejects the post, A4 returns the fallback
-- sentence, A5 fails in the model call, and A6 fails in the thread read.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('message_received', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, 'short', NULL, NULL, '2026-11-26T09:00:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, NULL, NULL, 2, '2026-11-26T09:00:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', 'ok', NULL, NULL, 150, 150, NULL, 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-26T09:00:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000001', 'T01', 'k1', 'message', 'ok', NULL, NULL, 160, NULL, 'true', 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-26T09:00:03Z'),
('message_received', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, 'medium', NULL, NULL, '2026-11-26T09:05:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, NULL, NULL, 3, '2026-11-26T09:05:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', 'ok', NULL, NULL, 200, 200, NULL, 'true', 'dm', 'gpt-4o-mini', NULL, 'medium', NULL, '2026-11-26T09:05:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000002', 'T01', 'k2', 'message', 'ok', NULL, NULL, 210, NULL, 'true', 'true', 'dm', NULL, NULL, NULL, NULL, '2026-11-26T09:05:03Z'),
('message_received', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'group', NULL, 'short', NULL, NULL, '2026-11-26T09:10:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'group', NULL, NULL, NULL, 4, '2026-11-26T09:10:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', 'ok', NULL, NULL, 300, 300, NULL, 'false', 'group', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-26T09:10:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000003', 'T01', 'k1', 'message', 'ok', NULL, NULL, 320, NULL, 'false', 'false', 'group', NULL, NULL, NULL, NULL, '2026-11-26T09:10:03Z'),
('message_received', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'channel', NULL, 'long', NULL, NULL, '2026-11-26T09:15:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'channel', NULL, NULL, NULL, 2, '2026-11-26T09:15:01Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', 'fallback', NULL, NULL, 250, 250, NULL, 'true', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-26T09:15:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000004', 'T01', 'k3', 'message', 'fallback', NULL, NULL, 260, NULL, 'true', 'true', 'channel', NULL, NULL, NULL, NULL, '2026-11-26T09:15:03Z'),
('message_received', '10000000-0000-4000-8000-000000000005', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'dm', NULL, 'short', NULL, NULL, '2026-11-26T09:20:00Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000005', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'dm', NULL, NULL, NULL, 2, '2026-11-26T09:20:01Z'),
('handler_failed', '10000000-0000-4000-8000-000000000005', 'T01', 'k2', 'message', NULL, 'model_completion_finished', 'timeout', 30000, 30000, 'false', 'false', 'dm', NULL, NULL, NULL, NULL, '2026-11-26T09:20:02Z'),
('message_received', '10000000-0000-4000-8000-000000000006', 'T01', 'k3', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'group', NULL, 'medium', NULL, NULL, '2026-11-26T09:25:00Z'),
('handler_failed', '10000000-0000-4000-8000-000000000006', 'T01', 'k3', 'message', NULL, 'thread_context_loaded', 'network_error', 900, 900, 'false', 'true', 'group', NULL, NULL, NULL, NULL, '2026-11-26T09:25:01Z');
UPDATE events SET distinct_id = team_id || ':' || user_key;

-- Negative control: raw rows, handled rows, and distinct attempts differ, so a
-- query that forgets to deduplicate on request_id cannot match M1 below.
SELECT 'control raw rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 21 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events;

SELECT 'control handled rows' AS metric, COUNT(*) AS value,
       CASE WHEN COUNT(*) = 10 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events
WHERE source = 'message'
  AND event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed');

SELECT 'control distinct attempts' AS metric, COUNT(DISTINCT request_id) AS value,
       CASE WHEN COUNT(DISTINCT request_id) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM events
WHERE source = 'message'
  AND event_name IN ('model_completion_finished', 'reply_posted', 'handler_failed');

-- M1 — Messages handled per day. Expected 6, not the 10 handled rows.
SELECT 'M1' AS metric, COALESCE(MAX(q.messages_handled), -1) AS value,
       CASE WHEN COALESCE(MAX(q.messages_handled), -1) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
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
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

-- M2 — Reply success rate. Expected 2 of 6 attempts: 33.3%.
SELECT 'M2' AS metric, COALESCE(MAX(q.rolling_rate_pct), -1) AS value,
       CASE WHEN COALESCE(MAX(q.rolling_rate_pct), -1) = 33.3 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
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
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

-- M3 — Model latency. The fixture holds one day of calls, so both windows
-- report the same three calls: daily p50 = 200 ms, p95 = 300 ms, n = 3, and
-- the 7-day window the same.
DROP TABLE IF EXISTS m3_rows;
CREATE TEMP TABLE m3_rows AS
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
SELECT 'M3 daily p50' AS metric, COALESCE(MAX(p50_ms), -1) AS value,
       CASE WHEN COALESCE(MAX(p50_ms), -1) = 200 THEN 'PASS' ELSE 'FAIL' END AS result
FROM m3_rows WHERE window_kind = 'daily'
UNION ALL
SELECT 'M3 daily p95', COALESCE(MAX(p95_ms), -1),
       CASE WHEN COALESCE(MAX(p95_ms), -1) = 300 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = 'daily'
UNION ALL
SELECT 'M3 daily n', COALESCE(MAX(calls), -1),
       CASE WHEN COALESCE(MAX(calls), -1) = 3 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = 'daily'
UNION ALL
SELECT 'M3 7-day p50', COALESCE(MAX(p50_ms), -1),
       CASE WHEN COALESCE(MAX(p50_ms), -1) = 200 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = '7-day'
UNION ALL
SELECT 'M3 7-day p95', COALESCE(MAX(p95_ms), -1),
       CASE WHEN COALESCE(MAX(p95_ms), -1) = 300 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = '7-day'
UNION ALL
SELECT 'M3 7-day n', COALESCE(MAX(calls), -1),
       CASE WHEN COALESCE(MAX(calls), -1) = 3 THEN 'PASS' ELSE 'FAIL' END
FROM m3_rows WHERE window_kind = '7-day';

-- M4 — Error rate. Expected 2 of 6 message attempts: 33.3%.
SELECT 'M4' AS metric, COALESCE(MAX(q.error_rate_pct), -1) AS value,
       CASE WHEN COALESCE(MAX(q.error_rate_pct), -1) = 33.3 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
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
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'by_source' AND q.cohort_value = 'message';

-- M5 — Completion fallback rate. Expected 1 of 4 completions: 25.0%.
SELECT 'M5' AS metric, COALESCE(MAX(q.rolling_rate_pct), -1) AS value,
       CASE WHEN COALESCE(MAX(q.rolling_rate_pct), -1) = 25.0 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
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
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

-- Exclusions: a row from the test channel and the test user must change nothing.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
    ('model_completion_finished', '10000000-0000-4000-8000-0000000000ff', 'TTEST', 'test-user', 'message', 'ok',
     NULL, NULL, 120, 120, 'true', 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL,
     '2026-11-26T09:30:00Z');
UPDATE events SET distinct_id = team_id || ':' || user_key;

SELECT 'exclusions' AS metric, COALESCE(MAX(q.messages_handled), -1) AS value,
       CASE WHEN COALESCE(MAX(q.messages_handled), -1) = 6 THEN 'PASS' ELSE 'FAIL' END AS result
FROM (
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
    ORDER BY 1, 2, 3
) q
WHERE q.split = 'total';

DELETE FROM events WHERE request_id = '10000000-0000-4000-8000-0000000000ff';

-- Crossing attempts: three attempts start just before UTC midnight on the
-- 2026-11-29 and finish just after it on 2026-11-30. The first completes and
-- posts after midnight, the second fails while posting after midnight, and the
-- third is a /ask-ai command that fails while posting after midnight. Every
-- statement below must count all three on their start day, 2026-11-29, and
-- count no row at all on 2026-11-30.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('message_received', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, 'short', NULL, NULL, '2026-11-29T23:59:50Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, NULL, NULL, 2, '2026-11-29T23:59:51Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', 'ok', NULL, NULL, 180, 180, NULL, 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-30T00:00:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000007', 'T01', 'k1', 'message', 'ok', NULL, NULL, 190, NULL, 'true', 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-30T00:00:05Z'),
('message_received', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, 'medium', NULL, NULL, '2026-11-29T23:59:55Z'),
('thread_context_loaded', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', NULL, NULL, NULL, NULL, NULL, NULL, 'true', 'dm', NULL, NULL, NULL, 3, '2026-11-29T23:59:56Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', 'ok', NULL, NULL, 120, 120, NULL, 'true', 'dm', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-29T23:59:57Z'),
('handler_failed', '10000000-0000-4000-8000-000000000008', 'T01', 'k2', 'message', NULL, 'reply_posted', 'slack_error', 13000, 13000, 'false', 'true', 'dm', NULL, NULL, NULL, NULL, '2026-11-30T00:00:08Z'),
('ask_ai_command_invoked', '10000000-0000-4000-8000-000000000009', 'T01', 'k3', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-29T23:59:50Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000009', 'T01', 'k3', 'slash_command', 'ok', NULL, NULL, 140, 140, NULL, 'false', 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-29T23:59:52Z'),
('handler_failed', '10000000-0000-4000-8000-000000000009', 'T01', 'k3', 'slash_command', NULL, 'reply_posted', 'slack_error', 15000, 15000, 'false', 'false', 'channel', NULL, NULL, NULL, NULL, '2026-11-30T00:00:05Z');
UPDATE events SET distinct_id = team_id || ':' || user_key;

-- M1: both attempts count on 2026-11-29, and 2026-11-30 has no row.
WITH q AS (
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
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M1 start day' AS metric, 2 AS expected,
           (SELECT q.messages_handled FROM q WHERE q.day = '2026-11-29' AND q.split = 'total') AS value
    UNION ALL
    SELECT 'crossing M1 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M2: one of the two attempts posted a reply Slack accepted, so the start day
-- reads 1 of 2 = 50.0%, and 2026-11-30 has no row.
WITH q AS (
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
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M2 start day rate' AS metric, 50 AS expected,
           (SELECT q.daily_rate_pct FROM q WHERE q.day = '2026-11-29' AND q.split = 'total') AS value
    UNION ALL
    SELECT 'crossing M2 start day successes' AS metric, 1 AS expected,
           (SELECT q.successes FROM q WHERE q.day = '2026-11-29' AND q.split = 'total') AS value
    UNION ALL
    SELECT 'crossing M2 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M3: the daily row for 2026-11-29 holds the two crossing completions (n = 2,
-- p50 120 ms, p95 180 ms). The 7-day row for the same day also holds the three
-- completions of 2026-11-26 (n = 5, p50 180 ms, p95 300 ms). A crossing
-- completion left on 2026-11-30 would also produce a row for that day, in
-- either window.
DROP TABLE IF EXISTS m3_crossing_rows;
CREATE TEMP TABLE m3_crossing_rows AS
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
WITH checks AS (
    SELECT 'crossing M3 start day 7-day p50' AS metric, 180 AS expected,
           (SELECT p50_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = '7-day' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day 7-day p95' AS metric, 300 AS expected,
           (SELECT p95_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = '7-day' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day 7-day n' AS metric, 5 AS expected,
           (SELECT calls FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = '7-day' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day daily p50' AS metric, 120 AS expected,
           (SELECT p50_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = 'daily' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day daily p95' AS metric, 180 AS expected,
           (SELECT p95_ms FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = 'daily' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 start day daily n' AS metric, 2 AS expected,
           (SELECT calls FROM m3_crossing_rows WHERE day = '2026-11-29' AND window_kind = 'daily' AND source = 'message' AND model = 'gpt-4o-mini') AS value
    UNION ALL
    SELECT 'crossing M3 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM m3_crossing_rows WHERE day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M4: the message failure after midnight counts against the start day, 1 error
-- in 2 attempts, the /ask-ai failure keeps the day of its invocation, 1 error in
-- 1 attempt, and 2026-11-30 has no row.
WITH q AS (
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
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M4 start day errors' AS metric, 1 AS expected,
           (SELECT q.errors FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M4 start day attempts' AS metric, 2 AS expected,
           (SELECT q.attempts FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M4 slash start day errors' AS metric, 1 AS expected,
           (SELECT q.errors FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'slash_command') AS value
    UNION ALL
    SELECT 'crossing M4 slash start day attempts' AS metric, 1 AS expected,
           (SELECT q.attempts FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'slash_command') AS value
    UNION ALL
    SELECT 'crossing M4 slash start day rate' AS metric, 100 AS expected,
           (SELECT q.error_rate_pct FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'slash_command') AS value
    UNION ALL
    SELECT 'crossing M4 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M5: both message completions are on 2026-11-29 and neither is a fallback,
-- and 2026-11-30 has no row.
WITH q AS (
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
    ORDER BY 1, 2, 3
),
checks AS (
    SELECT 'crossing M5 start day calls' AS metric, 2 AS expected,
           (SELECT q.calls FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M5 start day fallbacks' AS metric, 0 AS expected,
           (SELECT q.fallbacks FROM q WHERE q.day = '2026-11-29' AND q.split = 'by_source' AND q.cohort_value = 'message') AS value
    UNION ALL
    SELECT 'crossing M5 next day' AS metric, 0 AS expected,
           (SELECT COUNT(*) FROM q WHERE q.day = '2026-11-30') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

DELETE FROM events WHERE request_id IN ('10000000-0000-4000-8000-000000000007', '10000000-0000-4000-8000-000000000008', '10000000-0000-4000-8000-000000000009');

-- M6 — Thread context load failure rate. One of the six attempts, A6, failed
-- while loading thread context, so the numerator is 1, the M1 denominator is 6,
-- and the rate is 1/6 = 16.7%.
DROP TABLE IF EXISTS m6_rows;
CREATE TEMP TABLE m6_rows AS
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
-- midnight stays on its start day. A row with no request_id, as in a store that
-- predates #31, is its own attempt, so the dedupe falls back to its `ts`.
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
WITH checks AS (
    SELECT 'M6 failures' AS metric, 1 AS expected,
           (SELECT failures FROM m6_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total') AS value
    UNION ALL
    SELECT 'M6 attempts' AS metric, 6 AS expected,
           (SELECT calls FROM m6_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total') AS value
    UNION ALL
    SELECT 'M6 rate' AS metric, 16.7 AS expected,
           (SELECT failure_rate_pct FROM m6_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total') AS value
    UNION ALL
    SELECT 'M6 7-day rate' AS metric, 16.7 AS expected,
           (SELECT failure_rate_pct FROM m6_rows WHERE day = '2026-11-26' AND window_kind = '7-day' AND split = 'total') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M6 mutation control: the same statement with the failed_step filter removed
-- counts A5's model failure as well, so the numerator moves to 2 and the rate to
-- 2/6 = 33.3%. A query that ignores failed_step cannot pass both blocks.
DROP TABLE IF EXISTS m6_mutation_rows;
CREATE TEMP TABLE m6_mutation_rows AS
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
-- midnight stays on its start day. A row with no request_id, as in a store that
-- predates #31, is its own attempt, so the dedupe falls back to its `ts`.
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
WITH checks AS (
    SELECT 'M6 mutation failures' AS metric, 2 AS expected,
           (SELECT failures FROM m6_mutation_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total') AS value
    UNION ALL
    SELECT 'M6 mutation rate' AS metric, 33.3 AS expected,
           (SELECT failure_rate_pct FROM m6_mutation_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total') AS value
    UNION ALL
    SELECT 'M6 mutation rate differs' AS metric, 1 AS expected,
           (SELECT CASE WHEN
                       (SELECT failure_rate_pct FROM m6_mutation_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total')
                    <> (SELECT failure_rate_pct FROM m6_rows WHERE day = '2026-11-26' AND window_kind = 'daily' AND split = 'total')
                    THEN 1 ELSE 0 END) AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M6 null cohort: one attempt carries no channel_type and no thread_reply,
-- because those columns arrive only with #31. The attempt must stay in the
-- denominator and in its own cohort row, whose value reads NULL, so a store
-- that predates #31 reports the rate instead of dropping the attempt.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('message_received', '10000000-0000-4000-8000-000000000010', 'T01', 'k1', 'message', NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'short', NULL, NULL, '2026-11-27T08:00:00Z'),
('handler_failed', '10000000-0000-4000-8000-000000000010', 'T01', 'k1', 'message', NULL, 'thread_context_loaded', 'network_error', 900, 900, 'false', NULL, NULL, NULL, NULL, NULL, NULL, '2026-11-27T08:00:01Z');
UPDATE events SET distinct_id = team_id || ':' || user_key;

DROP TABLE IF EXISTS m6_untyped_rows;
CREATE TEMP TABLE m6_untyped_rows AS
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
-- midnight stays on its start day. A row with no request_id, as in a store that
-- predates #31, is its own attempt, so the dedupe falls back to its `ts`.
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
WITH checks AS (
    SELECT 'M6 null cohort attempts' AS metric, 1 AS expected,
           (SELECT calls FROM m6_untyped_rows WHERE day = '2026-11-27' AND window_kind = 'daily' AND split = 'by_channel_type' AND cohort_value IS NULL) AS value
    UNION ALL
    SELECT 'M6 null cohort failures' AS metric, 1 AS expected,
           (SELECT failures FROM m6_untyped_rows WHERE day = '2026-11-27' AND window_kind = 'daily' AND split = 'by_channel_type' AND cohort_value IS NULL) AS value
    UNION ALL
    SELECT 'M6 null cohort rate' AS metric, 100.0 AS expected,
           (SELECT failure_rate_pct FROM m6_untyped_rows WHERE day = '2026-11-27' AND window_kind = 'daily' AND split = 'by_channel_type' AND cohort_value IS NULL) AS value
    UNION ALL
    SELECT 'M6 null thread_reply cohort attempts' AS metric, 1 AS expected,
           (SELECT calls FROM m6_untyped_rows WHERE day = '2026-11-27' AND window_kind = 'daily' AND split = 'by_thread_reply' AND cohort_value IS NULL) AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M7 — /ask-ai usage. Three invocations on 2026-11-27 by two distinct users,
-- two of them answered with outcome = ok and one failed, so the day reads 3
-- calls, 2 users and 2 of 3 = 66.7%. 2026-11-28 adds one invocation by a user
-- already seen, so its 7-day row reads 4 calls, still 2 distinct users, 3
-- successes and 75.0%: the window counts users distinct, it does not sum the
-- daily values.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('ask_ai_command_invoked', '10000000-0000-4000-8000-000000000020', 'T01', 'k1', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'channel', NULL, 'short', NULL, NULL, '2026-11-27T10:00:00Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000020', 'T01', 'k1', 'slash_command', 'ok', NULL, NULL, 140, 140, NULL, NULL, 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-27T10:00:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000020', 'T01', 'k1', 'slash_command', 'ok', NULL, NULL, 150, NULL, 'true', NULL, 'channel', NULL, NULL, NULL, NULL, '2026-11-27T10:00:03Z'),
('ask_ai_command_invoked', '10000000-0000-4000-8000-000000000021', 'T01', 'k2', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'channel', NULL, 'medium', NULL, NULL, '2026-11-27T10:05:00Z'),
('model_completion_finished', '10000000-0000-4000-8000-000000000021', 'T01', 'k2', 'slash_command', 'ok', NULL, NULL, 160, 160, NULL, NULL, 'channel', 'gpt-4o-mini', NULL, 'short', NULL, '2026-11-27T10:05:02Z'),
('reply_posted', '10000000-0000-4000-8000-000000000021', 'T01', 'k2', 'slash_command', 'ok', NULL, NULL, 170, NULL, 'true', NULL, 'channel', NULL, NULL, NULL, NULL, '2026-11-27T10:05:03Z'),
('ask_ai_command_invoked', '10000000-0000-4000-8000-000000000022', 'T01', 'k1', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'channel', NULL, 'short', NULL, NULL, '2026-11-27T10:10:00Z'),
('handler_failed', '10000000-0000-4000-8000-000000000022', 'T01', 'k1', 'slash_command', NULL, 'model_completion_finished', 'timeout', 30000, 30000, 'false', NULL, 'channel', NULL, NULL, NULL, NULL, '2026-11-27T10:10:02Z'),
('ask_ai_command_invoked', '10000000-0000-4000-8000-000000000023', 'T01', 'k2', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'channel', NULL, 'short', NULL, NULL, '2026-11-28T11:00:00Z'),
('reply_posted', '10000000-0000-4000-8000-000000000023', 'T01', 'k2', 'slash_command', 'ok', NULL, NULL, 180, NULL, 'true', NULL, 'channel', NULL, NULL, NULL, NULL, '2026-11-28T11:00:03Z');
UPDATE events SET distinct_id = team_id || ':' || user_key;

DROP TABLE IF EXISTS m7_rows;
CREATE TEMP TABLE m7_rows AS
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
-- that share no key. A row with no request_id is its own attempt, so `calls` and
-- `users` still report that traffic.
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
WITH checks AS (
    SELECT 'M7 day invocations' AS metric, 3 AS expected,
           (SELECT calls FROM m7_rows WHERE day = '2026-11-27' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 day users' AS metric, 2 AS expected,
           (SELECT users FROM m7_rows WHERE day = '2026-11-27' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 day successes' AS metric, 2 AS expected,
           (SELECT successes FROM m7_rows WHERE day = '2026-11-27' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 day rate' AS metric, 66.7 AS expected,
           (SELECT success_rate_pct FROM m7_rows WHERE day = '2026-11-27' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 day 7-day invocations' AS metric, 3 AS expected,
           (SELECT calls FROM m7_rows WHERE day = '2026-11-27' AND window_kind = '7-day') AS value
    UNION ALL
    SELECT 'M7 next day invocations' AS metric, 1 AS expected,
           (SELECT calls FROM m7_rows WHERE day = '2026-11-28' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 7-day invocations' AS metric, 4 AS expected,
           (SELECT calls FROM m7_rows WHERE day = '2026-11-28' AND window_kind = '7-day') AS value
    UNION ALL
    SELECT 'M7 7-day users' AS metric, 2 AS expected,
           (SELECT users FROM m7_rows WHERE day = '2026-11-28' AND window_kind = '7-day') AS value
    UNION ALL
    SELECT 'M7 7-day successes' AS metric, 3 AS expected,
           (SELECT successes FROM m7_rows WHERE day = '2026-11-28' AND window_kind = '7-day') AS value
    UNION ALL
    SELECT 'M7 7-day rate' AS metric, 75.0 AS expected,
           (SELECT success_rate_pct FROM m7_rows WHERE day = '2026-11-28' AND window_kind = '7-day') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- M7 without request_id: a store that predates #31 emits ask_ai_command_invoked
-- with no request_id, so no reply can be paired with its invocation. The
-- invocations and their users still count, and the success rate must read NULL
-- rather than 0.0%, and never by pairing rows that share no key.
INSERT INTO events (event_name, request_id, team_id, user_key, source, outcome, failed_step, error_class, latency_ms, duration_ms, slack_ok, thread_reply, channel_type, model, message_length_bucket, response_length_bucket, context_message_count, ts) VALUES
('ask_ai_command_invoked', NULL, 'T01', 'k1', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'channel', NULL, 'short', NULL, NULL, '2026-11-29T12:00:00Z'),
('ask_ai_command_invoked', NULL, 'T01', 'k2', 'slash_command', NULL, NULL, NULL, NULL, NULL, NULL, NULL, 'channel', NULL, 'short', NULL, NULL, '2026-11-29T12:30:00Z'),
('reply_posted', NULL, 'T01', 'k1', 'slash_command', 'ok', NULL, NULL, 150, NULL, 'true', NULL, 'channel', NULL, NULL, NULL, NULL, '2026-11-29T12:00:03Z');
UPDATE events SET distinct_id = team_id || ':' || user_key;

DROP TABLE IF EXISTS m7_unkeyed_rows;
CREATE TEMP TABLE m7_unkeyed_rows AS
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
-- that share no key. A row with no request_id is its own attempt, so `calls` and
-- `users` still report that traffic.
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
WITH checks AS (
    SELECT 'M7 unkeyed invocations' AS metric, 2 AS expected,
           (SELECT calls FROM m7_unkeyed_rows WHERE day = '2026-11-29' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 unkeyed users' AS metric, 2 AS expected,
           (SELECT users FROM m7_unkeyed_rows WHERE day = '2026-11-29' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 unkeyed rate unavailable' AS metric, 1 AS expected,
           (SELECT CASE WHEN success_rate_pct IS NULL THEN 1 ELSE 0 END FROM m7_unkeyed_rows WHERE day = '2026-11-29' AND window_kind = 'daily') AS value
    UNION ALL
    SELECT 'M7 unkeyed 7-day rate unavailable' AS metric, 1 AS expected,
           (SELECT CASE WHEN success_rate_pct IS NULL THEN 1 ELSE 0 END FROM m7_unkeyed_rows WHERE day = '2026-11-29' AND window_kind = '7-day') AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;

-- Zero traffic: with no event stored, M6 and M7 must each return one row that
-- says there is no data, never a blank result and never a zero rate.
DELETE FROM events;

DROP TABLE IF EXISTS m6_empty_rows;
CREATE TEMP TABLE m6_empty_rows AS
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
-- midnight stays on its start day. A row with no request_id, as in a store that
-- predates #31, is its own attempt, so the dedupe falls back to its `ts`.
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
DROP TABLE IF EXISTS m7_empty_rows;
CREATE TEMP TABLE m7_empty_rows AS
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
-- that share no key. A row with no request_id is its own attempt, so `calls` and
-- `users` still report that traffic.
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
WITH checks AS (
    SELECT 'M6 zero traffic row' AS metric, 1 AS expected,
           (SELECT COUNT(*) FROM m6_empty_rows
             WHERE day = '(no data)' AND window_kind = 'none' AND failures = 0 AND calls = 0
               AND failure_rate_pct IS NULL) AS value
    UNION ALL
    SELECT 'M7 zero traffic row' AS metric, 1 AS expected,
           (SELECT COUNT(*) FROM m7_empty_rows
             WHERE day = '(no data)' AND window_kind = 'none' AND calls = 0 AND users = 0
               AND successes = 0 AND success_rate_pct IS NULL) AS value
    UNION ALL
    SELECT 'M6 zero traffic total rows' AS metric, 1 AS expected,
           (SELECT COUNT(*) FROM m6_empty_rows) AS value
    UNION ALL
    SELECT 'M7 zero traffic total rows' AS metric, 1 AS expected,
           (SELECT COUNT(*) FROM m7_empty_rows) AS value
)
SELECT metric, COALESCE(value, -1) AS value,
       CASE WHEN COALESCE(value, -1) = expected THEN 'PASS' ELSE 'FAIL' END AS result
FROM checks;
